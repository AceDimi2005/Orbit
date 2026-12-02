import Foundation

// Alert presets (Recommended / Gamer / Minimal) and the alert sections newer PC Companions have (agent 4.7:
// `disk`, `windowsUpdate`, `crash`, `firstDay`, `weekly`, `temperature.sustainedMinutes`). Older agents don't
// send those keys, so `has(_:)` decides whether a toggle is shown at all; anything a preset sets for them is
// simply ignored by an older PC.

extension OrbitAlertSettings {
    /// Whether the PC's settings include this section (a newer PC Companion).
    func has(_ section: String) -> Bool { raw[section] != nil }

    private func enabled(_ section: String, default value: Bool) -> Bool { raw[section]?["enabled"]?.bool ?? value }

    private mutating func setEnabled(_ section: String, _ value: Bool) {
        var object = raw[section] ?? .object([:])
        object["enabled"] = .bool(value)
        raw[section] = object
    }

    var disk: Bool { get { enabled("disk", default: true) } set { setEnabled("disk", newValue) } }
    var windowsUpdate: Bool { get { enabled("windowsUpdate", default: true) } set { setEnabled("windowsUpdate", newValue) } }
    var crash: Bool { get { enabled("crash", default: true) } set { setEnabled("crash", newValue) } }
    var firstDay: Bool { get { enabled("firstDay", default: false) } set { setEnabled("firstDay", newValue) } }
    var weekly: Bool { get { enabled("weekly", default: false) } set { setEnabled("weekly", newValue) } }

    /// Free space below which `disk.low` fires (GB, 1–1000 on the PC).
    var minFreeGB: Int {
        get { raw["disk"]?["minFreeGB"]?.double.map { Int($0.rounded()) } ?? 10 }
        set {
            var object = raw["disk"] ?? .object([:])
            object["minFreeGB"] = .number(Double(newValue))
            raw["disk"] = object
        }
    }

    /// Minutes of heat before `temperature.sustained` (0 = off; 0–120 on the PC).
    var sustainedMinutes: Int {
        get { raw["temperature"]?["sustainedMinutes"]?.double.map { Int($0.rounded()) } ?? 10 }
        set {
            var object = raw["temperature"] ?? .object([:])
            object["sustainedMinutes"] = .number(Double(newValue))
            raw["temperature"] = object
        }
    }
}

/// One tap sets every alert family to a sensible mix. The PC stores the result (`PUT /api/alerts`); the chosen
/// preset's name is kept on this device only, to show which one is in use.
enum OrbitAlertPreset: String, CaseIterable, Identifiable, Sendable {
    case recommended, gamer, minimal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recommended: "Recommended"
        case .gamer: "Gamer"
        case .minimal: "Minimal"
        }
    }

    var subtitle: String {
        switch self {
        case .recommended: "Downloads, heat, health problems and a weekly summary."
        case .gamer: "Earlier heat warnings, every download and game update, the PC coming online."
        case .minimal: "Only what needs you: real overheating, a full disk, a crash."
        }
    }

    var systemImage: String {
        switch self {
        case .recommended: "star"
        case .gamer: "gamecontroller"
        case .minimal: "bell.slash"
        }
    }

    /// The alert lines the setup card lists for this preset.
    var highlights: [(icon: String, text: String)] {
        switch self {
        case .recommended:
            [("arrow.down.circle", "A download or game update is ready"),
             ("thermometer.high", "The PC runs hot (CPU 90 °C, GPU 85 °C)"),
             ("externaldrive.badge.exclamationmark", "A drive is almost full, or Windows needs a restart"),
             ("exclamationmark.triangle", "The PC shut down unexpectedly or went offline"),
             ("chart.bar.xaxis", "Your first day tomorrow, then a summary every Monday")]
        case .gamer:
            [("arrow.down.circle", "Every download and game update"),
             ("thermometer.high", "Heat warnings from CPU 85 °C, GPU 80 °C"),
             ("power", "The PC comes online"),
             ("exclamationmark.triangle", "Crashes, full drives and Windows restarts"),
             ("chart.bar.xaxis", "A summary every Monday")]
        case .minimal:
            [("thermometer.high", "Only serious heat (CPU 95 °C, GPU 90 °C)"),
             ("externaldrive.badge.exclamationmark", "A drive is almost full"),
             ("exclamationmark.triangle", "The PC shut down unexpectedly")]
        }
    }

    /// `settings` with this preset's choices; `pcToasts` and unknown keys are kept.
    func applied(to settings: OrbitAlertSettings) -> OrbitAlertSettings {
        var result = settings
        result.temperatureEnabled = true
        switch self {
        case .recommended:
            result.cpuLimit = 90; result.gpuLimit = 85; result.forSeconds = 30; result.sustainedMinutes = 10
            result.downloads = true; result.tasks = true; result.online = false; result.summary = true
            result.disk = true; result.minFreeGB = 10; result.windowsUpdate = true; result.crash = true
            result.firstDay = true; result.weekly = true
        case .gamer:
            result.cpuLimit = 85; result.gpuLimit = 80; result.forSeconds = 10; result.sustainedMinutes = 5
            result.downloads = true; result.tasks = true; result.online = true; result.summary = true
            result.disk = true; result.minFreeGB = 25; result.windowsUpdate = true; result.crash = true
            result.firstDay = true; result.weekly = true
        case .minimal:
            result.cpuLimit = 95; result.gpuLimit = 90; result.forSeconds = 60; result.sustainedMinutes = 15
            result.downloads = false; result.tasks = true; result.online = false; result.summary = false
            result.disk = true; result.minFreeGB = 5; result.windowsUpdate = false; result.crash = true
            result.firstDay = false; result.weekly = false
        }
        return result
    }

    /// The preset these settings match exactly (`firstDay` is left out: it only matters once), else nil ("Custom").
    static func matching(_ settings: OrbitAlertSettings) -> OrbitAlertPreset? {
        allCases.first { preset in
            var candidate = preset.applied(to: settings)
            candidate.firstDay = settings.firstDay
            // An older PC without the newer sections matches on what it has.
            for section in ["disk", "windowsUpdate", "crash", "firstDay", "weekly"] where !settings.has(section) {
                candidate.raw[section] = nil
            }
            if settings.raw["temperature"]?["sustainedMinutes"] == nil, var temperature = candidate.raw["temperature"] {
                temperature["sustainedMinutes"] = nil
                candidate.raw["temperature"] = temperature
            }
            return candidate == settings
        }
    }
}
