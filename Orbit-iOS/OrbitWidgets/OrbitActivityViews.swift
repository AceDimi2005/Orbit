import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Live Activity & Dynamic Island
//
// The Lock Screen banner, the Dynamic Island (compact, minimal and expanded) and the Smart Stack on
// Apple Watch / CarPlay, drawn with the design system's tokens (Shared/OrbitDesignSystem.swift): the PC name,
// a status dot, rings in the theme accent, numbers in SF Pro Rounded. iOS lets Orbit update the activity only
// while the app runs, so a reading can be minutes old when the phone is locked: it then stays on screen,
// dimmed, with the time it was taken, instead of turning into dashes.
//
// While Windows counts down to Shut Down or Restart, the countdown replaces the readings everywhere, with a
// Cancel button (`OrbitCancelPowerCountdownIntent`, Shared/OrbitActivityAttributes.swift).

struct OrbitMonitorActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OrbitActivityAttributes.self) { context in
            let look = OrbitActivityLook(context)
            OrbitActivityLockScreen(context: context)
                .environment(\.orbitPalette, look.palette)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .activityBackgroundTint(look.palette.bg0)
                .activitySystemActionForegroundColor(look.palette.text1)
                .widgetURL(OrbitActivityLook.dashboardURL)
        } dynamicIsland: { context in
            let look = OrbitActivityLook(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    OrbitIslandLeading(look: look).orbitIsland(look)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    OrbitIslandTrailing(look: look).orbitIsland(look)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    OrbitIslandBottom(look: look).orbitIsland(look)
                }
            } compactLeading: {
                OrbitIslandRing(look: look, diameter: 18)
                    .orbitIsland(look, maxTextSize: .large)
                    .padding(.leading, 2)
            } compactTrailing: {
                OrbitIslandCompactValue(look: look)
                    .orbitIsland(look, maxTextSize: .large)
            } minimal: {
                OrbitIslandRing(look: look, diameter: 20)
                    .orbitIsland(look, maxTextSize: .large)
            }
            .widgetURL(OrbitActivityLook.dashboardURL)
            .keylineTint(look.countdown != nil ? look.palette.warning : look.palette.accent)
        }
        .orbitSmartStackFamilies()
    }
}

private extension View {
    /// The activity's palette and a Dynamic Type limit for the island's fixed regions.
    func orbitIsland(_ look: OrbitActivityLook, maxTextSize: DynamicTypeSize = .xLarge) -> some View {
        environment(\.orbitPalette, look.palette)
            .dynamicTypeSize(...maxTextSize)
    }
}

private extension WidgetConfiguration {
    /// Apple Watch Smart Stack and CarPlay show the `.small` family (iOS 18+).
    func orbitSmartStackFamilies() -> some WidgetConfiguration {
        if #available(iOSApplicationExtension 18.0, *) {
            return supplementalActivityFamilies([.small, .medium])
        } else {
            return self
        }
    }
}

// MARK: - What the views show

/// Windows' countdown as the activity shows it.
struct OrbitActivityCountdown {
    var action: String
    var started: Date
    var ends: Date

    var range: ClosedRange<Date> { min(started, ends)...ends }
    /// "Shutting down in" / "Restarting in".
    var lead: String { action == "restart" ? String(localized: "Restarting in") : String(localized: "Shutting down in") }
    var shortTitle: String { action == "restart" ? String(localized: "Restarting") : String(localized: "Shutting down") }
}

/// Everything the Live Activity views derive from one ActivityKit snapshot.
struct OrbitActivityLook {
    static let dashboardURL = URL(string: "orbit://dashboard")!

    /// The three layouts of Settings › Live Activity. The stored names stay, so iCloud sync keeps working.
    enum Layout {
        /// "standard": three rings, the game and its FPS.
        case rings
        /// "minimal": one large number.
        case number
        /// "detailed": the rings plus bars for temperatures and power, and the power buttons.
        case ringsAndBars
    }

    let state: OrbitActivityAttributes.ContentState
    let pcName: String
    /// ActivityKit's stale flag: the app hasn't pushed a reading within three update intervals.
    let isStale: Bool

    init(_ context: ActivityViewContext<OrbitActivityAttributes>) {
        self.init(state: context.state, pcName: context.attributes.pcName, isStale: context.isStale)
    }

