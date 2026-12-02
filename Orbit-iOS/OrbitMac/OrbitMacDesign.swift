import SwiftUI
import AppKit

// The Mac app on Orbit's shared design system (Shared/OrbitDesignSystem.swift): a near-black detail canvas (`bg0`),
// solid surfaces without borders or shadows, one accent per theme for data and selection, plain glyphs instead of
// tinted squares, title-case section titles, and the five button kinds. The `Mac…` names below are the old Mac
// primitives, kept as thin wrappers so every page picks up the new look without a rewrite.

// MARK: - Theme

/// Puts the free theme back when Orbit Pro is not (or no longer) owned, e.g. after a refund.
enum MacProLockdown {
    /// `verified` and `unlocked` override the store's values: pass what the publisher emitted (`@Published` emits
    /// in `willSet`, before the store holds the new value).
    @MainActor static func enforce(verified: Bool? = nil, unlocked: Bool? = nil) {
        let store = OrbitProStore.shared
        guard verified ?? store.hasVerifiedEntitlements, !(unlocked ?? store.isProUnlocked) else { return }
        if let raw = UserDefaults.standard.string(forKey: "mac.theme"), MacTheme(rawValue: raw)?.isPro == true {
            UserDefaults.standard.set(MacTheme.noir.rawValue, forKey: "mac.theme")
        }
        // Only this Mac lost Pro: its fallback to Orbit must not reach the user's other devices through iCloud.
        OrbitSettingsSync.shared.adoptLocalValues(forKeys: ["mac.theme"])
    }
}

// MARK: - iCloud settings sync (Shared/OrbitSettingsSync.swift)

extension OrbitSettingsSync {
    /// What the Mac app syncs. "theme", "background", "reduceGlow" and "monochromeMetrics" are shared with the iPhone
    /// and iPad (same theme names); the rest are Mac preferences shared between the user's Macs. Whether this Mac shows
    /// alerts at all, stream and pointer settings, and the selected PC stay on each Mac. "reduceGlow" and
    /// "monochromeMetrics" no longer have a switch but keep syncing so older versions stay in step.
    static var macSettings: [OrbitSyncedSetting] {
        let theme = OrbitSyncedSetting("theme", local: "mac.theme", .string, isUsable: { value in
            guard let raw = value as? String, let theme = MacTheme(rawValue: raw) else { return false }
            return !theme.isPro || OrbitProEntitlement.cachedIsUnlocked
        })
        var settings = [
            theme,
            OrbitSyncedSetting("background", local: MacBackground.storageKey, .string,
                               isUsable: { OrbitBackgroundStyle(rawValue: $0 as? String ?? "") != nil }),
            OrbitSyncedSetting("reduceGlow", local: "mac.reduceGlow", .bool),
            OrbitSyncedSetting("monochromeMetrics", local: "mac.monochromeMetrics", .bool),
            OrbitSyncedSetting("mac.dashboardMetrics", .stringArray, isUsable: { value in
                let names = value as? [String] ?? []
                return !names.isEmpty && names.contains { MacMetric(rawValue: $0) != nil }
            }),
            OrbitSyncedSetting("mac.menuBarEnabled", .bool),
            OrbitSyncedSetting("mac.menuBarMetric", .string, isUsable: { ["cpu", "gpu", "ram", "fps", "temp", "none"].contains($0 as? String ?? "") }),
            OrbitSyncedSetting("mac.refreshInterval", .double, isUsable: { (1...10).contains($0 as? Double ?? 0) }),
            OrbitSyncedSetting("mac.processesAutoRefresh", .bool),
            OrbitSyncedSetting("mac.processesInterval", .int, isUsable: { [2, 5, 10].contains($0 as? Int ?? 0) }),
            OrbitSyncedSetting("mac.previewAutoStart", .bool),
            OrbitSyncedSetting("mac.previewAlwaysOnTop", .bool),
            OrbitSyncedSetting("mac.clipboardMono", .bool),
            OrbitSyncedSetting("mac.notifyOnline", .bool),
        ]
        // Which kinds of PC alerts this Mac shows (Settings › Notifications › PC alerts).
        settings += MacPCAlertPrefs.choices.map { OrbitSyncedSetting(MacPCAlertPrefs.key($0.category), .bool) }
        return settings
    }

