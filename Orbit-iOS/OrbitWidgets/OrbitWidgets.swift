import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// iOS registers at most ten widgets from one bundle block and silently drops the rest: when the
/// Buttons widget became the tenth entry, the Live Activity (eleventh) lost its descriptor and every
/// activity was ended right after it started ("Activity had no descriptor"). So the activity comes
/// first, and the telemetry widgets live in their own nested bundle. Keep every block at ten or fewer.
@main
struct OrbitWidgets: WidgetBundle {
    var body: some Widget {
        OrbitMonitorActivity()
        OrbitShortcutsWidget()
        OrbitDeckWidget()
        OrbitTelemetryWidgets().body
        if #available(iOSApplicationExtension 18.0, *) {
            OrbitWakeControlCenterWidget()
            OrbitShutdownControlCenterWidget()
            OrbitSleepControlCenterWidget()
            OrbitDeckControl()
        }
    }
}

/// The eight telemetry widgets, nested so the main bundle stays under the ten-widget limit.
struct OrbitTelemetryWidgets: WidgetBundle {
    var body: some Widget {
        OrbitOverviewWidget()
        OrbitGamingWidget()
        OrbitPowerWidget()
        OrbitThermalWidget()
        OrbitCoolingWidget()
        OrbitStorageWidget()
        OrbitNetworkWidget()
        OrbitMetricWidget()
    }
}

// MARK: - Shared look
//
// Every widget is drawn with the app's tokens (Shared/OrbitDesignSystem.swift): a solid `bg0` container, the PC
// name in `footnote.semibold` with a status dot, rings in the theme accent only for real percentages, numbers in
// SF Pro Rounded with their unit in `text2`. On the tinted and clear Home Screens iOS draws every view in one of two
// colours and keeps only its opacity, so there the palette turns monochrome: text levels become opacities, fills
// become translucent (an opaque button would swallow its label) and only ring fills and button glyphs join the tint.

enum OrbitWidgetStyle {
    static let dashboardURL = URL(string: "orbit://dashboard")!
    static let remoteURL = URL(string: "orbit://remote")!

    /// The app's palette (its theme and background, from the App Group), or `theme` instead of the app's theme.
    /// Dark, like the app.
    static func palette(theme: String? = nil) -> OrbitPalette { OrbitSharedAppearance.palette(theme: theme) }
}

extension OrbitPalette {
    /// The palette for the tinted and clear Home Screens and the vibrant Lock Screen, where iOS keeps only each
    /// view's opacity: the text levels become white at falling opacities, surfaces become translucent, and the heat
    /// colours fold into the one colour (the rings still show the load by their length).
    var widgetMonochrome: OrbitPalette { OrbitPalette(monochromeFrom: self) }

    private init(monochromeFrom base: OrbitPalette) {
        let white = Color.white
        isDark = true
        bg0 = base.bg0
        surface1 = white.opacity(0.10)
        surface2 = white.opacity(0.16)
        surface3 = white.opacity(0.22)
        hairline = white.opacity(0.20)
        separator = white.opacity(0.18)
        text1 = white
        text2 = white.opacity(0.62)
        text3 = white.opacity(0.45)
        glyph = white.opacity(0.40)
        disabled = white.opacity(0.30)
        primaryFill = white.opacity(0.24)
        onPrimary = white
        scrim = Color.black.opacity(0.4)
        accent = white
        accentText = white
        track = white.opacity(0.18)
        positive = white
        warning = white
        danger = white
    }
}

/// The look every widget shares: the palette for the Home Screen's rendering mode, the `bg0` container, and a
/// Dynamic Type limit, so text grows with the user's setting but the fixed widget frame never cuts it off.
private struct OrbitWidgetAppearance: ViewModifier {
    var theme: String?
    @Environment(\.widgetRenderingMode) private var renderingMode

    func body(content: Content) -> some View {
        let palette = OrbitWidgetStyle.palette(theme: theme)
        content
            .environment(\.orbitPalette, renderingMode == .fullColor ? palette : palette.widgetMonochrome)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .containerBackground(for: .widget) { palette.bg0 }
    }
}

extension View {
    /// The shared widget look (see `OrbitWidgetAppearance`), with `theme` instead of the app's theme when set.
    func orbitWidgetAppearance(theme: String? = nil) -> some View {
        modifier(OrbitWidgetAppearance(theme: theme))
    }
}

