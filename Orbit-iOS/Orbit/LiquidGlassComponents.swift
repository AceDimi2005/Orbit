import SwiftUI
import UIKit

// The iPhone and iPad app's original primitives, restyled in place on top of the design system in
// Shared/OrbitDesignSystem.swift: solid surfaces with no borders, shadows, gradients or glows, bare glyphs instead of
// tinted squares, one accent. Their names and parameters stay so every screen keeps compiling; parameters that only
// fed the old decoration (tints, elevation, corner radii) are accepted and ignored. New views use the design-system
// components directly.

// MARK: - Haptics

/// Centralised haptic feedback. Every call respects the "Haptic Feedback" switch
/// in Appearance so the whole app can be silenced with one toggle.
enum OrbitHaptics {
    static var isEnabled: Bool { OrbitHapticsPreference.isEnabled }
    static func tap() {
        guard isEnabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func press() {
        guard isEnabled else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    static func selection() {
        guard isEnabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }
    static func success() {
        guard isEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    static func warning() {
        guard isEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
    static func error() {
        guard isEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

// MARK: - Card surface

/// A solid content card: `surface1`, radius 24, no border, no shadow, no gradient. Controls inside it pick
/// `surface3`. `cornerRadius`, `tint` and `elevated` belonged to the old glass look and are ignored.
struct LiquidGlassCard: ViewModifier {
    var cornerRadius: CGFloat = OrbitRadius.card
    var tint: Color = .white
    var elevated: Bool = false

    func body(content: Content) -> some View {
        content.orbitCard(radius: OrbitRadius.card)
    }
}

extension View {
    func liquidGlass(cornerRadius: CGFloat = OrbitRadius.card, tint: Color = .white, elevated: Bool = false) -> some View {
        modifier(LiquidGlassCard(cornerRadius: cornerRadius, tint: tint, elevated: elevated))
    }
}

// MARK: - Page background

/// The flat page background (`bg0`, near black or black). No colour blobs, no gradient.
struct OrbitAmbientBackground: View {
    @Environment(\.orbitPalette) private var palette
    var isOnline: Bool

    var body: some View {
        palette.bg0.ignoresSafeArea()
    }
}

// MARK: - Theme extras

extension OrbitTheme {
    /// Themes have one accent now; the old second tone is the accent.
    var secondary: Color { accent }
    /// Kept for older call sites: a flat accent.
    var heroGradient: LinearGradient {
        LinearGradient(colors: [accent, accent], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    var heroGradientColors: [Color] { [accent, accent] }
}

// MARK: - Shared primitives

/// A bare SF Symbol in `text2` (a filled badge reads `text1`) instead of the old tinted rounded square.
/// `size` is the old badge size; the glyph keeps roughly the same visual weight and a slimmer column.
struct OrbitIconBadge: View {
    var systemName: String
    var tint: Color
    var size: CGFloat = 36
    var filled: Bool = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: min(26, max(15, size * 0.47)), weight: .medium))
            .foregroundStyle(filled ? palette.text1 : palette.text2)
            .frame(width: max(24, size * 0.78), height: max(24, size * 0.78))
            .accessibilityHidden(true)
    }
}

/// Kept for older call sites: an `OrbitRing` (`track` is now always the tint at 18 %).
struct OrbitRingGauge: View {
    var progress: Double?
    var lineWidth: CGFloat = 6
    var tint: Color
    var track: Color = .white.opacity(0.08)

    var body: some View {
        OrbitRing(progress: progress, tint: tint, lineWidth: lineWidth)
    }
}

/// Smooth sparkline rendered from a short history buffer. Nothing is drawn for
/// fewer than three readings, so missing data stays visibly missing.
struct OrbitSparklineShape: Shape {
    var values: [Double]
    var closed: Bool = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let points = Self.points(values, in: rect)
        guard points.count > 1 else { return path }
        path.move(to: points[0])
        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            let mid = CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2)
            path.addQuadCurve(to: mid, control: previous)
        }
        if let last = points.last { path.addLine(to: last) }
        if closed, let last = points.last, let first = points.first {
            path.addLine(to: CGPoint(x: last.x, y: rect.maxY))
            path.addLine(to: CGPoint(x: first.x, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }

    static func points(_ values: [Double], in rect: CGRect) -> [CGPoint] {
        let finite = values.filter { $0.isFinite }
        guard finite.count > 1, rect.width > 0, rect.height > 0 else { return [] }
        let minimum = finite.min() ?? 0
        let maximum = finite.max() ?? 1
        let span = max(maximum - minimum, 0.0001)
        let step = rect.width / CGFloat(finite.count - 1)
        let inset: CGFloat = 2
        return finite.enumerated().map { index, value in
            let normalized = CGFloat((value - minimum) / span)
            let y = rect.maxY - inset - normalized * (rect.height - inset * 2)
            return CGPoint(x: rect.minX + CGFloat(index) * step, y: y)
        }
    }
}

/// A plain line in the tint, 1.5 pt, no fill and no glow.
struct OrbitSparkline: View {
    var values: [Double]
    var tint: Color
    var lineWidth: CGFloat = 1.5
    var showsFill: Bool = false

    var body: some View {
        ZStack {
            if showsFill {
                OrbitSparklineShape(values: values, closed: true)
                    .fill(tint.opacity(0.12))
            }
            OrbitSparklineShape(values: values)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Buttons & tiles

/// Press feedback for custom controls: scale and dim from touch-down. No haptic on ordinary taps any more;
/// pass `haptic: true` only where a tap needs one.
struct OrbitPressableStyle: ButtonStyle {
    var scale: CGFloat = OrbitMotion.pressScale
    var haptic: Bool = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(!isEnabled ? OrbitMotion.disabledOpacity : (configuration.isPressed ? OrbitMotion.pressOpacity : 1))
            .animation(OrbitMotion.quick, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed && haptic { OrbitHaptics.tap() }
            }
    }
}

extension ButtonStyle where Self == OrbitPressableStyle {
    static var orbitPressable: OrbitPressableStyle { OrbitPressableStyle() }
}

/// Kept for older call sites: the Primary button (white capsule, 52 pt, full width). `colors`, `foreground` and
/// `cornerRadius` belonged to the old gradient look and are ignored.
struct OrbitProminentButtonStyle: ButtonStyle {
    var colors: [Color] = []
    var foreground: Color = .black
    var cornerRadius: CGFloat = 16

    func makeBody(configuration: Configuration) -> some View {
        // Call sites already play their own haptic in the action.
        OrbitPrimaryButtonStyle(haptic: false).makeBody(configuration: configuration)
    }
}

/// Kept for older call sites: the compact Secondary button (neutral capsule). A red tint keeps its meaning as a
/// `danger` label; every other tint reads `text1`.
struct OrbitGlassButtonStyle: ButtonStyle {
    var tint: Color = .white
    var cornerRadius: CGFloat = 14
    @Environment(\.orbitPalette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        OrbitSecondaryButtonStyle(size: .compact, labelColor: tint == .red ? palette.danger : nil)
            .makeBody(configuration: configuration)
    }
}

/// Quick-action tile: a neutral surface (`surface3` inside a card) with a `text1` glyph and label. Active tiles
/// invert to the primary fill. `tint` only keeps a red tint's meaning.
struct OrbitActionTile: View {
    var title: String
    var icon: String
    var tint: Color
    var isActive: Bool = false
    var minHeight: CGFloat = 60
    var action: () -> Void
    @Environment(\.orbitPalette) private var palette
    @Environment(\.orbitSurfaceLevel) private var surfaceLevel

    private var foreground: Color {
        if isActive { return palette.onPrimary }
        return tint == .red ? palette.danger : palette.text1
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(minHeight: 20)
                Text(title)
                    .font(.orbitFootnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .allowsTightening(true)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: max(minHeight, OrbitSpacing.minTapTarget))
            .padding(.horizontal, 6)
            .background(
                isActive ? palette.primaryFill : (surfaceLevel > 0 ? palette.surface3 : palette.surface2),
                in: RoundedRectangle(cornerRadius: OrbitRadius.control, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: OrbitRadius.control, style: .continuous))
        }
        .buttonStyle(.orbitPressable)
        .accessibilityLabel(title)
    }
}

// MARK: - Metric card

/// A metric tile: the label, the value (turning `warning`/`danger` when hot), the component and detail lines, and
/// exactly one picture under them: a 4 pt bar when there is a fraction, otherwise a sparkline of the history.
/// `icon`, `accent` and `showsRing` belonged to the old look (badge, per-metric colour, corner ring) and are ignored.
/// `heatsUp: false` keeps readings where high is good (FPS, clock) from turning orange.
struct HardwareMetricCard: View {
    @Environment(\.orbitPalette) private var palette
    let title: String
    let subtitle: String
    let valueText: String
    let progress: Double?
    let icon: String
    let accent: Color
    var detail: String? = nil
    var history: [Double] = []
    var showsRing: Bool = false
    var heatsUp: Bool = true

    private var fraction: Double? {
        guard let progress, progress.isFinite else { return nil }
        return min(1, max(0, progress))
    }

    var body: some View {
        let parts = OrbitValueText.split(valueText)
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.orbitSubheadStrong)
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .allowsTightening(true)

            OrbitValueText(parts.value, unit: parts.unit, style: .stat, color: heatsUp ? palette.valueColor(fraction) : nil)
                .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(subtitle)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.orbitFootnote.monospacedDigit())
                        .foregroundStyle(palette.text3)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.numericText())
                }
            }

            Spacer(minLength: 0)

            if let fraction {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.track)
                        Capsule()
                            .fill(palette.accent)
                            .frame(width: max(4, geometry.size.width * fraction))
                            .animation(OrbitMotion.ring, value: fraction)
                    }
                }
                .frame(height: 4)
                .accessibilityHidden(true)
            } else if history.count >= 3 {
                OrbitSparkline(values: history, tint: palette.accent, lineWidth: 1.5)
                    .frame(height: 28)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 112, maxHeight: .infinity, alignment: .topLeading)
        .orbitCard(radius: OrbitRadius.tile)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Misc

