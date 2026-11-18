import ActivityKit
import Combine
import Foundation

@MainActor
final class OrbitLiveActivityCoordinator: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var lastError: String?

    private var activity: Activity<OrbitActivityAttributes>?
    private var stateTask: Task<Void, Never>?
    private var lastPublishedAt = Date.distantPast
    private var lastPreferences = OrbitActivityPreferences()

    init() {
        if let existing = Activity<OrbitActivityAttributes>.activities.first(where: {
            $0.activityState == .active || $0.activityState == .stale
        }) {
            observe(existing)
        }
    }

    deinit { stateTask?.cancel() }

    func start(pcName: String, cpuUsage: Double?, gpuUsage: Double?, ramUsage: Double?, fps: Double?, gameName: String?, vramUsedGB: Double? = nil, vramTotalGB: Double? = nil, cpuPowerWatts: Double? = nil, gpuPowerWatts: Double? = nil, focus: String = "overview", telemetryAvailable: Bool = true, cpuTemp: Double? = nil, gpuTemp: Double? = nil, pcID: String? = nil, powerCountdown: OrbitPowerCountdown? = nil) async {
        lastError = nil
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastError = "Live Activities are unavailable or disabled. Enable them for Orbit in iPhone Settings."
            return
        }
        if isActive {
            await update(cpuUsage: cpuUsage, gpuUsage: gpuUsage, ramUsage: ramUsage, fps: fps, gameName: gameName, isConnected: true, vramUsedGB: vramUsedGB, vramTotalGB: vramTotalGB, cpuPowerWatts: cpuPowerWatts, gpuPowerWatts: gpuPowerWatts, focus: focus, telemetryAvailable: telemetryAvailable, cpuTemp: cpuTemp, gpuTemp: gpuTemp, pcID: pcID, powerCountdown: powerCountdown)
            return
        }
        let state = snapshot(cpuUsage: cpuUsage, gpuUsage: gpuUsage, ramUsage: ramUsage, fps: fps, gameName: gameName, isConnected: true, vramUsedGB: vramUsedGB, vramTotalGB: vramTotalGB, cpuPowerWatts: cpuPowerWatts, gpuPowerWatts: gpuPowerWatts, focus: focus, telemetryAvailable: telemetryAvailable, cpuTemp: cpuTemp, gpuTemp: gpuTemp, pcID: pcID, powerCountdown: powerCountdown, previous: nil)
        do {
            let created = try Activity.request(
                attributes: OrbitActivityAttributes(pcName: String(pcName.prefix(80))),
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(OrbitActivityPreferences().staleInterval), relevanceScore: 100),
                pushType: nil
            )
            lastPublishedAt = Date()
            observe(created)
        } catch {
            lastError = "Could not start Live Activity: \(error.localizedDescription)"
        }
    }

    /// Called after successful polling, or once with isConnected=false on failure.
    /// iOS may suspend polling when Orbit is in the background. The stale date
    /// makes that limitation visible instead of presenting old numbers as live.
    func update(cpuUsage: Double?, gpuUsage: Double?, ramUsage: Double?, fps: Double?, gameName: String?, isConnected: Bool, vramUsedGB: Double? = nil, vramTotalGB: Double? = nil, cpuPowerWatts: Double? = nil, gpuPowerWatts: Double? = nil, focus: String = "overview", telemetryAvailable: Bool = true, cpuTemp: Double? = nil, gpuTemp: Double? = nil, pcID: String? = nil, powerCountdown: OrbitPowerCountdown? = nil, force: Bool = false) async {
        guard let activity, isActive else { return }
        let connectionChanged = activity.content.state.isConnected != isConnected
        let availabilityChanged = activity.content.state.telemetryAvailable != telemetryAvailable
        let preferences = OrbitActivityPreferences()
        let preferenceChanged = lastPreferences != preferences
        let wasPaused = activity.content.state.isPaused == true
        let wentStale = (activity.content.staleDate ?? .distantFuture) <= Date()
        // A countdown that starts, ends or is cancelled shows at once, whatever the refresh interval.
        let countdownChanged = activity.content.state.powerCountdownEnds != Self.visibleEnds(powerCountdown)
        guard force || countdownChanged || connectionChanged || availabilityChanged || preferenceChanged || wasPaused || wentStale || Date().timeIntervalSince(lastPublishedAt) >= Double(preferences.interval) else { return }
        lastPreferences = preferences
        lastPublishedAt = Date()
        let state = snapshot(cpuUsage: cpuUsage, gpuUsage: gpuUsage, ramUsage: ramUsage, fps: fps, gameName: gameName, isConnected: isConnected, vramUsedGB: vramUsedGB, vramTotalGB: vramTotalGB, cpuPowerWatts: cpuPowerWatts, gpuPowerWatts: gpuPowerWatts, focus: focus, telemetryAvailable: telemetryAvailable, cpuTemp: cpuTemp, gpuTemp: gpuTemp, pcID: pcID, powerCountdown: powerCountdown, previous: activity.content.state)
        await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(OrbitActivityPreferences().staleInterval), relevanceScore: isConnected ? 100 : 50))
    }

    /// The app is leaving the foreground. The last reading keeps its stale date (three
    /// update intervals), after which iOS marks the activity stale and the Lock Screen
    /// says so; a background refresh, when iOS grants one, pushes a fresh reading first.
    /// Nothing is marked "paused" up front, so a short trip to another app shows real values.
    func enterBackground() {
        lastPublishedAt = .distantPast
    }

    /// Explicit pause: hides the numbers immediately (used when the PC disconnects while backgrounded).
    func pauseUpdates() async {
        guard let activity, isActive else { return }
        var state = activity.content.state
        state.isPaused = true
        lastPublishedAt = .distantPast
        await activity.update(ActivityContent(state: state, staleDate: Date()))
    }

    func stop() async {
        stateTask?.cancel()
        stateTask = nil
        activity = nil
        isActive = false
        lastError = nil
        // End any restored session too, so a relaunch cannot leave a duplicate.
        for existing in Activity<OrbitActivityAttributes>.activities {
            await existing.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func observe(_ activity: Activity<OrbitActivityAttributes>) {
        self.activity = activity
        isActive = true
        stateTask?.cancel()
        stateTask = Task { [weak self] in
            for await state in activity.activityStateUpdates {
                guard !Task.isCancelled else { return }
                guard let self else { return }
                if state == .ended || state == .dismissed {
                    self.isActive = false
                    self.activity = nil
                    return
                }
            }
        }
    }

    private func snapshot(cpuUsage: Double?, gpuUsage: Double?, ramUsage: Double?, fps: Double?, gameName: String?, isConnected: Bool, vramUsedGB: Double?, vramTotalGB: Double?, cpuPowerWatts: Double?, gpuPowerWatts: Double?, focus: String, telemetryAvailable: Bool, cpuTemp: Double?, gpuTemp: Double?, pcID: String?, powerCountdown: OrbitPowerCountdown?, previous: OrbitActivityAttributes.ContentState?) -> OrbitActivityAttributes.ContentState {
        func percentage(_ value: Double?) -> Double? {
            guard telemetryAvailable, let value, value.isFinite else { return nil }
            return min(100, max(0, value))
        }
        func nonnegative(_ value: Double?) -> Double? {
            telemetryAvailable ? value.flatMap { $0.isFinite && $0 >= 0 && $0 <= 1_000_000 ? $0 : nil } : nil
        }
        let preferences = OrbitActivityPreferences()
        let ends = Self.visibleEnds(powerCountdown)
        // The ring empties from when this activity first saw the countdown; a later reading keeps that start.
        let started: Date? = ends.map { ends in
            if let previousEnds = previous?.powerCountdownEnds, abs(previousEnds.timeIntervalSince(ends)) < 2,
               let previousStart = previous?.powerCountdownStarted { return previousStart }
            return min(Date(), ends)
        }
        var state = OrbitActivityAttributes.ContentState(
            cpuUsage: percentage(cpuUsage), gpuUsage: percentage(gpuUsage), ramUsage: percentage(ramUsage),
            fps: telemetryAvailable ? fps.flatMap { $0.isFinite && $0 >= 0 && $0 <= 100_000 ? $0 : nil } : nil,
            gameName: telemetryAvailable ? gameName.map { String($0.prefix(80)) } : nil,
            isConnected: isConnected, lastUpdated: Date(),
            vramUsedGB: nonnegative(vramUsedGB), vramTotalGB: nonnegative(vramTotalGB),
            cpuPowerWatts: nonnegative(cpuPowerWatts), gpuPowerWatts: nonnegative(gpuPowerWatts),
            focus: ["overview", "gaming", "power"].contains(focus) ? focus : "overview",
            telemetryAvailable: telemetryAvailable,
            style: preferences.style, primaryMetric: preferences.primaryMetric, accent: preferences.accent,
            showGame: preferences.showGame, showTimestamp: preferences.showTimestamp,
            updateInterval: preferences.interval, isPaused: false,
            cpuTemp: nonnegative(cpuTemp).flatMap { $0 <= 150 ? $0 : nil }, gpuTemp: nonnegative(gpuTemp).flatMap { $0 <= 150 ? $0 : nil }
        )
        state.pcID = pcID
        if let ends, let started, let powerCountdown {
            state.powerCountdownAction = powerCountdown.action
            state.powerCountdownStarted = started
            state.powerCountdownEnds = ends
        }
        return state
    }

    /// The end of a countdown the activity should show: nil when there is none, or when the Live Activity's
    /// Cancel already stopped it (the app hears that from the PC a moment later).
    private static func visibleEnds(_ countdown: OrbitPowerCountdown?) -> Date? {
        guard let countdown, !OrbitActivityCountdownGate.wasCancelled(endingAt: countdown.until) else { return nil }
        return countdown.until
    }
}

#if DEBUG
// MARK: - Simulator check without a PC

extension OrbitViewModel {
    /// Starts the Live Activity on demo data so the Lock Screen and the Dynamic Island can be screenshotted in the
    /// simulator. Launch with `SIMCTL_CHILD_ORBIT_SELFTEST_LIVE_ACTIVITY=<mode>`, where mode is `rings` (Standard),
    /// `number` (Minimal), `bars` (Detailed), `countdown` (a demo Shut down: 30 s countdown with Cancel) or
    /// `offline` (a demo Sleep). It turns demo mode on; nothing reaches a real PC.
    ///
    /// `SIMCTL_CHILD_ORBIT_SELFTEST_WIDGETS=<mode>` puts every Home Screen and Lock Screen widget on sample readings
    /// (`live`: a game running, `idle`, `hot`: heat colours, `stale`: a dimmed old reading, `offline`: Wake); `off`
    /// returns them to the real PC. The choice stays until the next launch that names a mode.
    func runLiveActivitySelfTestIfAsked() {
        if let widgets = ProcessInfo.processInfo.environment["ORBIT_SELFTEST_WIDGETS"] {
            OrbitWidgetConnectionStore.setDebugWidgetDemo(widgets)
        }
        guard let mode = ProcessInfo.processInfo.environment["ORBIT_SELFTEST_LIVE_ACTIVITY"] else { return }
        let style = switch mode {
        case "number": "minimal"
        case "bars": "detailed"
        default: "standard"
        }
        UserDefaults.standard.set(style, forKey: "orbit.activity.style")
        Task { @MainActor in
            if !isDemoMode { setDemoMode(true) }
            try? await Task.sleep(for: .milliseconds(800))
            if !isDynamicIslandActive { toggleDynamicIsland() }
            try? await Task.sleep(for: .seconds(1.5))
            switch mode {
            case "countdown":
                await sendPowerAction("shutdown")
            case "offline":
                await sendPowerAction("sleep")
                await updateLiveActivity(force: true)
            default:
                await updateLiveActivity(force: true)
            }
        }
    }
}
#endif
