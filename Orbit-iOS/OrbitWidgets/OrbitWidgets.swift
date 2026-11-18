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

enum OrbitWidgetStyle {
    static let dashboardURL = URL(string: "orbit://dashboard")!
    static let remoteURL = URL(string: "orbit://remote")!

    /// The app's palette (its theme and background, from the App Group), or `theme` instead of the app's theme.
    static func palette(theme: String? = nil) -> OrbitPalette { OrbitSharedAppearance.palette(theme: theme) }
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
}

/// Every widget's first line: the PC name in `caption.semibold`, its status dot, and an optional trailing view.
struct OrbitWidgetHeader<Trailing: View>: View {
    var title: String
    var status: OrbitWidgetStatus?
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.text1)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .layoutPriority(1)
            if let status {
                Circle()
                    .fill(status.color(palette))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 4)
            trailing()
        }
    }
}

extension OrbitWidgetHeader where Trailing == EmptyView {
    init(title: String, status: OrbitWidgetStatus? = nil) {
        self.init(title: title, status: status) { EmptyView() }
    }
}

/// A ring with its value inside: `OrbitRing` (accent, `warning` from 85 %, `danger` from 95 % for loads) marked
/// `.widgetAccentable()` for the tinted Home Screen, the number in SF Pro Rounded and an optional label under it.
struct OrbitWidgetRing: View {
    var progress: Double?
    var value: String
    var unit: String = ""
    var label: String? = nil
    var diameter: CGFloat
    /// Loads recolour at 85 % and 95 %; temperatures, power and FPS stay in the accent.
    var isLoad = true
    @Environment(\.orbitPalette) private var palette

    private var lineWidth: CGFloat { diameter >= 60 ? 7 : (diameter >= 36 ? 5 : 3) }