/// The PC's state as a status dot: `positive` while the reading is fresh, `warning` once it is old,
/// `text3` when the PC is away or nothing is known.
enum OrbitWidgetStatus {
    case live, stale, offline

    func color(_ palette: OrbitPalette) -> Color {
        switch self {
        case .live: palette.positive
        case .stale: palette.warning
        case .offline: palette.text3
        }
    }

    var accessibilityText: String {
        switch self {
        case .live: String(localized: "Online")
        case .stale: String(localized: "Last reading")
        case .offline: String(localized: "Offline")
        }
    }
}

/// Every widget's first line: the PC name in `footnote.semibold`, its status dot, and an optional trailing view.
struct OrbitWidgetHeader<Trailing: View>: View {
    var title: String
    var status: OrbitWidgetStatus?
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.text1)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .allowsTightening(true)
                .layoutPriority(1)
            if let status {
                Circle()
                    .fill(status.color(palette))
                    .frame(width: 7, height: 7)
                    .accessibilityLabel(status.accessibilityText)
            }
            Spacer(minLength: 4)
            trailing()
        }
        .accessibilityElement(children: .combine)
    }
}

extension OrbitWidgetHeader where Trailing == EmptyView {
    init(title: String, status: OrbitWidgetStatus? = nil) {
        self.init(title: title, status: status) { EmptyView() }
    }
}

// MARK: Rings and numbers

/// The ring itself: a full-circle track and a round-capped fill from the top. Only the fill is
/// `.widgetAccentable()`, so the tinted Home Screen shows the load in the tint over a neutral track (an accentable
/// track would turn into a faint copy of the fill). `nil` progress draws the track only, never a fake fill.
struct OrbitWidgetRingTrack: View {
    var progress: Double?
    var tint: Color
    var lineWidth: CGFloat
    @Environment(\.orbitPalette) private var palette
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        ZStack {
            Circle()
                .stroke(renderingMode == .fullColor ? tint.opacity(palette.isDark ? 0.18 : 0.14) : palette.track, lineWidth: lineWidth)
            if let progress, progress.isFinite {
                Circle()
                    .trim(from: 0, to: min(1, max(0.001, progress)))
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .widgetAccentable()
            }
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }
}

/// A ring with its value inside, sized to the square it is given (like the app's `OrbitRingStat`): the stroke is
/// about a tenth of the diameter, the number SF Pro Rounded bold with `%` and `°` beside it and other units (fps, W,
/// GB) under it, and an optional label under the number once the ring is big enough to hold it. Loads take the heat
/// colours from 85 % and 95 %; temperatures, power and FPS stay in the accent.
struct OrbitWidgetRing: View {
    var progress: Double?
    var value: String
    var unit: String = ""
    var label: String? = nil
    /// Loads recolour at 85 % and 95 %.
    var isLoad = true
    /// A countdown or another fixed colour instead of the accent / heat colour.
    var tint: Color? = nil
    @Environment(\.orbitPalette) private var palette

    static func lineWidth(for diameter: CGFloat) -> CGFloat {
        diameter < 26 ? 2.5 : max(3, (diameter * 0.1).rounded())
    }

