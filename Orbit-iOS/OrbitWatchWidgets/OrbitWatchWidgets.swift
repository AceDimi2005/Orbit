import AppIntents
import SwiftUI
import WidgetKit

@main
struct OrbitWatchWidgets: WidgetBundle {
    var body: some Widget {
        OrbitWatchTelemetryWidget()
        OrbitWatchPowerWidget()
        OrbitWatchAirMouseWidget()
    }
}

/// The shared design tokens, with the iPhone's theme accent (the Watch app saves it in the snapshot).
private enum WatchWidgetPalette {
    static func palette(_ theme: String) -> OrbitPalette {
        OrbitPalette(accent: .forTheme(theme), background: .black, isDark: true)
    }
    static let background = Color.black
}

struct WatchTelemetryEntry: TimelineEntry {
    var date: Date
    var pcName: String
    var isOnline: Bool
    var cpuUsage: Double
    var cpuTemp: Double?
    var gpuUsage: Double?
    var gpuTemp: Double?
    var ramUsage: Double
    var fps: Double?
    var activeGame: String?
    var powerFeedback: String?
    /// Windows' countdown after Shut down or Restart from Orbit, while it runs.
    var countdownAction: String? = nil
    var countdownUntil: Date? = nil
    var theme: String = "noir"

    var palette: OrbitPalette { WatchWidgetPalette.palette(theme) }

    /// The countdown at this entry's moment.
    var runningCountdown: (isRestart: Bool, until: Date)? {
        guard let until = countdownUntil, let action = countdownAction, until > date else { return nil }
        return (action == "restart", until)
    }

    static var placeholder: WatchTelemetryEntry {
        WatchTelemetryEntry(
            date: Date(),
            pcName: "Gaming PC",
            isOnline: true,
            cpuUsage: 28,
            cpuTemp: 52,
            gpuUsage: 46,
            gpuTemp: 59,
            ramUsage: 42,
            fps: 120,
            activeGame: nil,
            powerFeedback: nil
        )
    }
}

struct WatchTelemetryProvider: TimelineProvider {
    private static let appGroupID = "group.com.dimitrie.orbit"
    private static let snapshotKey = "Orbit.WatchSnapshot.v1"

    func placeholder(in context: Context) -> WatchTelemetryEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (WatchTelemetryEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchTelemetryEntry>) -> Void) {
        let entry = loadEntry()
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 5, to: Date()) ?? Date().addingTimeInterval(300)
        var entries = [entry]
        if let until = entry.runningCountdown?.until {
            // The countdown counts itself down (`Text(timerInterval:)`); the card goes back to the readings at its end.
            var after = entry
            after.date = until
            after.countdownAction = nil
            after.countdownUntil = nil
            entries.append(after)
        }
        completion(Timeline(entries: entries, policy: .after(max(nextUpdate, entries.last?.date ?? nextUpdate))))
    }

    private func loadEntry() -> WatchTelemetryEntry {
        let store = UserDefaults(suiteName: Self.appGroupID) ?? .standard
        let defaultName = OrbitWidgetConnectionStore.defaultConnection()?.name ?? "Your PC"
        let feedback = OrbitWidgetConnectionStore.recentPowerFeedback()

        guard let snap = store.dictionary(forKey: Self.snapshotKey) ?? UserDefaults.standard.dictionary(forKey: Self.snapshotKey) else {
            return WatchTelemetryEntry(
                date: Date(),
                pcName: defaultName,
                isOnline: false,
                cpuUsage: 0,
                cpuTemp: nil,
                gpuUsage: nil,
                gpuTemp: nil,
                ramUsage: 0,
                fps: nil,
                activeGame: nil,
                powerFeedback: feedback
            )
        }

        let ct = snap["cpuTemp"] as? Double ?? -1
        let gu = snap["gpuUsage"] as? Double ?? -1
        let gt = snap["gpuTemp"] as? Double ?? -1
        let f = snap["fps"] as? Double ?? -1
        let game = snap["activeGame"] as? String ?? ""
        let countdownAction = snap["powerCountdownAction"] as? String ?? ""
        let countdownUntil = snap["powerCountdownUntil"] as? Double ?? 0
        let theme = snap["theme"] as? String ?? "noir"

        return WatchTelemetryEntry(
            date: Date(),
            pcName: snap["pcName"] as? String ?? defaultName,
            isOnline: snap["isOnline"] as? Bool ?? false,
            cpuUsage: snap["cpuUsage"] as? Double ?? 0,
            cpuTemp: ct >= 0 ? ct : nil,
            gpuUsage: gu >= 0 ? gu : nil,
            gpuTemp: gt >= 0 ? gt : nil,
            ramUsage: snap["ramUsagePercent"] as? Double ?? 0,
            fps: f > 0 ? f : nil,
            activeGame: game.isEmpty ? nil : game,
            powerFeedback: feedback,
            countdownAction: countdownAction.isEmpty ? nil : countdownAction,
            countdownUntil: countdownUntil > 0 ? Date(timeIntervalSince1970: countdownUntil) : nil,
            theme: theme
        )
    }
}