    init(state: OrbitActivityAttributes.ContentState, pcName: String, isStale: Bool = false) {
        self.state = state
        self.pcName = pcName
        self.isStale = isStale
    }
    /// The accent chosen in Settings › Live Activity, on the app's background. Always dark: the Dynamic Island is black.
    var palette: OrbitPalette { OrbitSharedAppearance.palette(theme: state.accent ?? "noir") }

    var layout: Layout {
        switch state.style {
        case "minimal": .number
        case "detailed": .ringsAndBars
        default: .rings
        }
    }

    /// The countdown while it runs (and for half a minute after, while Windows shuts down).
    var countdown: OrbitActivityCountdown? {
        guard let action = state.powerCountdownAction, let ends = state.powerCountdownEnds,
              ends.addingTimeInterval(30) > Date() else { return nil }
        let started = state.powerCountdownStarted ?? ends.addingTimeInterval(-30)
        return OrbitActivityCountdown(action: action, started: started, ends: ends)
    }

    enum Status { case live, stale, offline, waiting }

    /// The PC answered and its sensors report, even if the reading is a little old.
    var hasReadings: Bool { state.isConnected && state.telemetryAvailable != false }
    /// The app pushed this reading recently (within three update intervals).
    var isLive: Bool { hasReadings && state.isPaused != true && !isStale }

    var status: Status {
        if !state.isConnected { return .offline }
        if state.telemetryAvailable == false { return .waiting }
        return isLive ? .live : .stale
    }

    var statusColor: Color {
        switch status {
        case .live: palette.positive
        case .stale, .waiting: palette.warning
        case .offline: palette.text3
        }
    }

    /// What the dot means, in words: the reading's time (while live only with "Show the reading's time" on).
    var statusText: Text? {
        switch status {
        case .live: state.showTimestamp == false ? nil : Text(state.lastUpdated, style: .time)
        case .stale: Text(state.lastUpdated, style: .time)
        case .offline: Text("Offline")
        case .waiting: Text("Waiting for sensors")
        }
    }

    var game: String? {
        guard hasReadings, state.showGame != false, let game = state.gameName, !game.isEmpty else { return nil }
        return game
    }

    // MARK: Metrics

    /// The three rings.
    var metrics: [String] {
        switch state.focus {
        case "gaming": ["fps", "gpu", "vram"]
        case "power": ["cpuPower", "gpuPower", "gpu"]
        default: ["cpu", "gpu", "ram"]
        }
    }

    /// The compact island's ring: CPU load, or GPU load when the CPU isn't reported.
    var ringMetric: String { state.cpuUsage == nil && state.gpuUsage != nil ? "gpu" : "cpu" }

    /// The number of the compact island, the Number layout and the expanded island: the reading picked in
    /// Settings › Live Activity, otherwise the FPS while a game runs and the CPU temperature when none does.
    var primary: String {
        if let metric = state.primaryMetric, metric != "automatic" { return metric }
        if state.fps != nil { return "fps" }
        if state.focus == "power" { return "gpuPower" }
        return state.cpuTemp != nil ? "cpuTemp" : "cpu"
    }

    /// The big number next to the rings: FPS while a game runs, otherwise the CPU temperature.
    var hero: String {
        if state.fps != nil { return "fps" }
        if state.focus == "power", state.gpuPowerWatts != nil { return "gpuPower" }
        return state.cpuTemp != nil ? "cpuTemp" : primary
    }

    /// Extra readings of the Rings + bars layout: whatever the rings don't already show.
    var detailMetrics: [String] {
        ["cpuTemp", "gpuTemp", "cpuPower", "gpuPower", "vram"].filter { !metrics.contains($0) && reading($0).value != "—" }
    }

    func title(_ metric: String) -> String {
        switch metric {
        case "cpu", "cpuTemp", "cpuPower": "CPU"
        case "gpu", "gpuTemp", "gpuPower": "GPU"
        case "ram": "RAM"
        case "fps": "FPS"
        case "vram": "VRAM"
        default: "PC"
        }
    }

    /// What the hero number is, said under it.
    func caption(_ metric: String) -> String {
        switch metric {
        case "cpuTemp": String(localized: "CPU temperature")
        case "gpuTemp": String(localized: "GPU temperature")
        case "cpuPower": String(localized: "CPU power")
        case "gpuPower": String(localized: "GPU power")
        case "vram": String(localized: "Video memory")
        case "fps": String(localized: "Frames per second")
        default: String(localized: "\(title(metric)) load")
        }
    }