    var body: some View {
        GeometryReader { proxy in
            let diameter = min(proxy.size.width, proxy.size.height)
            let stroke = Self.lineWidth(for: diameter)
            let inlineUnit = unit == "%" || unit == "°"
            // The label (or a unit like "fps") goes under the number only where it stays legible.
            let caption = diameter >= 50 ? (label ?? (inlineUnit || unit.isEmpty ? nil : unit)) : nil
            let valueSize = diameter * (caption == nil ? 0.3 : 0.26)
            ZStack {
                OrbitWidgetRingTrack(progress: progress, tint: resolvedTint, lineWidth: stroke)
                VStack(spacing: 0) {
                    OrbitWidgetNumber(value: value, unit: inlineUnit ? unit : "", size: valueSize, unitScale: 0.55)
                    if let caption {
                        Text(verbatim: caption)
                            .font(.system(size: max(10, diameter * 0.13), weight: .semibold))
                            .foregroundStyle(palette.text2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .allowsTightening(true)
                    }
                }
                .padding(stroke + diameter * 0.07)
            }
            .frame(width: diameter, height: diameter)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([label, value + unit].compactMap { $0 }.joined(separator: " "))
    }

    private var resolvedTint: Color {
        if let tint { return tint }
        return isLoad ? palette.loadTint(progress) : palette.accent
    }
}

/// A number in SF Pro Rounded with monospaced digits and its unit in `text2` (`%` hugs the number, other units keep a
/// space; `°` is part of the number, like the Weather app's "62°"), shrinking as one piece, never below 60 %.
struct OrbitWidgetNumber: View {
    var value: String
    var unit: String = ""
    var size: CGFloat
    var weight: Font.Weight = .bold
    var color: Color? = nil
    /// The unit's size as a share of the number's (capped between 11 and 17 pt).
    var unitScale: CGFloat = 0.42
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        let number = Text(verbatim: value)
            .font(.system(size: size, weight: weight, design: .rounded).monospacedDigit())
            .foregroundStyle(color ?? palette.text1)
        Group {
            if unit.isEmpty || value == "—" {
                number
            } else if unit.hasPrefix("°") {
                Text(verbatim: value + unit)
                    .font(.system(size: size, weight: weight, design: .rounded).monospacedDigit())
                    .foregroundStyle(color ?? palette.text1)
            } else {
                let hugs = unit == "%"
                let unitText = Text(verbatim: (hugs ? "" : " ") + unit)
                    .font(.system(size: min(17, max(11, size * unitScale)), weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.text2)
                Text("\(number)\(unitText)")
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .allowsTightening(true)
        .contentTransition(.numericText())
    }
}

/// A reading as a label over a big number, for values without a natural 0–100 % (temperatures, watts, fans, clocks,
/// FPS, throughput), where a ring would need an invented scale. Hot temperatures turn the number `warning`/`danger`.
struct OrbitWidgetStat: View {
    var label: String
    var value: String
    var unit: String = ""
    var size: CGFloat = 28
    var color: Color? = nil
    var alignment: HorizontalAlignment = .leading
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .allowsTightening(true)
            OrbitWidgetNumber(value: value, unit: unit, size: size, weight: .semibold, color: color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value)\(unit == "%" || unit.hasPrefix("°") ? "" : " ")\(unit)")
    }
}

/// No readings: a glyph, what is wrong in a few words, what to do, and one action (Wake when the PC is away).
struct OrbitWidgetEmptyState<Action: View>: View {
    var systemImage: String
    var title: String
    var message: String?
    @ViewBuilder var action: () -> Action
    @Environment(\.orbitPalette) private var palette
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if family == .systemSmall {
            VStack(alignment: .leading, spacing: 4) {
                Spacer(minLength: 0)
                glyph(size: 20)
                titleText
                if let message {
                    messageText(message, lines: 2)
                }
                Spacer(minLength: 0)
                action()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 6) {
                glyph(size: family == .systemLarge ? 34 : 26)
                titleText
                if let message {
                    messageText(message, lines: 2)
                }
                action()
                    .padding(.top, 6)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 300)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func glyph(size: CGFloat) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: size, weight: .light))
            .foregroundStyle(palette.text3)
            .padding(.bottom, 2)
            .accessibilityHidden(true)
    }

    private var titleText: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.text1)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func messageText(_ message: String, lines: Int) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(palette.text2)
            .lineLimit(lines)
            .minimumScaleFactor(0.85)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension OrbitWidgetEmptyState where Action == EmptyView {
    init(systemImage: String, title: String, message: String?) {
        self.init(systemImage: systemImage, title: title, message: message) { EmptyView() }
    }
}

// MARK: - Power buttons

enum OrbitPowerAction {
    case wake, sleep, shutdown, lock

    var title: String {
        switch self {
        case .wake: String(localized: "Wake")
        case .sleep: String(localized: "Sleep")
        case .shutdown: String(localized: "Shut down")
        case .lock: String(localized: "Lock")
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .wake: String(localized: "Wake PC")
        case .sleep: String(localized: "Sleep PC")
        case .shutdown: String(localized: "Shut down PC")
        case .lock: String(localized: "Lock PC")
        }
    }

    var symbol: String {
        switch self {
        case .wake: "power"
        case .sleep: "moon.fill"
        case .shutdown: "power"
        case .lock: "lock.fill"
        }
    }

    /// Sleep, Shut down and Wake need Orbit Pro; Lock doesn't (like Lock PC in the app).
    var needsPro: Bool { self != .lock }
}

/// Runs a power action (Orbit Pro for everything but Lock); without Pro the same label opens the Orbit Pro sheet
/// and is drawn as locked (`content(true)`).
struct OrbitPowerGate<Content: View>: View {
    var action: OrbitPowerAction
    var pcID: String? = nil
    @ViewBuilder var content: (_ locked: Bool) -> Content