    func startOnMac() {
        start(settings: Self.macSettings, families: [], origin: "Mac")
    }
}

/// The canvas behind the detail view (`mac.background`, synced as "background" with the iPhone and iPad).
enum MacBackground {
    static let storageKey = "mac.background"
}

/// A theme changes the accent and nothing else (`OrbitThemeAccent`). The raw values are the iPhone's, so the
/// theme syncs both ways through iCloud and purchases keep working; `noir` is the default and is called "Orbit".
enum MacTheme: String, CaseIterable, Identifiable {
    // Free themes, in the iPhone's order.
    case noir, ocean, aurora, violet, ember, graphite, signal
    // Orbit Pro themes.
    case cyberpunk, solarGold, crimson, matrix, arctic, sakura, titanium, deepField

    var id: String { rawValue }

    var isPro: Bool {
        switch self {
        case .noir, .ocean, .aurora, .violet, .ember, .graphite, .signal: false
        case .cyberpunk, .solarGold, .crimson, .matrix, .arctic, .sakura, .titanium, .deepField: true
        }
    }

    var title: String {
        switch self {
        case .noir: "Orbit"
        case .ocean: "Ocean"
        case .aurora: "Aurora"
        case .violet: "Violet"
        case .ember: "Ember"
        case .graphite: "Graphite"
        case .signal: "Signal"
        case .cyberpunk: "Cyberpunk"
        case .solarGold: "Solar Gold"
        case .crimson: "Crimson"
        case .matrix: "Matrix"
        case .arctic: "Arctic"
        case .sakura: "Sakura"
        case .titanium: "Titanium"
        case .deepField: "Deep Field"
        }
    }

    var themeAccent: OrbitThemeAccent { .forTheme(rawValue) }
    /// Rings, bars, sliders, toggles and the selection.
    var accent: Color { themeAccent.darkColor }

    // Kept for older call sites: every theme is flat now, with one accent and neutral surfaces.
    var isFlat: Bool { true }
    var secondary: Color { accent }
    var hairline: Color { Color.white.opacity(0.08) }
    var background: Color { OrbitPalette.standard.bg0 }
    var surface: Color { OrbitPalette.standard.surface1 }
    var heroGradient: LinearGradient { LinearGradient(colors: [accent, accent], startPoint: .top, endPoint: .bottom) }
    var heroColors: [Color] { [accent, accent] }
}

private struct MacThemeKey: EnvironmentKey { static let defaultValue = MacTheme.noir }
extension EnvironmentValues {
    var macTheme: MacTheme { get { self[MacThemeKey.self] } set { self[MacThemeKey.self] = newValue } }
}

/// Applies the Orbit look to a scene root: the theme's accent as tint, the resolved palette, dark appearance.
struct MacAppearanceModifier: ViewModifier {
    @AppStorage("mac.theme") private var theme: MacTheme = .noir
    @AppStorage(MacBackground.storageKey) private var background: String = OrbitBackgroundStyle.nearBlack.rawValue

    func body(content: Content) -> some View {
        content
            .tint(theme.accent)
            .environment(\.macTheme, theme)
            .environment(\.orbitPalette, OrbitPalette(accent: theme.themeAccent,
                                                      background: OrbitBackgroundStyle(rawValue: background) ?? .nearBlack,
                                                      isDark: true))
            .preferredColorScheme(.dark)
    }
}
extension View { func macAppearance() -> some View { modifier(MacAppearanceModifier()) } }

// MARK: - Backgrounds & surfaces

/// The flat page canvas (`bg0`). No glows and no colour blobs.
struct MacAmbientBackground: View {
    var isOnline: Bool = true
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        palette.bg0.ignoresSafeArea()
    }
}