    func isLoad(_ metric: String) -> Bool { ["cpu", "gpu", "ram"].contains(metric) }

    /// The number and its unit, drawn in two sizes.
    func reading(_ metric: String) -> (value: String, unit: String) {
        guard hasReadings else { return ("—", "") }
        func whole(_ value: Double?, _ unit: String, max limit: Double = 1_000_000) -> (String, String) {
            guard let value, value.isFinite, value >= 0, value <= limit else { return ("—", "") }
            return ("\(Int(value.rounded()))", unit)
        }
        switch metric {
        case "cpu": return whole(state.cpuUsage, "%", max: 100)
        case "gpu": return whole(state.gpuUsage, "%", max: 100)
        case "ram": return whole(state.ramUsage, "%", max: 100)
        case "fps": return whole(state.fps, "fps")
        case "cpuPower": return whole(state.cpuPowerWatts, "W")
        case "gpuPower": return whole(state.gpuPowerWatts, "W")
        case "cpuTemp": return whole(state.cpuTemp, "°", max: 150)
        case "gpuTemp": return whole(state.gpuTemp, "°", max: 150)
        case "vram":
            guard let used = state.vramUsedGB, used.isFinite, used >= 0 else { return ("—", "") }
            return (String(format: used >= 10 ? "%.0f" : "%.1f", used), "GB")
        default: return ("—", "")
        }
    }

    func formatted(_ metric: String) -> String {
        let reading = reading(metric)
        guard !reading.unit.isEmpty else { return reading.value }
        return reading.unit == "%" || reading.unit == "°" ? reading.value + reading.unit : "\(reading.value) \(reading.unit)"
    }

    func progress(_ metric: String) -> Double? {
        guard hasReadings else { return nil }
        func ratio(_ value: Double?, _ full: Double, floor: Double = 0) -> Double? {
            guard let value, value.isFinite else { return nil }
            return min(max(value / full, floor), 1)
        }
        switch metric {
        case "cpu": return ratio(state.cpuUsage, 100)
        case "gpu": return ratio(state.gpuUsage, 100)
        case "ram": return ratio(state.ramUsage, 100)
        case "fps": return ratio(state.fps, 165, floor: 0.04)
        case "cpuPower": return ratio(state.cpuPowerWatts, 200, floor: 0.04)
        case "gpuPower": return ratio(state.gpuPowerWatts, 450, floor: 0.04)
        case "cpuTemp": return state.cpuTemp.map { min(max(($0 - 25) / 70, 0.04), 1) }
        case "gpuTemp": return state.gpuTemp.map { min(max(($0 - 25) / 65, 0.04), 1) }
        case "vram":
            guard let used = state.vramUsedGB, used.isFinite else { return nil }
            if let total = state.vramTotalGB, total > 0 { return min(max(used / total, 0.04), 1) }
            return min(max(used / 16, 0.04), 1)
        default: return nil
        }
    }

    /// The fill colour of a reading's ring or bar.
    func tint(_ metric: String) -> Color {
        isLoad(metric) ? palette.loadTint(progress(metric)) : palette.accent
    }
}

// MARK: - Lock Screen

private struct OrbitActivityLockScreen: View {
    let context: ActivityViewContext<OrbitActivityAttributes>

    var body: some View {
        if #available(iOSApplicationExtension 18.0, *) {
            OrbitActivityFamilySwitch(context: context)
        } else {
            OrbitActivityBanner(look: OrbitActivityLook(context))
        }
    }
}

@available(iOSApplicationExtension 18.0, *)
private struct OrbitActivityFamilySwitch: View {
    let context: ActivityViewContext<OrbitActivityAttributes>
    @Environment(\.activityFamily) private var family

    var body: some View {
        if family == .small {
            OrbitActivitySmartStack(look: OrbitActivityLook(context))
        } else {
            OrbitActivityBanner(look: OrbitActivityLook(context))
        }
    }
}

/// Header, then the countdown, the offline row, or the readings in the chosen layout.
struct OrbitActivityBanner: View {
    let look: OrbitActivityLook

