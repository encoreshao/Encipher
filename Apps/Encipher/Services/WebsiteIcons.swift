import CryptoKit
import EncipherVault
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Website icons for items, fetched straight from each site (never through a third-party icon
/// service, which would learn every site in the vault) and cached on this device encrypted with
/// a key derived from the vault key.
@MainActor
@Observable
final class WebsiteIcons {
    static let enabledKey = "showWebsiteIcons"

    private(set) var images: [String: Image] = [:]
    var isEnabled = UserDefaults.standard.object(forKey: WebsiteIcons.enabledKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { deleteCache() }
        }
    }

    @ObservationIgnored var session: VaultSession?
    @ObservationIgnored private var attempted: Set<String> = []
    @ObservationIgnored private let fetcher = IconFetcher()

    private static let maxAge: TimeInterval = 30 * 24 * 60 * 60
    private static let directory = URL.cachesDirectory.appending(path: "WebsiteIcons", directoryHint: .isDirectory)

    func image(for host: String?) -> Image? {
        guard isEnabled, let host = host.flatMap(Self.normalized) else { return nil }
        return images[host]
    }

    func load(_ host: String?) async {
        guard isEnabled, let host = host.flatMap(Self.normalized) else { return }
        await load(key: host) { await $0.iconPNG(for: host) }
    }

    /// A vault's icon: the logo image it names, else its website's icon. A logo the person
    /// entered themselves is fetched even when website icons are turned off.
    func vaultLogo(website: String?, logoURL: String?) -> Image? {
        Self.logoURL(from: logoURL).flatMap { images[$0.absoluteString] } ?? image(for: website.flatMap(Self.host(fromWebsite:)))
    }

    func loadVaultLogo(website: String?, logoURL: String?) async {
        if let url = Self.logoURL(from: logoURL) {
            await load(key: url.absoluteString) { await $0.imagePNG(at: url) }
            if images[url.absoluteString] != nil { return }
        }
        await load(website.flatMap(Self.host(fromWebsite:)))
    }

    /// "github.com", "https://www.github.com/login" → "github.com".
    nonisolated static func host(fromWebsite website: String) -> String? {
        let website = website.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !website.isEmpty, let url = URL(string: website.contains("://") ? website : "https://\(website)") else { return nil }
        return url.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }

    /// HTTPS only; a URL typed without a scheme is taken to be HTTPS.
    nonisolated static func logoURL(from text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text.contains("://") ? text : "https://\(text)"),
              url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        return url
    }

    private func load(key: String, fetch: (IconFetcher) async -> Data?) async {
        guard let session, attempted.insert(key).inserted else { return }
        let file = Self.file(for: key)

        if let values = try? file.resourceValues(forKeys: [.contentModificationDateKey]),
           let modified = values.contentModificationDate, modified.timeIntervalSinceNow > -Self.maxAge,
           let sealed = try? Data(contentsOf: file),
           let png = try? await session.openLocalCache(sealed, name: key),
           let image = Self.image(fromPNG: png) {
            images[key] = image
            return
        }

        guard let png = await fetch(fetcher), let image = Self.image(fromPNG: png) else { return }
        images[key] = image
        if let sealed = try? await session.sealLocalCache(png, name: key) {
            try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            try? sealed.write(to: file, options: [.atomic, .completeFileProtection])
        }
    }

    /// Decrypted icons stay in memory only while the vault is unlocked.
    func clearMemory() {
        images = [:]
        attempted = []
    }

    func deleteCache() {
        clearMemory()
        try? FileManager.default.removeItem(at: Self.directory)
    }

    /// Hashed so the cache folder doesn't list the sites in the vault.
    private static func file(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: digest)
    }

    private static func normalized(_ host: String) -> String? {
        let host = host.lowercased()
        guard host.contains("."), !host.contains(" "), host.count <= 253 else { return nil }
        return host
    }

    private static func image(fromPNG data: Data) -> Image? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return Image(decorative: cgImage, scale: 1)
    }
}

/// Finds a site's icon from its own pages: the declared apple-touch-icon or icon, then the
/// conventional paths. No cookies, no shared cache, HTTPS only, small size limits.
private actor IconFetcher {
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: configuration)
    }()

    private static let maxPageBytes = 512 * 1024
    private static let maxIconBytes = 1024 * 1024
    private static let maxLogoBytes = 5 * 1024 * 1024
    private static let outputSize = 128

    func iconPNG(for host: String) async -> Data? {
        guard let base = URL(string: "https://\(host)/") else { return nil }
        var candidates: [URL] = []
        if let page = await download(base, limit: Self.maxPageBytes),
           let html = String(data: page, encoding: .utf8) ?? String(data: page, encoding: .isoLatin1) {
            candidates += Self.declaredIcons(in: html, base: base)
        }
        candidates += ["apple-touch-icon.png", "favicon.ico"].compactMap { URL(string: $0, relativeTo: base)?.absoluteURL }

        for url in candidates where url.scheme == "https" {
            if let data = await download(url, limit: Self.maxIconBytes), let png = Self.thumbnailPNG(data) {
                return png
            }
        }
        return nil
    }

    func imagePNG(at url: URL) async -> Data? {
        guard url.scheme == "https", let data = await download(url, limit: Self.maxLogoBytes) else { return nil }
        return Self.thumbnailPNG(data)
    }

    private func download(_ url: URL, limit: Int) async -> Data? {
        guard let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.url?.scheme == "https", data.count <= limit else { return nil }
        return data
    }

    /// apple-touch-icon first (larger, made for home screens), then any other `rel="icon"`.
    static func declaredIcons(in html: String, base: URL) -> [URL] {
        var touch: [URL] = []
        var icons: [URL] = []
        for tag in html.matches(of: /<link\b[^>]*>/.ignoresCase()) {
            let tag = String(tag.output)
            guard let rel = attribute("rel", in: tag)?.lowercased(),
                  let href = attribute("href", in: tag),
                  let url = URL(string: href, relativeTo: base)?.absoluteURL else { continue }
            if rel.contains("apple-touch-icon") {
                touch.append(url)
            } else if rel.split(separator: " ").contains("icon") {
                icons.append(url)
            }
        }
        return touch + icons
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        guard let pattern = try? Regex<(Substring, Substring)>("\(name)\\s*=\\s*[\"']([^\"']+)[\"']").ignoresCase(),
              let match = tag.firstMatch(of: pattern) else { return nil }
        return String(match.output.1)
    }

    /// Picks the largest frame (ICO files hold several) and re-encodes it as a small PNG, which
    /// also drops anything else the file carried.
    static func thumbnailPNG(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var best = 0
        var bestWidth = 0
        for index in 0..<CGImageSourceGetCount(source) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
            if width > bestWidth {
                best = index
                bestWidth = width
            }
        }
        guard bestWidth >= 16 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: outputSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, best, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
