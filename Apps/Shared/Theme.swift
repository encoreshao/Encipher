import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The warm paper palette. Defined in code so the app and its extensions share it without an asset catalog.
enum Theme {
    static let paper = Color(light: 0xF6F5F1, dark: 0x1C1B19)
    static let sidebar = Color(light: 0xEFEEE9, dark: 0x232220)
    static let card = Color(light: 0xFFFFFF, dark: 0x2A2927)
    static let tile = Color(light: 0xF1F0EC, dark: 0x34332F)
    static let hairline = Color(light: 0x000000, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.09)
    static let selection = Color(light: 0x000000, lightAlpha: 0.06, dark: 0xFFFFFF, darkAlpha: 0.08)
    static let danger = Color(light: 0xC8553D, dark: 0xE07A62)

    static let cardRadius: CGFloat = 18
    static let popupRadius: CGFloat = 20
}

extension Color {
    init(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) {
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(hex: dark, alpha: darkAlpha) : NSColor(hex: light, alpha: lightAlpha)
        })
        #else
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark, alpha: darkAlpha) : UIColor(hex: light, alpha: lightAlpha)
        })
        #endif
    }
}

#if os(macOS)
private extension NSColor {
    convenience init(hex: UInt32, alpha: Double) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
#else
private extension UIColor {
    convenience init(hex: UInt32, alpha: Double) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
#endif

extension Font {
    /// Page titles and hero lines: New York, regular weight.
    static func serif(_ size: CGFloat) -> Font { .system(size: size, design: .serif) }
    static let pageTitle = serif(30)
}

extension View {
    /// A white card with a hairline border.
    func card(radius: CGFloat = Theme.cardRadius) -> some View {
        background(Theme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline))
    }

    /// A filled, borderless rounded field.
    func softField(radius: CGFloat = 10) -> some View {
        background(Theme.tile, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// The dashed line between rows of a card.
struct DashedDivider: View {
    var body: some View {
        Line()
            .stroke(Theme.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: 0, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
        }
    }
}

/// A grey line icon on a soft rounded square, leading a row.
struct IconTile: View {
    let systemImage: String
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.42))
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .background(Theme.tile, in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A white capsule with a hairline, for secondary actions like "Edit".
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Theme.card, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == SoftButtonStyle {
    static var soft: SoftButtonStyle { SoftButtonStyle() }
}

extension View {
    /// A grouped form on the paper background.
    func paperForm() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
    }
}
