#if os(macOS)
import AppKit
import EncipherBridge

/// Tells Chrome where the helper is by writing its native messaging manifest into a folder the user grants.
@MainActor
enum BrowserHostInstaller {
    private static let bookmarkKey = "browserHostFolder.chrome"

    static var isInstalled: Bool {
        UserDefaults.standard.data(forKey: bookmarkKey) != nil
    }

    /// Returns an error message, or nil when installed or cancelled.
    static func install() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = chromeFolder
        panel.message = String(localized: "Choose the “Chrome” folder so Encipher can connect to Chrome.")
        panel.prompt = String(localized: "Allow")
        guard panel.runModal() == .OK, let folder = panel.url else { return nil }
        guard folder.lastPathComponent == "Chrome" else { return String(localized: "Choose the folder named “Chrome”.") }
        do {
            try writeManifest(in: folder)
            let bookmark = try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Run at launch: the manifest holds the helper's path, which changes if the app moves.
    static func refresh() {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var isStale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale),
              folder.startAccessingSecurityScopedResource()
        else { return }
        defer { folder.stopAccessingSecurityScopedResource() }
        try? writeManifest(in: folder)
    }

    private static func writeManifest(in chromeFolder: URL) throws {
        let hosts = chromeFolder.appending(path: "NativeMessagingHosts", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: hosts, withIntermediateDirectories: true)
        let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/EncipherBrowserHelper")
        try NativeHost.chromeManifest(helperPath: helper.path, extensionID: NativeHost.chromeExtensionID)
            .write(to: hosts.appending(path: "\(NativeHost.name).json"), options: .atomic)
    }

    /// In the sandbox `homeDirectoryForCurrentUser` is the container, not the real home folder.
    private static var chromeFolder: URL {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(filePath: home).appending(path: "Library/Application Support/Google/Chrome", directoryHint: .isDirectory)
    }
}
#endif