    var body: some View {
        // Rings + bars has one more row: tighter spacing keeps it inside the Lock Screen's 160 pt.
        let detailed = look.layout == .ringsAndBars && look.countdown == nil && look.status != .offline
        VStack(alignment: .leading, spacing: detailed ? 10 : 12) {
            OrbitActivityHeader(look: look)
            if let countdown = look.countdown {
                OrbitActivityCountdownRow(look: look, countdown: countdown)
            } else if look.status == .offline {
                OrbitActivityOfflineRow(look: look)
            } else {
                switch look.layout {
                case .number:
                    OrbitActivityNumberRow(look: look)
                case .rings:
                    OrbitActivityRingsRow(look: look)
                case .ringsAndBars:
                    OrbitActivityRingsRow(look: look)
                    OrbitActivityDetailRow(look: look)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, detailed ? 12 : 14)
        // Rings + bars fills the Lock Screen's 160 pt at the default text size, so its text grows less.
        .dynamicTypeSize(...(detailed ? DynamicTypeSize.large : DynamicTypeSize.xLarge))
    }
}

/// "Gaming PC ● · 22:14 ……… Orbit".
private struct OrbitActivityHeader: View {
    let look: OrbitActivityLook
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            Text(look.pcName)
                .font(.headline)
                .foregroundStyle(palette.text1)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
            Circle()
                .fill(look.countdown != nil ? palette.warning : look.statusColor)
                .frame(width: 8, height: 8)
            if look.countdown == nil, let text = look.statusText {
                text
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(verbatim: "Orbit")
                .font(.caption2)
                .foregroundStyle(palette.text3)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Three 44 pt rings on the left; the game and its FPS (or the CPU temperature) on the right.
private struct OrbitActivityRingsRow: View {
    let look: OrbitActivityLook
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 10) {
                ForEach(look.metrics, id: \.self) { metric in
                    let reading = look.reading(metric)
                    VStack(spacing: 4) {
                        // The ring is too small for a unit: the label under it says what the number is.
                        OrbitWidgetRing(progress: look.progress(metric), value: reading.value, unit: "", tint: look.tint(metric))
                            .frame(width: 44, height: 44)
                        Text(look.title(metric))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.text2)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(look.title(metric)) \(look.formatted(metric))")
                }
            }
            .opacity(look.isLive ? 1 : 0.55)
            Spacer(minLength: 8)
            OrbitActivityHero(look: look, metric: look.hero, size: 32, subtitle: look.game ?? look.caption(look.hero))
        }
    }
}

/// A big number with its unit and one line above it (the game, or what the number is).
private struct OrbitActivityHero: View {
    let look: OrbitActivityLook
    let metric: String
    var size: CGFloat
    var subtitle: String
    var alignment: HorizontalAlignment = .trailing
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        let reading = look.reading(metric)
        VStack(alignment: alignment, spacing: 0) {
            Text(subtitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(look.game != nil && subtitle == look.game ? palette.text1 : palette.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            OrbitWidgetNumber(value: reading.value, unit: reading.unit, size: size,
                              color: look.isLoad(metric) ? palette.valueColor(look.progress(metric)) : palette.text1,
                              unitScale: 0.47)
                .opacity(look.isLive ? 1 : 0.55)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(subtitle), \(look.formatted(metric))")
    }
}

/// The Number layout: the chosen reading, large, and the game on the right.
private struct OrbitActivityNumberRow: View {
    let look: OrbitActivityLook
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 12) {
            OrbitActivityHero(look: look, metric: look.primary, size: 44, subtitle: look.caption(look.primary), alignment: .leading)
            Spacer(minLength: 8)
            if let game = look.game {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(game)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.text1)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                    if look.primary != "fps", look.state.fps != nil {
                        Text(verbatim: look.formatted("fps"))
                            .font(.system(.footnote, design: .rounded).weight(.semibold).monospacedDigit())
                            .foregroundStyle(palette.text2)
                    }
                }
            }
        }
    }
}

/// Rings + bars: thin bars for the temperatures and power, then Sleep, Shut down and End.
private struct OrbitActivityDetailRow: View {
    let look: OrbitActivityLook
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ForEach(Array(look.detailMetrics.prefix(2)), id: \.self) { metric in
                OrbitActivityBarStat(look: look, metric: metric)
                    .frame(maxWidth: .infinity)
            }
            HStack(spacing: 8) {
                OrbitPowerPill(action: .sleep, compact: true, pcID: look.state.pcID, showsTitle: false)
                OrbitPowerPill(action: .shutdown, compact: true, pcID: look.state.pcID, showsTitle: false)
                OrbitActivityEndButton(diameter: 32)
            }
        }
    }
}