    var body: some View {
        if !action.needsPro || OrbitProEntitlement.cachedIsUnlocked {
            switch action {
            case .wake:
                Button(intent: OrbitWidgetWakePCIntent(pcID: pcID)) { content(false) }.buttonStyle(.plain)
            case .sleep:
                Button(intent: OrbitWidgetSleepPCIntent(pcID: pcID)) { content(false) }.buttonStyle(.plain)
            case .shutdown:
                Button(intent: OrbitWidgetShutdownPCIntent(pcID: pcID)) { content(false) }.buttonStyle(.plain)
            case .lock:
                Button(intent: OrbitWidgetLockPCIntent(pcID: pcID)) { content(false) }.buttonStyle(.plain)
            }
        } else {
            Link(destination: OrbitProEntitlement.upgradeURL) { content(true) }
        }
    }
}

/// A `surface2` capsule with a glyph and a label, the widgets' secondary button. Shut down's label is `danger`;
/// a locked action shows a lock in `text2`. The glyph joins the tint on the tinted Home Screen.
struct OrbitWidgetCapsuleLabel: View {
    var title: String
    var systemImage: String
    var locked = false
    var destructive = false
    var height: CGFloat = 36
    var fullWidth = true
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: locked ? "lock.fill" : systemImage)
                .font(.system(size: height >= 36 ? 13 : 12, weight: .semibold))
                .foregroundStyle(locked ? palette.text2 : (destructive ? palette.danger : palette.text1))
                .widgetAccentable(!locked)
            Text(title)
                .font((height >= 36 ? Font.subheadline : Font.caption).weight(.semibold))
                .foregroundStyle(locked ? palette.text2 : (destructive ? palette.danger : palette.text1))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .allowsTightening(true)
        }
        .padding(.horizontal, height >= 36 ? 14 : 12)
        .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height)
        .background(palette.surface2, in: Capsule())
        .contentShape(Capsule())
    }
}

/// A rounded `surface2` tile with a glyph over a label, for grids of actions (Power & Quick Controls, Buttons). It
/// fills the cell it is given, so the grid adapts to every widget size. The tile's height picks one type size for
/// the whole grid (every cell is as tall): `caption` on two lines where there is room, `caption2` in a small widget,
/// one line in an iPhone SE's, and only the glyph where even that doesn't fit (VoiceOver still reads the title).
struct OrbitWidgetTileLabel: View {
    var title: String
    var systemImage: String
    var glyphColor: Color? = nil
    var locked = false
    var destructive = false
    /// A small mark in the top corner (Orbit Pro lock, "asks first").
    var badge: String? = nil
    var badgeColor: Color? = nil
    /// Two lines where the tile is tall enough (four tiles), one in a dense grid.
    var titleLines = 2
    @Environment(\.orbitPalette) private var palette

    private var labelColor: Color { locked ? palette.text2 : (destructive ? palette.danger : palette.text1) }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            Group {
                if height >= 58 {
                    stack(font: .caption.weight(.semibold), lines: titleLines)
                } else if height >= 48 {
                    stack(font: .caption2.weight(.semibold), lines: titleLines)
                } else if height >= 36 {
                    stack(font: .caption2.weight(.semibold), lines: 1)
                } else {
                    glyph
                }
            }
            .padding(.horizontal, 4)
            .frame(width: proxy.size.width, height: height)
        }
        .background(palette.surface2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if let badge {
                Image(systemName: badge)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(badgeColor ?? palette.text2)
                    .padding(6)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var glyph: some View {
        Image(systemName: systemImage)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(locked ? palette.text2 : (glyphColor ?? labelColor))
            .frame(height: 16)
            .widgetAccentable(!locked)
    }

    private func stack(font: Font, lines: Int) -> some View {
        VStack(spacing: 3) {
            glyph
            Text(title)
                .font(font)
                .foregroundStyle(labelColor)
                .multilineTextAlignment(.center)
                .lineLimit(lines)
                .minimumScaleFactor(0.85)
                .allowsTightening(true)
        }
    }
}

/// A power action as a capsule button.
struct OrbitPowerPill: View {
    var action: OrbitPowerAction
    var compact = false
    var pcID: String? = nil
    var showsTitle = true
    var fullWidth = false

    var body: some View {
        OrbitPowerGate(action: action, pcID: pcID) { locked in
            Group {
                if showsTitle {
                    OrbitWidgetCapsuleLabel(title: action.title, systemImage: action.symbol, locked: locked,
                                            destructive: action == .shutdown, height: compact ? 32 : 36, fullWidth: fullWidth)
                } else {
                    OrbitWidgetIconCircle(systemImage: locked ? "lock.fill" : action.symbol, diameter: compact ? 32 : 36,
                                          destructive: action == .shutdown && !locked)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(locked ? "\(action.accessibilityTitle), needs Orbit Pro" : action.accessibilityTitle)
        }
    }
}

/// A power action as a grid tile.
struct OrbitPowerTile: View {
    var action: OrbitPowerAction
    var pcID: String? = nil

    var body: some View {
        OrbitPowerGate(action: action, pcID: pcID) { locked in
            OrbitWidgetTileLabel(title: action.title, systemImage: action.symbol, locked: locked,
                                 destructive: action == .shutdown, badge: locked ? "lock.fill" : nil)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(locked ? "\(action.accessibilityTitle), needs Orbit Pro" : action.accessibilityTitle)
        }
    }
}

/// A round `surface2` icon button (End Live Activity, icon-only power actions).
struct OrbitWidgetIconCircle: View {
    var systemImage: String
    var diameter: CGFloat = 36
    var destructive = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: diameter * 0.38, weight: .semibold))
            .foregroundStyle(destructive ? palette.danger : palette.text1)
            .frame(width: diameter, height: diameter)
            .background(palette.surface2, in: Circle())
            .contentShape(Circle())
    }
}

