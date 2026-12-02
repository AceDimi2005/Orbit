import SwiftUI
import UIKit
import WidgetKit

// MARK: - Classic 1.0 theme palette

extension OrbitTheme {
    /// Theme name as shown in Classic 1.0 (where `noir` was called "Noir").
    var classicTitle: String {
        self == .noir ? "Noir" : title
    }

    /// 1.0 accent colours (exact values from Orbit 1.0; newer 1.1 themes keep their redesign accent).
    var classicAccent: Color {
        switch self {
        case .noir: Color(red: 0.36, green: 0.86, blue: 1.0)
        case .ocean: Color(red: 0.30, green: 0.85, blue: 0.97)
        case .aurora: Color(red: 0.45, green: 0.92, blue: 0.73)
        case .violet: Color(red: 0.76, green: 0.66, blue: 1)
        case .ember: Color(red: 1, green: 0.70, blue: 0.43)
        case .graphite: Color(red: 0.82, green: 0.88, blue: 0.97)
        case .signal: themeAccent.darkColor
        case .cyberpunk: Color(red: 1.0, green: 0.18, blue: 0.68)
        case .solarGold: Color(red: 0.98, green: 0.82, blue: 0.34)
        case .crimson: Color(red: 1.0, green: 0.32, blue: 0.38)
        case .matrix: Color(red: 0.18, green: 0.98, blue: 0.42)
        case .arctic: Color(red: 0.62, green: 0.92, blue: 1.0)
        case .sakura: Color(red: 1.0, green: 0.62, blue: 0.82)
        case .titanium: themeAccent.darkColor
        case .deepField: themeAccent.darkColor
        }
    }

    /// Complementary tone used for classic gradients, secondary glows and hero rings.
    var classicSecondary: Color {
        switch self {
        case .noir: Color(red: 0.36, green: 0.86, blue: 1.0)
        case .ocean: Color(red: 0.42, green: 0.52, blue: 1.0)
        case .aurora: Color(red: 0.36, green: 0.80, blue: 0.98)
        case .violet: Color(red: 1.0, green: 0.55, blue: 0.82)
        case .ember: Color(red: 1.0, green: 0.42, blue: 0.48)
        case .graphite: Color(red: 0.55, green: 0.64, blue: 0.80)
        case .signal: Color(red: 1.0, green: 0.46, blue: 0.28)
        case .cyberpunk: Color(red: 0.18, green: 0.92, blue: 1.0)
        case .solarGold: Color(red: 1.0, green: 0.55, blue: 0.25)
        case .crimson: Color(red: 1.0, green: 0.56, blue: 0.30)
        case .matrix: Color(red: 0.55, green: 1.0, blue: 0.70)
        case .arctic: Color(red: 0.74, green: 0.72, blue: 1.0)
        case .sakura: Color(red: 0.96, green: 0.82, blue: 1.0)
        case .titanium: Color(red: 0.64, green: 0.61, blue: 0.56)
        case .deepField: Color(red: 0.42, green: 0.62, blue: 1.0)
        }
    }

    /// 1.0 per-theme tinted page background.
    var classicBackground: Color {
        switch self {
        case .noir: .black
        case .ocean: Color(red: 0.025, green: 0.045, blue: 0.075)
        case .aurora: Color(red: 0.025, green: 0.055, blue: 0.045)
        case .violet: Color(red: 0.045, green: 0.03, blue: 0.075)
        case .ember: Color(red: 0.075, green: 0.04, blue: 0.025)
        case .graphite: Color(red: 0.04, green: 0.045, blue: 0.055)
        case .signal: Color(red: 0.072, green: 0.036, blue: 0.016)
        case .cyberpunk: Color(red: 0.06, green: 0.02, blue: 0.095)
        case .solarGold: Color(red: 0.065, green: 0.05, blue: 0.02)
        case .crimson: Color(red: 0.075, green: 0.02, blue: 0.03)
        case .matrix: Color(red: 0.015, green: 0.055, blue: 0.025)
        case .arctic: Color(red: 0.025, green: 0.055, blue: 0.095)
        case .sakura: Color(red: 0.07, green: 0.03, blue: 0.06)
        case .titanium: Color(red: 0.048, green: 0.045, blue: 0.042)
        case .deepField: Color(red: 0.022, green: 0.022, blue: 0.068)
        }
    }

