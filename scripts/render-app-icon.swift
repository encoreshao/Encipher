// Renders the app icons from BrandMark.swift. Run: scripts/render-app-icon.sh
import AppKit
import SwiftUI

@MainActor
func render<V: View>(_ view: V, side: CGFloat, opaque: Bool = false, to path: String) throws {
    let renderer = ImageRenderer(content: view.frame(width: side, height: side))
    renderer.scale = 1
    guard var image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
    if opaque {
        // App Store rejects iOS icons with an alpha channel.
        let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        image = context.makeImage()!
    }
    let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
    try data.write(to: URL(fileURLWithPath: path))
}

/// macOS icons sit on a 1024 canvas with a margin and a soft shadow (Apple's icon grid).
struct MacIcon: View {
    var body: some View {
        BrandMark(cornerRadiusRatio: 0.225)
            .frame(width: 824, height: 824)
            .shadow(color: .black.opacity(0.3), radius: 14, y: 10)
            .frame(width: 1024, height: 1024)
    }
}

let output = CommandLine.arguments[1]
try MainActor.assumeIsolated {
    // iOS masks the corners itself, so its icon is a full-bleed square.
    try render(BrandMark(cornerRadiusRatio: 0), side: 1024, opaque: true, to: "\(output)/icon-ios.png")
    try render(MacIcon(), side: 1024, to: "\(output)/icon-mac-1024.png")
    // Foreground layer for AppIcon.icon and the iOS dark icon; the background comes from the system.
    try render(BrandMark(showsTile: false), side: 1024, to: "\(output)/glyph.png")
    try render(BrandMark(showsTile: false).grayscale(1), side: 1024, to: "\(output)/glyph-tinted.png")
}