/// "CPU 62°" over a 3 pt bar.
private struct OrbitActivityBarStat: View {
    let look: OrbitActivityLook
    let metric: String
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(look.title(metric))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.text2)
                Spacer(minLength: 2)
                Text(verbatim: look.formatted(metric))
                    .font(.system(.caption2, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.text1)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            OrbitActivityBar(progress: look.progress(metric), tint: look.tint(metric))
                .frame(height: 3)
        }
        .opacity(look.isLive ? 1 : 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(look.caption(metric)) \(look.formatted(metric))")
    }
}

private struct OrbitActivityBar: View {
    var progress: Double?
    var tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.18))
                if let progress {
                    Capsule()
                        .fill(tint)
                        .frame(width: max(proxy.size.height, proxy.size.width * progress))
                }
            }
        }
    }
}

/// The countdown in place of the readings: a ring emptying in `warning`, "Shutting down in 0:24", and Cancel.
private struct OrbitActivityCountdownRow: View {
    let look: OrbitActivityLook
    let countdown: OrbitActivityCountdown
    var compact = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            if !compact {
                OrbitCountdownRing(countdown: countdown)
                    .frame(width: 44, height: 44)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(countdown.lead)
                    .font(.footnote)
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
                Text(timerInterval: countdown.range, countsDown: true, showsHours: false)
                    .font(.system(size: compact ? 24 : 32, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.warning)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            OrbitActivityCancelButton(look: look, countdown: countdown)
        }
    }
}

/// A ring emptying over the countdown (system-animated, so it moves while the app sleeps).
private struct OrbitCountdownRing: View {
    let countdown: OrbitActivityCountdown
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        ProgressView(timerInterval: countdown.range, countsDown: true) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.circular)
        .tint(palette.warning)
        .accessibilityHidden(true)
    }
}

/// The white capsule (`primaryFill`) that stops the countdown on the PC.
private struct OrbitActivityCancelButton: View {
    let look: OrbitActivityLook
    let countdown: OrbitActivityCountdown
    @Environment(\.orbitPalette) private var palette

    var fullWidth = false

    var body: some View {
        Button(intent: OrbitCancelPowerCountdownIntent(pcID: look.state.pcID)) {
            Text(fullWidth ? (countdown.action == "restart" ? "Cancel restart" : "Cancel shutdown") : "Cancel")
                .font(.headline)
                .foregroundStyle(palette.onPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 20)
                .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 44)
                .background(palette.primaryFill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(countdown.action == "restart" ? "Cancel restart" : "Cancel shutdown")
    }
}

private struct OrbitActivityEndButton: View {
    var diameter: CGFloat = 36

    var body: some View {
        Button(intent: StopOrbitLiveActivityIntent()) {
            OrbitWidgetIconCircle(systemImage: "xmark", diameter: diameter)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("End Live Activity")
    }
}

/// The PC is off or unreachable: say so and offer Wake (Wake-on-LAN).
private struct OrbitActivityOfflineRow: View {
    let look: OrbitActivityLook
    var compact = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("PC is offline")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                Text("Last seen \(Text(look.state.lastUpdated, style: .time))")
                    .font(.footnote)
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: 6)
            OrbitPowerPill(action: .wake, compact: compact, pcID: look.state.pcID)
            OrbitActivityEndButton(diameter: compact ? 32 : 36)
        }
    }
}

// MARK: - Dynamic Island

/// Compact leading and minimal: a ring for the CPU load, or the countdown ring.
private struct OrbitIslandRing: View {
    let look: OrbitActivityLook
    var diameter: CGFloat
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Group {
            if let countdown = look.countdown {
                OrbitCountdownRing(countdown: countdown)
            } else if look.status == .offline {
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: diameter * 0.7, weight: .semibold))
                    .foregroundStyle(palette.text3)
            } else {
                OrbitWidgetRingTrack(progress: look.progress(look.ringMetric), tint: look.tint(look.ringMetric), lineWidth: 3)
                    .opacity(look.isLive ? 1 : 0.55)
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityLabel(look.countdown.map { $0.shortTitle } ?? "\(look.title(look.ringMetric)) \(look.formatted(look.ringMetric))")
    }
}

