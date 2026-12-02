import SwiftUI

/// Orbit's logo (brand direction "Satelit"): one thick ring with a gap, like the app's metric rings, and a satellite
/// riding in the gap. Drawn with shapes instead of a bitmap, so it stays sharp from a 14 pt badge up to a hero mark,
/// on any background. The geometry matches `brand/brand.py` (ring radius 0.30, stroke 0.088, satellite 0.06 of the
/// icon's side, 58° gap centred at -45°); the mark fills the view, so any clear space is the caller's padding.
struct OrbitBrandMark: View {
    /// The satellite. Cyan on dark backgrounds; use `OrbitBrandMark.satelliteOnLight` on light ones.
    var tint: Color = OrbitBrandMark.satellite
    /// The ring. White on dark backgrounds; Lock Screen accessories, which render in one colour, pass their own.
    var ring: Color = .white
    /// Kept for source compatibility with older call sites; the new mark has no glow.
    var glow: Bool = false

    static let satellite = Color(red: 100 / 255, green: 210 / 255, blue: 1)
    static let satelliteOnLight = Color(red: 10 / 255, green: 126 / 255, blue: 168 / 255)

    private static let gapDegrees = 58.0
    private static let headDegrees = -45.0
    private static let radius = 0.300
    private static let stroke = 0.088
    private static let satelliteRadius = 0.060
    /// The mark's bounding half-extent (the ring's outer edge) in the icon's units.
    private static let extent = radius + stroke / 2

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let u = side / (2 * Self.extent)          // the icon-side the mark would be drawn for
            let r = Self.radius * u
            let head = Angle.degrees(Self.headDegrees)
            ZStack {
                Circle()
                    .trim(from: 0, to: (360 - Self.gapDegrees) / 360)
                    .rotation(.degrees(Self.headDegrees + Self.gapDegrees / 2))
                    .stroke(ring, style: StrokeStyle(lineWidth: Self.stroke * u, lineCap: .round))
                    .frame(width: 2 * r, height: 2 * r)
                Circle()
                    .fill(tint)
                    .frame(width: 2 * Self.satelliteRadius * u, height: 2 * Self.satelliteRadius * u)
                    .offset(x: r * CGFloat(cos(head.radians)), y: r * CGFloat(sin(head.radians)))
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