    /// 1.0 per-theme card and row surface.
    var classicSurface: Color {
        switch self {
        case .noir: Color(red: 0.063, green: 0.063, blue: 0.07)
        case .ocean: Color(red: 0.075, green: 0.10, blue: 0.145)
        case .aurora: Color(red: 0.065, green: 0.115, blue: 0.095)
        case .violet: Color(red: 0.11, green: 0.085, blue: 0.16)
        case .ember: Color(red: 0.145, green: 0.09, blue: 0.065)
        case .graphite: Color(red: 0.095, green: 0.105, blue: 0.125)
        case .signal: Color(red: 0.145, green: 0.082, blue: 0.042)
        case .cyberpunk: Color(red: 0.12, green: 0.05, blue: 0.18)
        case .solarGold: Color(red: 0.13, green: 0.105, blue: 0.05)
        case .crimson: Color(red: 0.15, green: 0.055, blue: 0.07)
        case .matrix: Color(red: 0.04, green: 0.11, blue: 0.06)
        case .arctic: Color(red: 0.065, green: 0.115, blue: 0.17)
        case .sakura: Color(red: 0.135, green: 0.075, blue: 0.12)
        case .titanium: Color(red: 0.105, green: 0.10, blue: 0.092)
        case .deepField: Color(red: 0.068, green: 0.068, blue: 0.155)
        }
    }

    /// Noir draws flat surfaces with a visible hairline, no ambient glow and one accent.
    var classicIsFlat: Bool { self == .noir }
    var classicHairline: Color { classicIsFlat ? .white.opacity(0.14) : .white.opacity(0.10) }