/// Compact trailing: "115" fps while a game runs, otherwise "47°" (or the reading picked in Settings); the
/// countdown while Windows counts down.
private struct OrbitIslandCompactValue: View {
    let look: OrbitActivityLook
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Group {
            if let countdown = look.countdown {
                Text(timerInterval: countdown.range, countsDown: true, showsHours: false)
                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.warning)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 40)
            } else if look.status == .offline {
                Text("Off")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.text3)
            } else {
                let reading = look.reading(look.primary)
                let inline = reading.unit == "°" || reading.unit == "%"
                let number = Text(verbatim: inline ? reading.value + reading.unit : reading.value)
                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.text1)
                ViewThatFits(in: .horizontal) {
                    if inline || reading.unit.isEmpty {
                        number
                    } else {
                        Text("\(number)\(Text(verbatim: " " + reading.unit).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(palette.text2))")
                    }
                    number
                }
                .contentTransition(.numericText())
                .opacity(look.isLive ? 1 : 0.55)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(look.formatted(look.primary))
            }
        }
        .lineLimit(1)
        .padding(.trailing, 2)
    }
}

/// Expanded leading: the PC name and its status.
private struct OrbitIslandLeading: View {
    let look: OrbitActivityLook
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(look.pcName)
                .font(.headline)
                .foregroundStyle(palette.text1)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            HStack(spacing: 5) {
                Circle()
                    .fill(look.countdown != nil ? palette.warning : look.statusColor)
                    .frame(width: 7, height: 7)
                Group {
                    if let countdown = look.countdown {
                        Text(countdown.shortTitle).foregroundStyle(palette.warning)
                    } else if let text = look.statusText {
                        text
                    } else {
                        Text(look.game ?? String(localized: "Online"))
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(palette.text2)
                .lineLimit(1)
            }
        }
        .padding(.leading, 6)
        .padding(.top, 2)
    }
}

/// Expanded trailing: FPS (or the picked reading) in rounded 28, or the countdown.
private struct OrbitIslandTrailing: View {
    let look: OrbitActivityLook
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Group {
            if let countdown = look.countdown {
                Text(timerInterval: countdown.range, countsDown: true, showsHours: false)
                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.warning)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 80, alignment: .trailing)
            } else if look.status != .offline {
                let metric = look.primary
                let reading = look.reading(metric)
                OrbitWidgetNumber(value: reading.value, unit: reading.unit, size: 28, unitScale: 0.43)
                    .opacity(look.isLive ? 1 : 0.55)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(look.caption(metric)) \(look.formatted(metric))")
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.trailing, 6)
        .padding(.top, 2)
    }
}

/// Expanded bottom: three thin bars and the actions, the offline row, or the countdown with Cancel.
private struct OrbitIslandBottom: View {
    let look: OrbitActivityLook
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(spacing: 10) {
            if let countdown = look.countdown {
                ProgressView(timerInterval: countdown.range, countsDown: true) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.linear)
                .tint(palette.warning)
                .accessibilityHidden(true)
                OrbitActivityCancelButton(look: look, countdown: countdown, fullWidth: true)
            } else if look.status == .offline {
                OrbitActivityOfflineRow(look: look, compact: true)
            } else {
                HStack(spacing: 12) {
                    ForEach(look.metrics, id: \.self) { metric in
                        OrbitActivityBarStat(look: look, metric: metric)
                    }
                }
                HStack(spacing: 8) {
                    OrbitPowerPill(action: .sleep, compact: true, pcID: look.state.pcID, fullWidth: true)
                    OrbitPowerPill(action: .shutdown, compact: true, pcID: look.state.pcID, fullWidth: true)
                    OrbitActivityEndButton(diameter: 32)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
    }
}

// MARK: - Apple Watch Smart Stack and CarPlay

private struct OrbitActivitySmartStack: View {
    let look: OrbitActivityLook
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(look.pcName)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                Circle()
                    .fill(look.countdown != nil ? palette.warning : look.statusColor)
                    .frame(width: 6, height: 6)
                Spacer(minLength: 2)
            }
            if let countdown = look.countdown {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(countdown.shortTitle)
                        .font(.caption)
                        .foregroundStyle(palette.text2)
                    Text(timerInterval: countdown.range, countsDown: true, showsHours: false)
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.warning)
                }
                .lineLimit(1)
            } else if look.status == .offline {
                Text("PC is offline")
                    .font(.caption)
                    .foregroundStyle(palette.text2)
            } else {
                HStack(spacing: 8) {
                    ForEach(look.metrics, id: \.self) { metric in
                        let reading = look.reading(metric)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(look.title(metric))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.text2)
                            HStack(alignment: .firstTextBaseline, spacing: 1) {
                                Text(verbatim: reading.value)
                                    .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(palette.text1)
                                Text(verbatim: reading.unit)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.text2)
                            }
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        }
                        .opacity(look.isLive ? 1 : 0.55)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