/// A solid content card: `surface1`, continuous corners, no border, no shadow. Controls inside use `surface3`.
/// `tint` and `elevated` are accepted for older call sites and not drawn; `hovered` lifts it to `surface2`.
struct MacGlassCard: ViewModifier {
    var cornerRadius: CGFloat = 18
    var tint: Color = .white
    var elevated: Bool = false
    var hovered: Bool = false
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        content
            .environment(\.orbitSurfaceLevel, 1)
            .background(hovered ? palette.surface2 : palette.surface1,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    func macGlass(cornerRadius: CGFloat = 18, tint: Color = .white, elevated: Bool = false, hovered: Bool = false) -> some View {
        modifier(MacGlassCard(cornerRadius: cornerRadius, tint: tint, elevated: elevated, hovered: hovered))
    }

    /// The detail column's canvas.
    func macCanvas() -> some View { orbitCanvas() }
}

/// Used to lift cards under the pointer; surfaces stay still now (hover shows through `surface2` instead).
struct MacHoverLift: ViewModifier {
    func body(content: Content) -> some View { content }
}
extension View { func macHoverLift() -> some View { modifier(MacHoverLift()) } }

// MARK: - Primitives

/// A row or card glyph: the bare SF Symbol in `text2` (`text1` when `filled`), in a fixed column so layouts line
/// up. No tinted square behind it (`tint` is accepted for older call sites and not drawn).
struct MacIconBadge: View {
    var systemName: String
    var tint: Color
    var size: CGFloat = 30
    var filled: Bool = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: min(22, max(13, size * 0.5)), weight: .medium))
            .foregroundStyle(filled ? palette.text1 : palette.text2)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A section title in `title3` bold `text1` with an optional `footnote` subtitle and a trailing control.
/// No icon, no uppercase, no tracking (`icon` and `tint` are accepted and not drawn).
struct MacSectionHeader<Trailing: View>: View {
    var title: String
    var subtitle: String?
    var trailing: Trailing
    @Environment(\.orbitPalette) private var palette

    init(_ title: String, subtitle: String? = nil, icon: String? = nil, tint: Color? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.orbitSection)
                    .foregroundStyle(palette.text1)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension MacSectionHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, icon: String? = nil, tint: Color? = nil) {
        self.init(title, subtitle: subtitle, icon: icon, tint: tint) { EmptyView() }
    }
}

/// A status: an 8 pt dot and a `footnote` label, no capsule (`OrbitStatusPill`). Only an in-progress (orange) state pulses.
struct MacStatusPill: View {
    var text: String
    var tint: Color
    var pulsing: Bool = false
    var icon: String? = nil

    var body: some View {
        OrbitStatusPill(text: text, tint: tint, pulsing: pulsing, icon: icon)
            .fixedSize(horizontal: true, vertical: false)
    }
}

/// Lays chips out left to right and starts a new line instead of squeezing or clipping them.
struct MacChipFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let ideal = view.sizeThatFits(.unspecified)
            let width = min(ideal.width, maxWidth)
            if x > 0, x + width > maxWidth {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            x += width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, ideal.height)
        }
        return CGSize(width: min(widest, maxWidth), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for view in subviews {
            let ideal = view.sizeThatFits(.unspecified)
            let width = min(ideal.width, bounds.width)
            if x > bounds.minX, x + width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: ideal.height))
            x += width + spacing
            lineHeight = max(lineHeight, ideal.height)
        }
    }
}

