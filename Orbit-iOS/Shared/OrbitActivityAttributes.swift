import ActivityKit
import AppIntents
import Foundation

/// Shared by the app and its WidgetKit extension. No shared container is needed:
/// ActivityKit delivers this small snapshot to the system-owned presentation.
struct OrbitActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var cpuUsage: Double?
        var gpuUsage: Double?
        var ramUsage: Double?
        var fps: Double?
        var gameName: String?
        var isConnected: Bool
        var lastUpdated: Date
        var vramUsedGB: Double? = nil
        var vramTotalGB: Double? = nil
        var cpuPowerWatts: Double? = nil
        var gpuPowerWatts: Double? = nil
        var focus: String? = nil
        var telemetryAvailable: Bool? = nil
        var style: String? = nil
        var primaryMetric: String? = nil
        var accent: String? = nil
        var showGame: Bool? = nil
        var showTimestamp: Bool? = nil
        var updateInterval: Int? = nil
        var isPaused: Bool? = nil
        var cpuTemp: Double? = nil
        var gpuTemp: Double? = nil
        /// The PC this activity follows (its profile id), so Cancel reaches the right PC.
        var pcID: String? = nil
        /// Windows' countdown after Shut Down or Restart from Orbit (`shutdown` or `restart`), while it runs.
        var powerCountdownAction: String? = nil
        /// When the countdown started and when Windows goes ahead. Both are set together with the action.
        var powerCountdownStarted: Date? = nil
        var powerCountdownEnds: Date? = nil
    }

    var pcName: String
}

/// App-local preferences are copied into ActivityKit content. The extension does
/// not need to read the app's defaults to render the selected appearance.
struct OrbitActivityPreferences: Equatable {
    var style: String
    var primaryMetric: String
    var accent: String
    var showGame: Bool
    var showTimestamp: Bool
    var interval: Int
    init(defaults: UserDefaults = .standard) {
        let style = defaults.string(forKey: "orbit.activity.style") ?? "standard"
        self.style = ["standard", "minimal", "detailed"].contains(style) ? style : "standard"
        let metric = defaults.string(forKey: "orbit.activity.primaryMetric") ?? "automatic"
        primaryMetric = ["automatic", "cpu", "gpu", "ram", "fps", "cpuPower", "gpuPower", "vram"].contains(metric) ? metric : "automatic"
        let accent = defaults.string(forKey: "orbit.activity.accent") ?? "noir"
        let knownAccents = ["noir", "ocean", "aurora", "violet", "ember", "graphite", "signal", "cyberpunk", "solarGold", "crimson", "matrix", "arctic", "sakura", "titanium", "deepField"]
        self.accent = knownAccents.contains(accent) ? accent : "noir"
        showGame = defaults.object(forKey: "orbit.activity.showGame") as? Bool ?? true
        showTimestamp = defaults.object(forKey: "orbit.activity.showTimestamp") as? Bool ?? true
        let interval = defaults.integer(forKey: "orbit.activity.interval")
        self.interval = [5, 10, 15].contains(interval) ? interval : 5
    }
    var staleInterval: TimeInterval { TimeInterval(max(15, interval * 3)) }
}

struct StopOrbitLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop Orbit Live Activity"
    static var description = IntentDescription("Remove the current Orbit monitoring activity from the Lock Screen and Dynamic Island.")
    static var openAppWhenRun = false
    func perform() async throws -> some IntentResult {
        for activity in Activity<OrbitActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}

/// "Cancel" on the Live Activity while Windows counts down to Shut Down or Restart. A Live Activity intent, so
/// iOS runs it in Orbit's process (in the background): it stops the countdown on the PC (`POST /api/power/cancel`)
/// and takes the countdown off the Lock Screen and the Dynamic Island right away. Cancelling needs no Orbit Pro.
struct OrbitCancelPowerCountdownIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Cancel PC Shutdown"
    static var description = IntentDescription("Stops the countdown Windows shows before it shuts down or restarts.")
    static var openAppWhenRun = false
    static var isDiscoverable = false

    @Parameter(title: "PC ID")
    var pcID: String?

    init() {}
    init(pcID: String?) { self.pcID = pcID }

    func perform() async throws -> some IntentResult {
        guard await OrbitWidgetPowerService.cancelPowerCountdown(id: pcID) else {
            OrbitWidgetConnectionStore.recordPowerFeedback("Couldn't cancel. Open Orbit to try again.")
            return .result()
        }
        OrbitWidgetConnectionStore.recordPowerFeedback("Cancelled")
        for activity in Activity<OrbitActivityAttributes>.activities {
            var state = activity.content.state
            guard let ends = state.powerCountdownEnds else { continue }
            OrbitActivityCountdownGate.noteCancelled(endingAt: ends)
            state.powerCountdownAction = nil
            state.powerCountdownStarted = nil
            state.powerCountdownEnds = nil
            await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        }
        return .result()
    }
}

/// A countdown cancelled from the Live Activity, so the app doesn't put it back before its next reading from the
/// PC (which no longer lists it) arrives.
enum OrbitActivityCountdownGate {
    private static let key = "orbit.activity.cancelledCountdownEnds"

    static func noteCancelled(endingAt ends: Date) {
        UserDefaults.standard.set(ends.timeIntervalSince1970, forKey: key)
    }

    /// True for a countdown the Live Activity's Cancel already stopped.
    static func wasCancelled(endingAt ends: Date) -> Bool {
        let cancelled = UserDefaults.standard.double(forKey: key)
        return cancelled > 0 && abs(cancelled - ends.timeIntervalSince1970) < 2
    }
}