// MARK: - 1. Watch Telemetry Complication & Smart Stack Card

struct OrbitWatchTelemetryWidget: Widget {
    let kind: String = "OrbitWatchTelemetry"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchTelemetryProvider()) { entry in
            OrbitWatchTelemetryComplicationView(entry: entry)
                .containerBackground(WatchWidgetPalette.background.gradient, for: .widget)
        }
        .configurationDisplayName("Orbit PC")
        .description("CPU, GPU and memory of your PC, and Windows' countdown after Shut down or Restart.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline, .accessoryRectangular])
    }
}

private struct OrbitWatchTelemetryComplicationView: View {
    var entry: WatchTelemetryEntry
    @Environment(\.widgetFamily) private var family

    private var palette: OrbitPalette { entry.palette }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: entry.isOnline ? min(100, max(0, entry.cpuUsage)) : 0, in: 0...100) {
                Text("CPU")
            } currentValueLabel: {
                Text(verbatim: entry.isOnline ? "\(Int(entry.cpuUsage.rounded()))" : "—")
                    .font(.system(.body, design: .rounded).weight(.bold))
                    .monospacedDigit()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(palette.accent)
            .widgetAccentable()
            .widgetURL(URL(string: "orbitwatch://cockpit"))

        case .accessoryCorner:
            Text(verbatim: entry.isOnline ? "\(Int(entry.cpuUsage.rounded()))%" : "—")
                .font(.system(.body, design: .rounded).weight(.bold))
                .monospacedDigit()
                .widgetCurvesContent()
                .widgetLabel {
                    Gauge(value: entry.isOnline ? min(100, max(0, entry.gpuUsage ?? entry.cpuUsage)) : 0, in: 0...100) {
                        Text("GPU")
                    } currentValueLabel: {
                        Text(entry.gpuTemp.map { "\(Int($0.rounded()))°" } ?? "PC")
                    }
                    .gaugeStyle(.accessoryLinear)
                    .tint(palette.accent)
                }
                .widgetURL(URL(string: "orbitwatch://cockpit"))

        case .accessoryInline:
            if let countdown = entry.runningCountdown {
                Text("\(countdown.isRestart ? "Restarting" : "Shutting down") \(Text(timerInterval: entry.date...countdown.until, countsDown: true))")
            } else if entry.isOnline {
                if let fps = entry.fps {
                    Text("\(entry.pcName) · \(Int(fps.rounded())) fps")
                } else {
                    Text("\(entry.pcName) · CPU \(Int(entry.cpuUsage.rounded()))%")
                }
            } else {
                Text("\(entry.pcName) · Offline")
            }

        default:
            WatchSmartStackCard(entry: entry)
                .widgetURL(URL(string: entry.runningCountdown == nil ? "orbitwatch://cockpit" : "orbitwatch://power"))
        }
    }
}

/// The Smart Stack card: the PC name with its status dot and three mini gauges (CPU · GPU · Memory); during Windows'
/// countdown, "Shutting down 0:24" instead of the gauges.
private struct WatchSmartStackCard: View {
    var entry: WatchTelemetryEntry