// MARK: - Power & Quick Controls widget

private struct ShortcutEntry: TimelineEntry {
    var date: Date
    var pcName: String
    var feedback: String?
}

private struct ShortcutProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShortcutEntry {
        ShortcutEntry(date: Date(), pcName: "Gaming PC", feedback: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (ShortcutEntry) -> Void) {
        let name = OrbitWidgetConnectionStore.defaultConnection()?.name ?? (context.isPreview ? "Gaming PC" : String(localized: "Your PC"))
        completion(ShortcutEntry(date: Date(), pcName: name, feedback: OrbitWidgetConnectionStore.recentPowerFeedback()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ShortcutEntry>) -> Void) {
        let saved = OrbitWidgetConnectionStore.defaultConnection()?.name
        #if DEBUG
        let name = OrbitWidgetConnectionStore.debugWidgetDemo != nil ? "Gaming PC" : (saved ?? String(localized: "Your PC"))
        #else
        let name = saved ?? String(localized: "Your PC")
        #endif
        let feedback = OrbitWidgetConnectionStore.recentPowerFeedback()
        var entries = [ShortcutEntry(date: Date(), pcName: name, feedback: feedback)]
        if feedback != nil {
            entries.append(ShortcutEntry(date: Date().addingTimeInterval(45), pcName: name, feedback: nil))
        }
        completion(Timeline(entries: entries, policy: .after(Date().addingTimeInterval(15 * 60))))
    }
}

struct OrbitShortcutsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OrbitShortcuts", provider: ShortcutProvider()) { entry in
            OrbitShortcutsView(entry: entry)
                .orbitWidgetAppearance()
        }
        .configurationDisplayName("Orbit Power & Quick Controls")
        .description("Wake, sleep, lock or shut down your PC, and jump straight to it in Orbit.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

/// Small: Wake · Sleep / Lock · Shut down as tiles. Medium: the four tiles in a row, then PC and Remote.
/// Lock Screen: Wake in a circle, or the PC with Wake and Shut down.
private struct OrbitShortcutsView: View {
    var entry: ShortcutEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        switch family {
        case .accessoryCircular:
            OrbitPowerGate(action: .wake) { locked in
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 1) {
                        Image(systemName: locked ? "lock.fill" : "power")
                            .font(.system(size: 20, weight: .semibold))
                        Text("Wake")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .widgetAccentable()
                }
            }
            .accessibilityLabel(String(localized: "Wake PC with Orbit"))
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.pcName)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .widgetAccentable()
                HStack(spacing: 6) {
                    lockScreenButton(.wake)
                    lockScreenButton(.shutdown)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemMedium:
            VStack(alignment: .leading, spacing: 8) {
                header
                HStack(spacing: 8) {
                    OrbitPowerTile(action: .wake)
                    OrbitPowerTile(action: .sleep)
                    OrbitPowerTile(action: .lock)
                    OrbitPowerTile(action: .shutdown)
                }
                HStack(spacing: 8) {
                    shortcut(String(localized: "PC"), symbol: "desktopcomputer", url: OrbitWidgetStyle.dashboardURL)
                    shortcut(String(localized: "Remote"), symbol: "computermouse", url: OrbitWidgetStyle.remoteURL)
                }
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                header
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        OrbitPowerTile(action: .wake)
                        OrbitPowerTile(action: .sleep)
                    }
                    HStack(spacing: 8) {
                        OrbitPowerTile(action: .lock)
                        OrbitPowerTile(action: .shutdown)
                    }
                }
            }
        }
    }

    /// The PC name; for 45 seconds after a tap, the result of that tap instead.
    @ViewBuilder
    private var header: some View {
        if let feedback = entry.feedback {
            Text(feedback)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.text1)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            OrbitWidgetHeader(title: entry.pcName)
        }
    }

    private func shortcut(_ title: String, symbol: String, url: URL) -> some View {
        Link(destination: url) {
            OrbitWidgetCapsuleLabel(title: title, systemImage: symbol, height: 32)
        }
    }

    /// A Lock Screen capsule: "Wake", and "Shut down" (or "Off" where it doesn't fit).
    private func lockScreenButton(_ action: OrbitPowerAction) -> some View {
        OrbitPowerGate(action: action) { locked in
            ViewThatFits(in: .horizontal) {
                lockScreenCapsule(action.title, symbol: locked ? "lock.fill" : action.symbol)
                lockScreenCapsule(action == .shutdown ? String(localized: "Off") : action.title, symbol: locked ? "lock.fill" : action.symbol)
            }
            .accessibilityLabel(locked ? "\(action.accessibilityTitle), needs Orbit Pro" : action.accessibilityTitle)
        }
    }

    private func lockScreenCapsule(_ title: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(title).lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .frame(minHeight: 26)
        .background(AccessoryWidgetBackground().clipShape(Capsule()))
        .fixedSize()
    }
}