// MARK: - Previews

#if DEBUG
extension OrbitActivityAttributes.ContentState {
    /// Sample content for the previews (and the harness renders): a game running, Windows counting down, the PC
    /// away, a paused (old) reading, sensors not reporting yet, or the Gaming / Power ring sets.
    static func preview(style: String = "standard", countdown: Bool = false, restart: Bool = false, offline: Bool = false,
                        paused: Bool = false, waiting: Bool = false, focus: String = "overview", game: Bool = true) -> Self {
        var state = Self(cpuUsage: 26, gpuUsage: 88, ramUsage: 58, fps: game ? 115 : nil, gameName: game ? "Cyberpunk 2077" : nil,
                         isConnected: !offline, lastUpdated: Date(), vramUsedGB: 9.4, vramTotalGB: 16,
                         cpuPowerWatts: 78, gpuPowerWatts: 286, focus: focus, telemetryAvailable: !waiting,
                         style: style, primaryMetric: "automatic", accent: "noir", showGame: true, showTimestamp: true,
                         updateInterval: 5, isPaused: paused, cpuTemp: 47, gpuTemp: 68)
        if countdown || restart {
            state.powerCountdownAction = restart ? "restart" : "shutdown"
            state.powerCountdownStarted = Date().addingTimeInterval(-6)
            state.powerCountdownEnds = Date().addingTimeInterval(24)
        }
        return state
    }
}

#Preview("Lock Screen", as: .content, using: OrbitActivityAttributes(pcName: "Gaming PC")) {
    OrbitMonitorActivity()
} contentStates: {
    OrbitActivityAttributes.ContentState.preview(style: "standard")
    OrbitActivityAttributes.ContentState.preview(style: "standard", game: false)
    OrbitActivityAttributes.ContentState.preview(style: "standard", focus: "gaming")
    OrbitActivityAttributes.ContentState.preview(style: "standard", focus: "power")
    OrbitActivityAttributes.ContentState.preview(style: "minimal")
    OrbitActivityAttributes.ContentState.preview(style: "detailed")
    OrbitActivityAttributes.ContentState.preview(paused: true)
    OrbitActivityAttributes.ContentState.preview(waiting: true)
    OrbitActivityAttributes.ContentState.preview(countdown: true)
    OrbitActivityAttributes.ContentState.preview(restart: true)
    OrbitActivityAttributes.ContentState.preview(offline: true)
}

#Preview("Island · compact", as: .dynamicIsland(.compact), using: OrbitActivityAttributes(pcName: "Gaming PC")) {
    OrbitMonitorActivity()
} contentStates: {
    OrbitActivityAttributes.ContentState.preview()
    OrbitActivityAttributes.ContentState.preview(game: false)
    OrbitActivityAttributes.ContentState.preview(paused: true)
    OrbitActivityAttributes.ContentState.preview(countdown: true)
    OrbitActivityAttributes.ContentState.preview(offline: true)
}

#Preview("Island · minimal", as: .dynamicIsland(.minimal), using: OrbitActivityAttributes(pcName: "Gaming PC")) {
    OrbitMonitorActivity()
} contentStates: {
    OrbitActivityAttributes.ContentState.preview()
    OrbitActivityAttributes.ContentState.preview(countdown: true)
    OrbitActivityAttributes.ContentState.preview(offline: true)
}

#Preview("Island · expanded", as: .dynamicIsland(.expanded), using: OrbitActivityAttributes(pcName: "Gaming PC")) {
    OrbitMonitorActivity()
} contentStates: {
    OrbitActivityAttributes.ContentState.preview()
    OrbitActivityAttributes.ContentState.preview(game: false)
    OrbitActivityAttributes.ContentState.preview(paused: true)
    OrbitActivityAttributes.ContentState.preview(countdown: true)
    OrbitActivityAttributes.ContentState.preview(restart: true)
    OrbitActivityAttributes.ContentState.preview(offline: true)
}
#endif