    private var palette: OrbitPalette { entry.palette }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle()
                    .fill(entry.isOnline ? palette.positive : palette.text3)
                    .frame(width: 6, height: 6)
                Text(entry.pcName)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 2)
                if entry.runningCountdown == nil, entry.isOnline, let fps = entry.fps {
                    Text(verbatim: "\(Int(fps.rounded())) fps")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                }
            }
            if let countdown = entry.runningCountdown {
                VStack(alignment: .leading, spacing: 0) {
                    Text(countdown.isRestart ? "Restarting" : "Shutting down")
                        .font(.caption2)
                        .foregroundStyle(palette.text2)
                    Text(timerInterval: entry.date...countdown.until, countsDown: true)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(palette.warning)
                        .lineLimit(1)
                        .widgetAccentable()
                }
            } else {
                HStack(spacing: 0) {
                    gauge("CPU", entry.isOnline ? entry.cpuUsage : nil)
                    gauge("GPU", entry.isOnline ? entry.gpuUsage : nil)
                    gauge("Memory", entry.isOnline ? entry.ramUsage : nil)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func gauge(_ label: String, _ percent: Double?) -> some View {
        let fraction = percent.map { min(1, max(0, $0 / 100)) }
        return VStack(spacing: 1) {
            OrbitRing(progress: fraction, tint: palette.loadTint(fraction), lineWidth: 3.5)
                .frame(width: 30, height: 30)
                .overlay {
                    Text(verbatim: percent.map { "\(Int($0.rounded()))" } ?? "—")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(4)
                }
                .widgetAccentable()
            Text(label)
                .font(.caption2)
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(percent.map { "\(Int($0.rounded())) percent" } ?? "No reading")
    }
}

// MARK: - 2. Watch Power & Shut Down Complication

struct OrbitWatchPowerWidget: Widget {
    let kind: String = "OrbitWatchPower"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchTelemetryProvider()) { entry in
            OrbitWatchPowerComplicationView(entry: entry)
                .containerBackground(WatchWidgetPalette.background.gradient, for: .widget)
        }
        .configurationDisplayName("Orbit Power")
        .description("Wake, sleep or shut down your PC from the watch face and Smart Stack.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular])
    }
}

private struct OrbitWatchPowerComplicationView: View {
    var entry: WatchTelemetryEntry
    @Environment(\.widgetFamily) private var family

    private var palette: OrbitPalette { entry.palette }

    var body: some View {
        if OrbitProEntitlement.cachedIsUnlocked {
            controls
        } else {
            locked
        }
    }

    /// Without Orbit Pro (as the iPhone last reported it) the complication only opens the Watch app's power page.
    @ViewBuilder
    private var locked: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "lock.fill")
                    .font(.title3.weight(.semibold))
                    .widgetAccentable()
            }
            .accessibilityLabel("Orbit Power needs Orbit Pro")
            .widgetURL(URL(string: "orbitwatch://power"))
        case .accessoryCorner:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "lock.fill")
                    .font(.body.weight(.semibold))
                    .widgetAccentable()
            }
            .widgetLabel { Text("Orbit Pro") }
            .widgetURL(URL(string: "orbitwatch://power"))
        default:
            VStack(alignment: .leading, spacing: 2) {
                Label("Orbit Power", systemImage: "lock.fill")
                    .font(.caption2.weight(.semibold))
                Text("Unlock Orbit Pro in Orbit on iPhone to wake, sleep or shut down from the watch face.")
                    .font(.caption2)
                    .foregroundStyle(palette.text2)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(URL(string: "orbitwatch://power"))
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch family {
        case .accessoryCircular:
            Button(intent: OrbitWakePCIntent()) {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "power")
                        .font(.title3.weight(.semibold))
                        .widgetAccentable()
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Wake \(entry.pcName)")

        case .accessoryCorner:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "power")
                    .font(.body.weight(.semibold))
                    .widgetAccentable()
            }
            .widgetLabel {
                Text(entry.pcName)
            }
            .widgetURL(URL(string: "orbitwatch://power"))

        default:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(entry.isOnline ? palette.positive : palette.text3)
                        .frame(width: 6, height: 6)
                    Text(entry.pcName)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if let feedback = entry.powerFeedback {
                        Text(feedback)
                            .font(.caption2)
                            .foregroundStyle(palette.text2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }

                HStack(spacing: 4) {
                    Button(intent: OrbitWakePCIntent()) {
                        Label("Wake", systemImage: "power")
                            .labelStyle(.iconOnly)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(palette.surface2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Wake")

                    Button(intent: OrbitSleepPCIntent()) {
                        Label("Sleep", systemImage: "moon")
                            .labelStyle(.iconOnly)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(palette.surface2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Sleep")

                    Button(intent: OrbitShutdownPCIntent()) {
                        Label("Shut down", systemImage: "power.circle")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(palette.danger)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(palette.surface2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Shut down")
                }
                .font(.footnote.weight(.semibold))
            }
        }
    }
}

// MARK: - 3. Watch Wrist Air Mouse Quick Launch Complication

struct OrbitWatchAirMouseWidget: Widget {
    let kind: String = "OrbitWatchAirMouse"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchTelemetryProvider()) { entry in
            OrbitWatchAirMouseComplicationView(entry: entry)
                .containerBackground(WatchWidgetPalette.background.gradient, for: .widget)
        }
        .configurationDisplayName("Orbit Mouse")
        .description("Opens the wrist mouse and touchpad that control your PC's pointer.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner])
    }
}

private struct OrbitWatchAirMouseComplicationView: View {
    var entry: WatchTelemetryEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: "gyroscope")
                .font(.title3.weight(.semibold))
                .widgetAccentable()
        }
        .widgetLabel {
            Text("Mouse")
        }
        .widgetURL(URL(string: "orbitwatch://cursor"))
    }
}