// MARK: - iOS 18+ Control Center, Lock Screen & Action Button Controls

@available(iOSApplicationExtension 18.0, *)
struct OrbitWakeControlCenterWidget: ControlWidget {
    static let kind: String = "com.dimitrie.orbit.control.wake"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OrbitWidgetWakePCIntent()) {
                Label("Wake PC", systemImage: "power")
            }
        }
        .displayName("Wake PC")
        .description("Turns on your PC with Wake-on-LAN, from Control Center, the Lock Screen or the Action button.")
    }
}

@available(iOSApplicationExtension 18.0, *)
struct OrbitShutdownControlCenterWidget: ControlWidget {
    static let kind: String = "com.dimitrie.orbit.control.shutdown"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OrbitWidgetShutdownPCIntent()) {
                Label("Shut Down PC", systemImage: "power.circle.fill")
            }
        }
        .displayName("Shut Down PC")
        .description("Shuts down your Windows PC. Windows counts down first, and you can cancel from the Live Activity.")
    }
}

@available(iOSApplicationExtension 18.0, *)
struct OrbitSleepControlCenterWidget: ControlWidget {
    static let kind: String = "com.dimitrie.orbit.control.sleep"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OrbitWidgetSleepPCIntent()) {
                Label("Sleep PC", systemImage: "moon.fill")
            }
        }
        .displayName("Sleep PC")
        .description("Puts your Windows PC to sleep. Wake it again from Orbit.")
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Power & Quick Controls · small", as: .systemSmall) {
    OrbitShortcutsWidget()
} timeline: {
    ShortcutEntry(date: Date(), pcName: "Gaming PC", feedback: nil)
    ShortcutEntry(date: Date(), pcName: "Gaming PC", feedback: "Wake-on-LAN sent to Gaming PC.")
}

#Preview("Power & Quick Controls · medium", as: .systemMedium) {
    OrbitShortcutsWidget()
} timeline: {
    ShortcutEntry(date: Date(), pcName: "Gaming PC", feedback: nil)
    ShortcutEntry(date: Date(), pcName: "A rather long PC name for the header", feedback: nil)
}

#Preview("Power & Quick Controls · circular", as: .accessoryCircular) {
    OrbitShortcutsWidget()
} timeline: {
    ShortcutEntry(date: Date(), pcName: "Gaming PC", feedback: nil)
}

#Preview("Power & Quick Controls · rectangular", as: .accessoryRectangular) {
    OrbitShortcutsWidget()
} timeline: {
    ShortcutEntry(date: Date(), pcName: "Gaming PC", feedback: nil)
}
#endif