struct OrbitMark: View {
    var size: CGFloat = 72
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Image("OrbitMark")
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                    .strokeBorder(palette.hairline, lineWidth: 1)
            )
            .accessibilityHidden(true)
    }
}

/// An inline note in a card: a bare glyph, a title and the message (which wraps, never cut off).
struct OrbitNotice: View {
    var title: String
    var message: String
    var icon: String = "info.circle.fill"
    var tint: Color = .cyan
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            OrbitIconBadge(systemName: icon, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.orbitSubheadStrong)
                    .foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
                Text(message)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .orbitCard()
    }
}

/// Applies the Orbit look to a `List`/`Form`: hidden system background with the flat
/// page background behind it. Combine with `.orbitRow()` on sections.
struct OrbitListChrome: ViewModifier {
    var isOnline: Bool
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(palette.bg0.ignoresSafeArea())
    }
}

/// List rows on `surface1`. `tint` belonged to the old tinted rows and is ignored.
struct OrbitRowBackground: ViewModifier {
    var tint: Color?
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        content.listRowBackground(palette.surface1)
    }
}

extension View {
    func orbitListChrome(isOnline: Bool = true) -> some View { modifier(OrbitListChrome(isOnline: isOnline)) }
    func orbitRow(tint: Color? = nil) -> some View { modifier(OrbitRowBackground(tint: tint)) }
}

/// A labelled value chip (e.g. "Ping 4 ms"): label in `text2`, value in rounded monospaced digits, neutral capsule.
struct OrbitStatChip: View {
    var label: String
    var value: String
    var tint: Color = .white
    var icon: String? = nil
    @Environment(\.orbitPalette) private var palette
    @Environment(\.orbitSurfaceLevel) private var surfaceLevel

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text2)
            }
            Text(label)
                .font(.orbitFootnote)
                .foregroundStyle(palette.text2)
            Text(verbatim: value)
                .font(.system(.footnote, design: .rounded, weight: .semibold).monospacedDigit())
                .foregroundStyle(palette.text1)
                .contentTransition(.numericText())
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(surfaceLevel > 0 ? palette.surface3 : palette.surface2, in: Capsule())
    }
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        let rgb = hex.count == 6 ? value : 0x00B4FF
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255, opacity: 1)
    }
}