/// A small reading in a neutral capsule: "Ping 3 ms". Sentence case, no tracking (`tint` is not drawn).
struct MacStatChip: View {
    var label: String
    var value: String
    var icon: String? = nil
    var tint: Color = .white
    @Environment(\.orbitPalette) private var palette
    @Environment(\.orbitSurfaceLevel) private var surfaceLevel

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.text2)
            }
            Text(label)
                .font(.orbitFootnote)
                .foregroundStyle(palette.text2)
            Text(value)
                .font(.orbitFootnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(palette.text1)
                .contentTransition(.numericText())
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(surfaceLevel > 0 ? palette.surface3 : palette.surface2, in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// A ring (`OrbitRing`): the track at 18 %, a round-capped fill, no gradient and no glow.
struct MacRing: View {
    var progress: Double?
    var lineWidth: CGFloat = 6
    var tint: Color

    var body: some View {
        OrbitRing(progress: progress, tint: tint, lineWidth: lineWidth)
    }
}

struct MacSparklineShape: Shape {
    var values: [Double]
    var closed: Bool = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let finite = values.filter { $0.isFinite }
        guard finite.count > 1, rect.width > 0, rect.height > 0 else { return path }
        let minimum = finite.min() ?? 0
        let maximum = finite.max() ?? 1
        let span = max(maximum - minimum, 0.0001)
        let step = rect.width / CGFloat(finite.count - 1)
        let inset: CGFloat = 2
        let points: [CGPoint] = finite.enumerated().map { index, value in
            let normalized = CGFloat((value - minimum) / span)
            return CGPoint(x: rect.minX + CGFloat(index) * step, y: rect.maxY - inset - normalized * (rect.height - inset * 2))
        }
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
}

/// A 1.5 pt line in the accent: no fill, no gradient, no glow (`showsFill` is accepted and not drawn).
struct MacSparkline: View {
    var values: [Double]
    var tint: Color
    var lineWidth: CGFloat = 1.5
    var showsFill: Bool = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        MacSparklineShape(values: values)
            .stroke(palette.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            .accessibilityHidden(true)
    }
}

// MARK: - Buttons

/// The Mac's capsule buttons. `prominent` is the Primary button (white capsule, dark label, at most one per page);
/// everything else is Secondary (a neutral capsule, `surface2` on the canvas, `surface3` in a card). A button with
/// `role: .destructive` gets a `danger` label. `tint` is accepted for older call sites and not drawn.
struct MacHoverButtonStyle: ButtonStyle {
    var tint: Color = .white
    var prominent: Bool = false
    var cornerRadius: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        MacHoverButtonBody(configuration: configuration, prominent: prominent)
    }

    private struct MacHoverButtonBody: View {
        let configuration: Configuration
        let prominent: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.orbitPalette) private var palette
        @Environment(\.orbitSurfaceLevel) private var surfaceLevel

        private var fill: Color {
            if prominent { return palette.primaryFill }
            if hovered && isEnabled { return surfaceLevel > 0 ? palette.surface2 : palette.surface3 }
            return surfaceLevel > 0 ? palette.surface3 : palette.surface2
        }

        private var label: Color {
            if prominent { return palette.onPrimary }
            return configuration.role == .destructive ? palette.danger : palette.text1
        }

        var body: some View {
            configuration.label
                .font(.body.weight(.semibold))
                .foregroundStyle(label)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .frame(minHeight: 30)
                .background(fill, in: Capsule())
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed ? OrbitMotion.pressScale : 1)
                .opacity(!isEnabled ? OrbitMotion.disabledOpacity : (configuration.isPressed ? OrbitMotion.pressOpacity : 1))
                .animation(OrbitMotion.quick, value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

/// A round glyph button: neutral circle, `text1` glyph (`danger` for a destructive role). `tint` is not drawn.
struct MacIconButtonStyle: ButtonStyle {
    var tint: Color = .white
    var size: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        MacIconButtonBody(configuration: configuration, size: size)
    }

    private struct MacIconButtonBody: View {
        let configuration: Configuration
        let size: CGFloat
        @State private var hovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.orbitPalette) private var palette
        @Environment(\.orbitSurfaceLevel) private var surfaceLevel

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: max(11, size * 0.44), weight: .semibold))
                .foregroundStyle(configuration.role == .destructive ? palette.danger : palette.text1)
                .frame(width: size, height: size)
                .background(hovered && isEnabled ? palette.surface3 : (surfaceLevel > 0 ? palette.surface3 : palette.surface2), in: Circle())
                .contentShape(Circle())
                .scaleEffect(configuration.isPressed ? OrbitMotion.pressScale : 1)
                .opacity(!isEnabled ? OrbitMotion.disabledOpacity : (configuration.isPressed ? OrbitMotion.pressOpacity : 1))
                .animation(OrbitMotion.quick, value: configuration.isPressed)
                .onHover { hovered = $0 }
        }
    }
}