    var body: some View {
        let inlineUnit = unit == "%" || unit == "°"
        ZStack {
            OrbitRing(progress: progress, tint: isLoad ? palette.loadTint(progress) : palette.accent, lineWidth: lineWidth)
                .widgetAccentable()
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(verbatim: value)
                        .font(.system(size: diameter * 0.28, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.text1)
                    if inlineUnit {
                        Text(verbatim: unit)
                            .font(.system(size: diameter * 0.16, weight: .semibold, design: .rounded))
                            .foregroundStyle(palette.text2)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .allowsTightening(true)
                if let caption = label ?? (inlineUnit || unit.isEmpty ? nil : unit) {
                    Text(caption)
                        .font(.system(size: max(9, diameter * 0.14), weight: .semibold))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .padding(lineWidth + 4)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([label, value + unit].compactMap { $0 }.joined(separator: " "))
    }
}

// MARK: - Power buttons

enum OrbitPowerAction {
    case wake, sleep, shutdown, lock

    var title: String {
        switch self {
        case .wake: "Wake"
        case .sleep: "Sleep"
        case .shutdown: "Shut down"
        case .lock: "Lock"
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .wake: "Wake PC"
        case .sleep: "Sleep PC"
        case .shutdown: "Shut down PC"
        case .lock: "Lock PC"
        }
    }

    var symbol: String {
        switch self {
        case .wake: "power"
        case .sleep: "moon"
        case .shutdown: "power"
        case .lock: "lock"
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
/// a locked action shows a lock in `text2`.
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
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(locked ? palette.text2 : palette.text1)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(locked ? palette.text2 : (destructive ? palette.danger : palette.text1))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height)
        .background(palette.surface2, in: Capsule())
        .contentShape(Capsule())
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
                                            destructive: action == .shutdown, height: compact ? 30 : 36, fullWidth: fullWidth)
                } else {
                    OrbitWidgetIconCircle(systemImage: locked ? "lock.fill" : action.symbol, diameter: compact ? 30 : 36)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(locked ? "\(action.accessibilityTitle), needs Orbit Pro" : action.accessibilityTitle)
        }
    }
}

/// A round `surface2` icon button (Open Orbit, End Live Activity).
struct OrbitWidgetIconCircle: View {
    var systemImage: String
    var diameter: CGFloat = 36
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: diameter * 0.36, weight: .semibold))
            .foregroundStyle(palette.text1)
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
        ShortcutEntry(date: Date(), pcName: "Your PC", feedback: nil)
    }
    func getSnapshot(in context: Context, completion: @escaping (ShortcutEntry) -> Void) {
        let name = OrbitWidgetConnectionStore.defaultConnection()?.name ?? "Your PC"
        completion(ShortcutEntry(date: Date(), pcName: name, feedback: OrbitWidgetConnectionStore.recentPowerFeedback()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShortcutEntry>) -> Void) {
        let name = OrbitWidgetConnectionStore.defaultConnection()?.name ?? "Your PC"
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
            let palette = OrbitWidgetStyle.palette()
            OrbitShortcutsView(entry: entry)
                .environment(\.orbitPalette, palette)
                .containerBackground(for: .widget) { palette.bg0 }
        }
        .configurationDisplayName("Orbit Power & Quick Controls")
        .description("Interactive Power On (Wake-on-LAN), Shut Down, Sleep, and instant shortcuts to your PC.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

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
                    Image(systemName: locked ? "lock.fill" : "power")
                        .font(.system(size: 18, weight: .bold))
                }
            }
            .accessibilityLabel("Power On PC with Orbit")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.pcName)
                    .font(.headline)
                    .lineLimit(1)
                    .widgetAccentable()
                HStack(spacing: 10) {
                    OrbitPowerGate(action: .wake) { locked in
                        Label("Wake", systemImage: locked ? "lock.fill" : "power")
                    }
                    OrbitPowerGate(action: .shutdown) { locked in
                        Label("Off", systemImage: locked ? "lock.fill" : "power.circle")
                    }
                }
                .font(.caption.weight(.semibold))
            }
        case .systemMedium:
            VStack(alignment: .leading, spacing: 10) {
                header
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    OrbitPowerPill(action: .wake, fullWidth: true)
                    OrbitPowerPill(action: .sleep, fullWidth: true)
                    OrbitPowerPill(action: .shutdown, fullWidth: true)
                }
                HStack(spacing: 8) {
                    shortcut("PC", symbol: "desktopcomputer", url: OrbitWidgetStyle.dashboardURL)
                    shortcut("Remote", symbol: "computermouse", url: OrbitWidgetStyle.remoteURL)
                }
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                header
                Spacer(minLength: 0)
                OrbitPowerPill(action: .wake, fullWidth: true)
                OrbitPowerPill(action: .shutdown, fullWidth: true)
            }
        }
    }

    /// The PC name, then for 45 seconds after a tap the result of that tap.
    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            OrbitWidgetHeader(title: entry.pcName)
            if let feedback = entry.feedback {
                Text(feedback)
                    .font(.caption2)
                    .foregroundStyle(palette.text2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func shortcut(_ title: String, symbol: String, url: URL) -> some View {
        Link(destination: url) {
            OrbitWidgetCapsuleLabel(title: title, systemImage: symbol)
        }
    }
}

// MARK: - iOS 18+ Control Center, Lock Screen & Action Button Controls

@available(iOSApplicationExtension 18.0, *)
struct OrbitWakeControlCenterWidget: ControlWidget {
    static let kind: String = "com.dimitrie.orbit.control.wake"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OrbitWidgetWakePCIntent()) {
                Label("Power On PC", systemImage: "power")
            }
        }
        .displayName("Power On PC (Wake)")
        .description("Turns on your paired PC using Wake-on-LAN directly from Control Center or Lock Screen.")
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
        .description("Safely shuts down your paired Windows PC from Control Center.")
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
        .description("Puts your paired Windows PC into sleep mode from Control Center.")
    }
}

#if DEBUG
#Preview("Power & Quick Controls · medium", as: .systemMedium) {
    OrbitShortcutsWidget()
} timeline: {
    ShortcutEntry(date: Date(), pcName: "Gaming PC", feedback: nil)
}
#endif