    var classicHeroGradient: LinearGradient {
        LinearGradient(colors: [classicAccent, classicSecondary], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var classicHeroGradientColors: [Color] { [classicAccent, classicSecondary] }
}

// MARK: - Classic appearance environment

struct ClassicAppearanceModifier: ViewModifier {
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage("orbit.style") private var style: OrbitVisualStyle = .improved
    @AppStorage(OrbitBackgroundStyle.storageKey) private var background: OrbitBackgroundStyle = .nearBlack

    func body(content: Content) -> some View {
        let palette = OrbitPalette(accent: theme.themeAccent, background: background, isDark: true)
        content
            .tint(theme.classicAccent)
            .preferredColorScheme(.dark)
            .environment(\.orbitPalette, palette)
            .environment(\.orbitAccent, theme.classicAccent)
            .environment(\.orbitTheme, theme)
            .environment(\.orbitImprovedStyle, style == .improved)
            .task(id: "\(theme.rawValue)|\(background.rawValue)") {
                if OrbitSharedAppearance.store(theme: theme.rawValue, background: background) {
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
    }
}

extension View {
    func classicAppearance() -> some View {
        modifier(ClassicAppearanceModifier())
    }
}

// MARK: - Glass surface

/// Classic 1.0 material card: Crisp (opaque tinted surface + specular edge) or Glass (translucent material),
/// respecting Reduce Transparency and Noir's flat surface.
struct ClassicLiquidGlassCard: ViewModifier {
    @AppStorage("orbit.style") private var style: OrbitVisualStyle = .improved
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage("orbit.reduceGlow") private var reduceGlow = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var cornerRadius: CGFloat = 22
    var tint: Color = .white
    var elevated: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    if theme.classicIsFlat {
                        shape.fill(theme.classicSurface)
                    } else if style == .improved || reduceTransparency {
                        shape
                            .fill(theme.classicSurface)
                            .overlay {
                                shape.fill(
                                    LinearGradient(
                                        colors: [tint.opacity(elevated ? 0.12 : 0.07), tint.opacity(0.015), .clear],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            }
                    } else {
                        shape
                            .fill(.ultraThinMaterial)
                            .overlay { shape.fill(tint.opacity(elevated ? 0.09 : 0.05)) }
                    }
                }
                .compositingGroup()
                .shadow(color: .black.opacity(theme.classicIsFlat ? 0.0 : (style == .improved ? 0.28 : 0.18)), radius: elevated ? 22 : 12, y: elevated ? 10 : 5)
                .shadow(color: elevated && !reduceGlow && !theme.classicIsFlat ? tint.opacity(0.12) : .clear, radius: 30, y: 8)
            }
            .overlay {
                if theme.classicIsFlat {
                    shape.strokeBorder(theme.classicHairline, lineWidth: 1)
                } else {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(elevated ? 0.26 : 0.18), .white.opacity(0.06), tint.opacity(0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                }
            }
    }
}

extension View {
    func classicLiquidGlass(cornerRadius: CGFloat = 22, tint: Color = .white, elevated: Bool = false) -> some View {
        modifier(ClassicLiquidGlassCard(cornerRadius: cornerRadius, tint: tint, elevated: elevated))
    }
}

// MARK: - Ambient background

struct ClassicAmbientBackground: View {
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage("orbit.style") private var style: OrbitVisualStyle = .improved
    @AppStorage("orbit.reduceGlow") private var reduceGlow = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var isOnline: Bool

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                theme.classicBackground
                if !theme.classicIsFlat {
                    LinearGradient(
                        colors: [theme.classicBackground.opacity(0), .black.opacity(0.35)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                }
                if !reduceGlow && !reduceTransparency && !theme.classicIsFlat {
                    let strength = style == .improved ? 0.9 : 1.25
                    Ellipse()
                        .fill(theme.classicAccent.opacity(0.13 * strength))
                        .frame(width: size.width * 1.15, height: size.height * 0.42)
                        .blur(radius: 110)
                        .offset(x: -size.width * 0.30, y: -size.height * 0.30)
                    Ellipse()
                        .fill(theme.classicSecondary.opacity(0.10 * strength))
                        .frame(width: size.width * 0.95, height: size.height * 0.38)
                        .blur(radius: 120)
                        .offset(x: size.width * 0.38, y: size.height * 0.22)
                    Circle()
                        .fill((isOnline ? theme.classicAccent : Color.orange).opacity(0.06 * strength))
                        .frame(width: size.width * 0.7)
                        .blur(radius: 90)
                        .offset(x: size.width * 0.1, y: size.height * 0.62)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .ignoresSafeArea()
    }
}

// MARK: - Shared classic primitives

struct ClassicIconBadge: View {
    var systemName: String
    var tint: Color
    var size: CGFloat = 36
    var filled: Bool = false
    @Environment(\.orbitTheme) private var theme

    private var fillStyle: AnyShapeStyle {
        if theme.classicIsFlat {
            return filled ? AnyShapeStyle(theme.classicAccent) : AnyShapeStyle(Color.white.opacity(0.08))
        }
        return filled
            ? AnyShapeStyle(LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))
            : AnyShapeStyle(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private var glyphColor: Color {
        if filled { return Color.black.opacity(0.85) }
        return theme.classicIsFlat ? Color.white.opacity(0.92) : tint
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(fillStyle)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                        .strokeBorder(.white.opacity(filled ? 0.22 : (theme.classicIsFlat ? 0.10 : 0.08)), lineWidth: 1)
                )
            Image(systemName: systemName)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(glyphColor)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ClassicSectionHeader<Trailing: View>: View {
    var title: String
    var icon: String? = nil
    var tint: Color? = nil
    var trailing: Trailing
    @Environment(\.orbitTheme) private var theme

    init(_ title: String, icon: String? = nil, tint: Color? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.icon = icon
        self.tint = tint
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tint ?? theme.classicAccent)
            }
            Text(title.uppercased())
                .font(.system(.caption2, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(.white.opacity(0.62))
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
    }
}

extension ClassicSectionHeader where Trailing == EmptyView {
    init(_ title: String, icon: String? = nil, tint: Color? = nil) {
        self.init(title, icon: icon, tint: tint) { EmptyView() }
    }
}

struct ClassicStatusPill: View {
    var text: String
    var tint: Color
    var pulsing: Bool = false
    var icon: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
            } else {
                ZStack {
                    if pulsing && !reduceMotion {
                        Circle().fill(tint.opacity(0.5))
                            .frame(width: 7, height: 7)
                            .scaleEffect(pulse ? 2.2 : 1)
                            .opacity(pulse ? 0 : 0.8)
                    }
                    Circle().fill(tint).frame(width: 7, height: 7)
                }
                .frame(width: 10, height: 10)
            }
            Text(text)
                .font(.system(.caption2, weight: .bold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(tint.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 1))
        .onAppear {
            guard pulsing && !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

struct ClassicRingGauge: View {
    var progress: Double?
    var lineWidth: CGFloat = 6
    var tint: Color
    var track: Color = .white.opacity(0.08)
    @AppStorage("orbit.reduceGlow") private var reduceGlow = false
    @Environment(\.orbitTheme) private var theme

    private var clamped: Double { min(1, max(0, progress ?? 0)) }

    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: lineWidth)
            if progress != nil {
                Circle()
                    .trim(from: 0, to: clamped)
                    .stroke(
                        AngularGradient(colors: [tint.opacity(0.55), tint], center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * clamped)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .shadow(color: reduceGlow || theme.classicIsFlat ? .clear : tint.opacity(0.55), radius: 6)
                    .animation(.snappy(duration: 0.45), value: clamped)
            }
        }
        .accessibilityHidden(true)
    }
}

struct ClassicSparkline: View {
    var values: [Double]
    var tint: Color
    var lineWidth: CGFloat = 1.8
    var showsFill: Bool = true

    var body: some View {
        ZStack {
            if showsFill {
                OrbitSparklineShape(values: values, closed: true)
                    .fill(LinearGradient(colors: [tint.opacity(0.28), tint.opacity(0.0)], startPoint: .top, endPoint: .bottom))
            }
            OrbitSparklineShape(values: values)
                .stroke(
                    LinearGradient(colors: [tint.opacity(0.35), tint], startPoint: .leading, endPoint: .trailing),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                )
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Buttons & tiles

struct ClassicPressableStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    var haptic: Bool = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(!isEnabled ? 0.45 : (configuration.isPressed ? 0.86 : 1))
            .animation(.spring(response: 0.26, dampingFraction: 0.72), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed && haptic { OrbitHaptics.tap() }
            }
    }
}

extension ButtonStyle where Self == ClassicPressableStyle {
    static var classicPressable: ClassicPressableStyle { ClassicPressableStyle() }
}

struct ClassicProminentButtonStyle: ButtonStyle {
    var colors: [Color]
    var foreground: Color = .black
    var cornerRadius: CGFloat = 16
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.orbitTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline.weight(.bold))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.25), lineWidth: 1)
            )
            .shadow(color: theme.classicIsFlat ? .clear : (colors.first ?? .clear).opacity(configuration.isPressed ? 0.15 : 0.35), radius: 16, y: 8)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.spring(response: 0.28, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

struct ClassicGlassButtonStyle: ButtonStyle {
    var tint: Color = .white
    var cornerRadius: CGFloat = 14
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint == .white ? Color.white : tint)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(tint.opacity(tint == .white ? 0.08 : 0.14), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(tint.opacity(0.18), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(!isEnabled ? 0.45 : (configuration.isPressed ? 0.85 : 1))
            .animation(.spring(response: 0.26, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

struct ClassicActionTile: View {
    var title: String
    var icon: String
    var tint: Color
    var isActive: Bool = false
    var minHeight: CGFloat = 60
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isActive ? Color.black.opacity(0.85) : tint)
                    .frame(height: 20)
                Text(title)
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(isActive ? Color.black.opacity(0.85) : Color.white.opacity(0.9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(isActive ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Color.white.opacity(0.055)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(isActive ? tint.opacity(0.4) : .white.opacity(0.07), lineWidth: 1)
            )
        }
        .buttonStyle(.classicPressable)
        .accessibilityLabel(title)
    }
}

// MARK: - Metric card

struct ClassicHardwareMetricCard: View {
    @AppStorage("orbit.monochromeMetrics") private var monochrome = false
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage("orbit.style") private var style: OrbitVisualStyle = .improved
    @AppStorage("orbit.reduceGlow") private var reduceGlow = false
    private var metricAccent: Color { monochrome || theme.classicIsFlat ? theme.classicAccent : accent }
    private var glow: Bool { !reduceGlow && !theme.classicIsFlat }

    let title: String
    let subtitle: String
    let valueText: String
    let progress: Double?
    let icon: String
    let accent: Color
    var detail: String? = nil
    var history: [Double] = []
    var showsRing: Bool = false

    private var isHot: Bool { (progress ?? 0) >= 0.9 && progress != nil }
    private var barTint: Color { isHot ? Color(red: 1.0, green: 0.42, blue: 0.38) : metricAccent }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ClassicIconBadge(systemName: icon, tint: metricAccent, size: 28)
                Text(title)
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(style == .improved ? Color.white.opacity(0.88) : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if showsRing, let progress {
                    ClassicRingGauge(progress: progress, lineWidth: 3.5, tint: barTint)
                        .frame(width: 22, height: 22)
                }
            }

            ZStack(alignment: .bottomLeading) {
                if history.count >= 3 {
                    ClassicSparkline(values: history, tint: metricAccent.opacity(0.9), lineWidth: 1.6)
                        .frame(height: 30)
                        .padding(.leading, 56)
                        .padding(.bottom, 2)
                        .opacity(0.75)
                }
                Text(valueText)
                    .font(.system(.title, weight: .bold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .foregroundStyle(.white)
                    .shadow(color: glow ? metricAccent.opacity(0.25) : .clear, radius: 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(subtitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .contentTransition(.numericText())
                }
            }
            .frame(minHeight: 28, alignment: .topLeading)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.07))
                    if let progress, progress.isFinite {
                        Capsule()
                            .fill(LinearGradient(colors: [barTint.opacity(0.7), barTint], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4, geometry.size.width * min(1, max(0, progress))))
                            .shadow(color: glow ? barTint.opacity(0.6) : .clear, radius: 4)
                            .animation(.snappy(duration: 0.4), value: progress)
                    }
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .classicLiquidGlass(cornerRadius: 20, tint: metricAccent)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Misc classic primitives

struct ClassicMark: View {
    var size: CGFloat = 72

    var body: some View {
        Image("OrbitMark")
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: size * 0.12, y: size * 0.06)
            .accessibilityHidden(true)
    }
}

struct ClassicNotice: View {
    var title: String
    var message: String
    var icon: String = "info.circle.fill"
    var tint: Color = .cyan

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ClassicIconBadge(systemName: icon, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .classicLiquidGlass(cornerRadius: 18, tint: tint)
    }
}

struct ClassicEmptyState: View {
    var icon: String
    var title: String
    var message: String
    var tint: Color = .cyan
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.12)).frame(width: 64, height: 64)
                Circle().strokeBorder(tint.opacity(0.25), lineWidth: 1).frame(width: 64, height: 64)
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(tint)
            }
            VStack(spacing: 4) {
                Text(title).font(.headline.weight(.bold))
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(ClassicGlassButtonStyle(tint: tint))
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 22)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
    }
}

struct ClassicListChrome: ViewModifier {
    var isOnline: Bool
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(ClassicAmbientBackground(isOnline: isOnline))
    }
}

struct ClassicRowBackground: ViewModifier {
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage("orbit.style") private var style: OrbitVisualStyle = .improved
    var tint: Color?

    func body(content: Content) -> some View {
        content.listRowBackground(
            ZStack {
                theme.classicSurface.opacity(theme.classicIsFlat ? 1 : (style == .improved ? 0.92 : 0.6))
                if let tint, !theme.classicIsFlat { tint.opacity(0.06) }
            }
        )
    }
}

extension View {
    func classicListChrome(isOnline: Bool = true) -> some View {
        modifier(ClassicListChrome(isOnline: isOnline))
    }

    func classicRow(tint: Color? = nil) -> some View {
        modifier(ClassicRowBackground(tint: tint))
    }
}

struct ClassicStatChip: View {
    var label: String
    var value: String
    var tint: Color = .white
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(tint.opacity(0.9))
            }
            Text(label.uppercased())
                .font(.system(.caption2, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.5))
            Text(value)
                .font(.system(.caption, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.92))
                .contentTransition(.numericText())
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.white.opacity(0.06), in: Capsule())
    }
}

// MARK: - Formatting helpers

func classicDecimal(_ value: Double, digits: Int = 1) -> String {
    guard value.isFinite else { return "—" }
    return String(format: "%.\(digits)f", value)
}

func classicPercent(_ value: Double) -> String {
    value.isFinite ? "\(Int(value.rounded()))%" : "—"
}