/// A neutral tile with a glyph and a short name. `isActive` inverts it (white tile, dark glyph) for an on/off state.
struct MacActionTile: View {
    var title: String
    var icon: String
    var tint: Color
    var isActive: Bool = false
    var minHeight: CGFloat = 62
    var action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.orbitPalette) private var palette
    @Environment(\.orbitSurfaceLevel) private var surfaceLevel

    private var fill: Color {
        if isActive { return palette.primaryFill }
        if hovered && isEnabled { return palette.surface3 }
        return surfaceLevel > 0 ? palette.surface3 : palette.surface2
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isActive ? palette.onPrimary : palette.text1)
                    .frame(height: 20)
                Text(title)
                    .font(.orbitFootnote.weight(.medium))
                    .foregroundStyle(isActive ? palette.onPrimary : palette.text2)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .padding(.horizontal, 6)
            .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(OrbitPlainPressStyle())
        .animation(.easeOut(duration: 0.12), value: hovered)
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

// MARK: - Cards

/// A metric tile (§3.2): the name, the value with its unit, one line of detail and exactly one picture — a 4 pt bar
/// when the reading has a fraction, else a sparkline. The value turns `warning`/`danger` when the reading is hot.
/// `icon`, `accent` and `showsRing` are accepted for older call sites and not drawn.
struct MacMetricCard: View {
    let title: String
    let subtitle: String
    let valueText: String
    let progress: Double?
    let icon: String
    let accent: Color
    var detail: String? = nil
    var history: [Double] = []
    var showsRing: Bool = false
    @Environment(\.orbitPalette) private var palette

    private var caption: String? {
        if let detail, !detail.isEmpty { return detail }
        return subtitle.isEmpty ? nil : subtitle
    }

    var body: some View {
        let split = OrbitValueText.split(valueText)
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.orbitSubheadStrong)
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            OrbitValueText(split.value, unit: split.unit, style: .stat, color: palette.valueColor(progress))
                .frame(maxWidth: .infinity, alignment: .leading)
            if let caption {
                Text(caption)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
            if let progress, progress.isFinite {
                MacBar(progress: progress)
            } else if history.count >= 3 {
                MacSparkline(values: history, tint: palette.accent)
                    .frame(height: 28)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
        .background(palette.surface1, in: RoundedRectangle(cornerRadius: OrbitRadius.tile, style: .continuous))
        .help(subtitle)
        .accessibilityElement(children: .combine)
    }
}

/// A 4 pt capsule bar: the accent (or the heat colour) on its 18 % track.
struct MacBar: View {
    var progress: Double
    var height: CGFloat = 4
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let clamped = min(1, max(0, progress.isFinite ? progress : 0))
        let tint = palette.loadTint(clamped)
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.18))
                Capsule().fill(tint).frame(width: max(height, geometry.size.width * clamped))
            }
        }
        .frame(height: height)
        .animation(reduceMotion ? nil : OrbitMotion.ring, value: clamped)
        .accessibilityHidden(true)
    }
}

/// A quiet notice: a plain glyph, a title and one or two sentences on a `surface1` card. `tint` is not drawn,
/// except that an orange or red one marks the glyph as a warning.
struct MacNotice: View {
    var title: String
    var message: String
    var icon: String = "info.circle"
    var tint: Color = .cyan
    @Environment(\.orbitPalette) private var palette

    private var isWarning: Bool { tint == .orange || tint == .red || tint == .yellow }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isWarning ? palette.warning : palette.text2)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.orbitSubheadStrong).foregroundStyle(palette.text1)
                Text(message)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface1, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// The empty state (§3.8): a light glyph, a title, one sentence that says what to do and at most one action.
struct MacEmptyState: View {
    var icon: String
    var title: String
    var message: String
    var tint: Color = .cyan
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        OrbitEmptyState(icon: icon, title: title, message: message, actionTitle: actionTitle, action: action)
    }
}

/// Standard content column used by every section: constrained width, padding.
struct MacPage<Content: View>: View {
    var maxWidth: CGFloat = 1180
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(showsIndicators: true) {
            content
                .frame(maxWidth: maxWidth, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
        }
    }
}

/// The one quiet demo line (§4.3): "● Demo · sample data" and a text button to connect a real PC.
struct MacDemoLine: View {
    var message = "Demo · sample data"
    var actionTitle = "Connect your PC"
    var action: () -> Void
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            OrbitStatusPill(.demo, text: message)
            Spacer(minLength: 8)
            Button(actionTitle, action: action)
                .buttonStyle(OrbitTextButtonStyle())
        }
    }
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        let rgb = hex.count == 6 ? value : 0x4DD9F7
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255, opacity: 1)
    }
}
