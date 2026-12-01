import SwiftUI

/// The Encipher mark: a cipher wheel around a keyhole on an indigo-to-teal tile.
/// Also rendered into the app icon by `scripts/render-app-icon.sh`.
struct BrandMark: View {
    var cornerRadiusRatio: CGFloat = 0.225
    /// Off for the app icon's foreground layer, which sits on a background the system draws.
    var showsTile = true

    static let indigo = Color(red: 0.25, green: 0.13, blue: 0.66)
    static let teal = Color(red: 0.02, green: 0.62, blue: 0.60)
    static let amber = Color(red: 1.0, green: 0.76, blue: 0.29)

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if showsTile {
                    RoundedRectangle(cornerRadius: side * cornerRadiusRatio, style: .continuous)
                        .fill(LinearGradient(colors: [Self.indigo, Self.teal], startPoint: .topLeading, endPoint: .bottomTrailing))
                    RoundedRectangle(cornerRadius: side * cornerRadiusRatio, style: .continuous)
                        .fill(RadialGradient(
                            colors: [.white.opacity(0.22), .clear],
                            center: UnitPoint(x: 0.3, y: 0.2),
                            startRadius: 0,
                            endRadius: side * 0.7
                        ))
                }
                CipherWheel(side: side)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

private struct CipherWheel: View {
    let side: CGFloat

    var body: some View {
        let ring = side * 0.64
        let segments = 12
        let gap: CGFloat = 0.3
        // Centres a segment at twelve o'clock; the amber one is the wheel's index mark.
        let rotation = Angle.degrees(-90 - 360 / Double(segments) * (1 - gap) / 2)
        let stroke = StrokeStyle(lineWidth: side * 0.075, lineCap: .butt, dash: Self.dash(diameter: ring, segments: segments, gapRatio: gap))
        ZStack {
            Circle()
                .stroke(.white.opacity(0.95), style: stroke)
                .frame(width: ring, height: ring)
                .rotationEffect(rotation)
            Circle()
                .trim(from: 0, to: (1 - gap) / CGFloat(segments))
                .stroke(BrandMark.amber, style: StrokeStyle(lineWidth: side * 0.075, lineCap: .butt))
                .frame(width: ring, height: ring)
                .rotationEffect(rotation)
            Circle()
                .stroke(.white.opacity(0.35), lineWidth: side * 0.016)
                .frame(width: side * 0.44, height: side * 0.44)
            Keyhole()
                .fill(.white)
                .frame(width: side * 0.19, height: side * 0.3)
                .offset(y: side * 0.01)
        }
    }

    /// Dash lengths that divide the circumference into equal segments.
    private static func dash(diameter: CGFloat, segments: Int, gapRatio: CGFloat) -> [CGFloat] {
        let step = .pi * diameter / CGFloat(segments)
        return [step * (1 - gapRatio), step * gapRatio]
    }
}

private struct Keyhole: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = rect.width / 2
        var path = Path()
        path.addEllipse(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.width))
        let neckTop = rect.minY + radius * 1.5
        path.move(to: CGPoint(x: rect.midX - radius * 0.38, y: neckTop))
        path.addLine(to: CGPoint(x: rect.midX + radius * 0.38, y: neckTop))
        path.addLine(to: CGPoint(x: rect.midX + radius * 0.62, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX - radius * 0.62, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
