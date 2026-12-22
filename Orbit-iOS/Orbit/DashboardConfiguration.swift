import Foundation

enum DashboardMetric: String, CaseIterable, Identifiable, Codable {
    case cpuLoad, gpuLoad, memory, storage, vram, cpuPower, gpuPower
    case cpuTemperature, gpuTemperature, coolantTemperature, cpuClock
    case network, diskActivity, uptime, fps, cpuFan, gpuFan

    var id: String { rawValue }
    var title: String {
        switch self {
        case .cpuLoad: return "Processor"
        case .gpuLoad: return "Graphics"
        case .memory: return "Memory"
        case .storage: return "Storage"
        case .vram: return "Video memory"
        case .cpuPower: return "CPU power"
        case .gpuPower: return "GPU power"
        case .cpuTemperature: return "CPU temperature"
        case .gpuTemperature: return "GPU temperature"
        case .coolantTemperature: return "Coolant"
        case .cpuClock: return "CPU clock"
        case .network: return "Network traffic"
        case .diskActivity: return "Disk activity"
        case .uptime: return "Uptime"
        case .fps: return "Game frame rate"
        case .cpuFan: return "CPU fan"
        case .gpuFan: return "GPU fan"
        }
    }
    var symbol: String {
        switch self {
        case .cpuLoad, .cpuClock: return "cpu"
        case .gpuLoad: return "square.stack.3d.up"
        case .memory, .vram: return "memorychip"
        case .storage, .diskActivity: return "internaldrive"
        case .cpuPower, .gpuPower: return "bolt.fill"
        case .cpuTemperature, .gpuTemperature: return "thermometer.medium"
        case .coolantTemperature: return "drop.fill"
        case .network: return "arrow.up.arrow.down"
        case .uptime: return "clock"
        case .fps: return "gamecontroller"
        case .cpuFan, .gpuFan: return "fanblades"
        }
    }
}

/// A sensor HWiNFO shares on the PC, pinned to the PC tab as a tile or a ring. Its ID is the one the PC gives it
/// (`/api/sensors`); the names are kept with the layout, so a pinned sensor reads right while the PC is off.
struct PCSensorPin: Codable, Equatable, Identifiable {
    var id: String
    /// HWiNFO's own label, "GPU Hot Spot Temperature".
    var label: String
    /// The sensor it belongs to, "GPU [#0]: NVIDIA GeForce RTX 4080".
    var sensor: String
    /// temperature, voltage, fan, current, power, clock, usage or other.
    var type: String
    var unit: String
    /// The user's own (shorter) name.
    var name: String? = nil

    var title: String {
        let custom = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? label : custom
    }

    /// The title under a ring, where only a word or three fit: "GPU Hot Spot" for HWiNFO's "GPU Hot Spot Temperature",
    /// since the value's unit already says what is measured. The user's own name is left alone.
    var ringTitle: String {
        let words = title.split(separator: " ")
        guard title == label, words.count > 2, let last = words.last,
              ["temperature", "power", "voltage"].contains(where: { $0 == type && last.lowercased() == $0 }) else { return title }
        return words.dropLast().joined(separator: " ")
    }

    var symbol: String {
        switch type {
        case "temperature": return "thermometer.medium"
        case "power": return "bolt"
        case "fan": return "fanblades"
        case "clock": return "cpu"
        case "usage": return "chart.bar"
        case "voltage", "current": return "bolt.batteryblock"
        default: return unit.uppercased() == "FPS" ? "gamecontroller" : "sensor"
        }
    }

    var isPercentage: Bool { unit == "%" }
    var isTemperature: Bool { type == "temperature" }
    /// Percentages and temperatures (out of 100 °C) have a scale of their own; everything else fills against
    /// the highest value seen.
    var hasOwnScale: Bool { isPercentage || isTemperature }
    /// Fills in its colour only and never warns: a fan at 100 % or a full ring of watts is no warning.
    var isNeutral: Bool { !hasOwnScale || type == "fan" }

    /// 0…1 for a ring or bar, nil without a value.
    func fraction(_ value: Double?, highest: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        if hasOwnScale { return min(1, max(0, value / 100)) }
        guard let highest, highest.isFinite, highest > 0 else { return nil }
        return min(1, max(0, value / highest))
    }
}

/// Raw values of the readings pinned from HWiNFO: `sensor:` and the sensor's ID.
private let sensorPrefix = "sensor:"

/// One of the three rings at the top of the PC tab (any three of these). The raw values are saved and synced,
/// so they never change; new readings are new cases.
enum PCRingMetric: RawRepresentable, CaseIterable, Identifiable, Codable, Hashable {
    case cpu, gpu, memory, vram, storage
    case cpuTemperature, gpuTemperature, coolantTemperature
    case cpuPower, gpuPower, totalPower
    case fps, cpuClock, cpuFan, gpuFan
    /// A sensor from HWiNFO by its ID; its name and unit are in `DashboardConfiguration.pinnedSensors`.
    case sensor(String)

    /// Orbit's own readings; sensors from HWiNFO come on top.
    static let allCases: [PCRingMetric] = [
        .cpu, .gpu, .memory, .vram, .storage, .cpuTemperature, .gpuTemperature, .coolantTemperature, .cpuPower,
        .gpuPower, .totalPower, .fps, .cpuClock, .cpuFan, .gpuFan
    ]

    init?(rawValue: String) {
        if let known = Self.allCases.first(where: { $0.rawValue == rawValue }) { self = known; return }
        guard rawValue.hasPrefix(sensorPrefix), rawValue.count > sensorPrefix.count else { return nil }
        self = .sensor(String(rawValue.dropFirst(sensorPrefix.count)))
    }

    // A plain switch: `==` and `hash` of a RawRepresentable type go through `rawValue`, so nothing here may compare.
    var rawValue: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "gpu"
        case .memory: return "memory"
        case .vram: return "vram"
        case .storage: return "storage"
        case .cpuTemperature: return "cpuTemperature"
        case .gpuTemperature: return "gpuTemperature"
        case .coolantTemperature: return "coolantTemperature"
        case .cpuPower: return "cpuPower"
        case .gpuPower: return "gpuPower"
        case .totalPower: return "totalPower"
        case .fps: return "fps"
        case .cpuClock: return "cpuClock"
        case .cpuFan: return "cpuFan"
        case .gpuFan: return "gpuFan"
        case .sensor(let id): return sensorPrefix + id
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let value = Self(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown ring \(raw)"))
        }
        self = value
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var id: String { rawValue }
    var sensorID: String? {
        if case .sensor(let id) = self { return id }
        return nil
    }

    /// Under the ring, so short enough for a third of an iPhone.
    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "Memory"
        case .vram: return "VRAM"
        case .storage: return "Storage"
        case .cpuTemperature: return "CPU temp"
        case .gpuTemperature: return "GPU temp"
        case .coolantTemperature: return "Coolant"
        case .cpuPower: return "CPU power"
        case .gpuPower: return "GPU power"
        case .totalPower: return "Power"
        case .fps: return "FPS"
        case .cpuClock: return "CPU clock"
        case .cpuFan: return "CPU fan"
        case .gpuFan: return "GPU fan"
        case .sensor: return "Sensor"
        }
    }

    /// In the ring pickers and at the top of the detail sheet.
    var longTitle: String {
        switch self {
        case .cpu: return "CPU usage"
        case .gpu: return "GPU usage"
        case .memory: return "Memory"
        case .vram: return "Video memory"
        case .storage: return "Storage"
        case .cpuTemperature: return "CPU temperature"
        case .gpuTemperature: return "GPU temperature"
        case .coolantTemperature: return "Coolant temperature"
        case .cpuPower: return "CPU power"
        case .gpuPower: return "GPU power"
        case .totalPower: return "CPU + GPU power"
        case .fps: return "Frame rate"
        case .cpuClock: return "CPU clock"
        case .cpuFan: return "CPU fan"
        case .gpuFan: return "GPU fan"
        case .sensor: return "Sensor"
        }
    }

    var symbol: String {
        switch self {
        case .cpu, .cpuClock: return "cpu"
        case .gpu: return "square.stack.3d.up"
        case .memory, .vram: return "memorychip"
        case .storage: return "internaldrive"
        case .cpuTemperature, .gpuTemperature: return "thermometer.medium"
        case .coolantTemperature: return "drop"
        case .cpuPower, .gpuPower, .totalPower: return "bolt"
        case .fps: return "gamecontroller"
        case .cpuFan, .gpuFan: return "fanblades"
        case .sensor: return "sensor"
        }
    }

    /// How the ring pickers group the readings.
    enum Category: String, CaseIterable, Identifiable {
        case usage, temperature, power, performance, fans
        /// The sensors pinned from HWiNFO; `metrics` has none of its own.
        case sensors
        var id: String { rawValue }
        var title: String {
            switch self {
            case .usage: return "Usage"
            case .temperature: return "Temperature"
            case .power: return "Power"
            case .performance: return "Performance"
            case .fans: return "Fans"
            case .sensors: return "HWiNFO"
            }
        }
        var metrics: [PCRingMetric] { PCRingMetric.allCases.filter { $0.category == self } }
    }

    var category: Category {
        switch self {
        case .cpu, .gpu, .memory, .vram, .storage: return .usage
        case .cpuTemperature, .gpuTemperature, .coolantTemperature: return .temperature
        case .cpuPower, .gpuPower, .totalPower: return .power
        case .fps, .cpuClock: return .performance
        case .cpuFan, .gpuFan: return .fans
        case .sensor: return .sensors
        }
    }

    /// Watts, frames, clock and fan speed have no natural 100 %: their rings fill against the highest value
    /// this PC has reported (`PCReadingPeaks`), never against less than this floor. nil for readings with a scale
    /// of their own (percentages, and temperatures out of 100 °C).
    var peakFloor: Double? {
        switch self {
        case .cpuPower: return 65
        case .gpuPower: return 100
        case .totalPower: return 150
        case .fps: return 60
        case .cpuClock: return 1000
        case .cpuFan: return 1000
        default: return nil
        }
    }

    /// The highest believable reading (W, fps, MHz, rpm). Anything above is a sensor glitch and never becomes a peak.
    var peakCeiling: Double {
        switch self {
        case .cpuPower: return 1000
        case .gpuPower: return 1500
        case .totalPower: return 2500
        case .fps: return 1000
        case .cpuClock: return 10000
        case .cpuFan: return 10000
        default: return .infinity
        }
    }

    /// Fills in the accent only: a full ring of watts, frames or fan speed is not a warning. Usage and
    /// temperatures turn orange at 85 % and red at 95 %.
    var isNeutral: Bool { peakFloor != nil || self == .gpuFan }

    static let defaults: [PCRingMetric] = [.cpu, .gpu, .memory]
}

/// The ring colours on offer, light enough for Orbit's dark pages and apart from each other. A saved colour is just
/// its hex value, so any other colour (the system colour picker) works the same.
enum PCRingColor: String, CaseIterable, Identifiable {
    case cyan = "64D2FF", blue = "5E9BFF", purple = "B78CFF", pink = "FF6FAE", red = "FF6961"
    case orange = "FFB340", yellow = "FFE066", green = "5CE08A"

    var id: String { rawValue }
    var name: String {
        switch self {
        case .cyan: return "Cyan"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        }
    }

    /// "Different colours" in the readings editor.
    static let distinct: [String?] = [cyan.rawValue, purple.rawValue, green.rawValue]

    /// `FF5A5F` from `ff5a5f` or `#FF5A5F`; nil for anything that isn't six hexadecimal digits.
    static func cleaned(_ hex: String?) -> String? {
        guard var value = hex?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() else { return nil }
        if value.hasPrefix("#") { value.removeFirst() }
        return value.count == 6 && value.allSatisfy { $0.isASCII && $0.isHexDigit } ? value : nil
    }
}

/// The highest watts, frame rate, clock and CPU fan speed one PC has reported. Kept per PC on this device
/// (not synced), so a ring of watts shows how hard the PC works against what it has done before.
struct PCReadingPeaks: Codable, Equatable {
    /// Keyed by `PCRingMetric.rawValue`.
    private(set) var values: [String: Double] = [:]

    init() {}

    func highest(_ metric: PCRingMetric) -> Double? { values[metric.rawValue] }

    /// What a full ring stands for, or nil for a reading with its own scale.
    func fullScale(for metric: PCRingMetric) -> Double? {
        guard let floor = metric.peakFloor else { return nil }
        return max(floor, values[metric.rawValue] ?? 0)
    }

    /// The highest value one pinned sensor has reported.
    func highest(sensor id: String) -> Double? { values[sensorPrefix + id] }

    /// Raises a pinned sensor's peak; true when it went up. Peaks of sensors no longer pinned stay: they cost nothing.
    mutating func record(sensor id: String, _ value: Double?) -> Bool {
        guard let value, value.isFinite, value > (values[sensorPrefix + id] ?? 0) else { return false }
        values[sensorPrefix + id] = value
        return true
    }

    /// Raises each peak to its new reading; true when one went up (worth saving).
    mutating func record(_ readings: [PCRingMetric: Double]) -> Bool {
        var raised = false
        for (metric, value) in readings where metric.peakFloor != nil && value.isFinite && value > 0 && value <= metric.peakCeiling {
            if value > (values[metric.rawValue] ?? 0) {
                values[metric.rawValue] = value
                raised = true
            }
        }
        return raised
    }
}

/// A reading tile on the PC tab. Pairs share one tile (CPU · GPU), so there are fewer, calmer tiles.
enum PCReadingTile: RawRepresentable, CaseIterable, Identifiable, Codable, Hashable {
    case temperatures, powerDraw, fans, storage, vram, network, diskActivity, coolant, cpuClock, uptime
    case load, memory, cpuTemperature, gpuTemperature, cpuPower, gpuPower, fps
    /// A sensor from HWiNFO by its ID; its name and unit are in `DashboardConfiguration.pinnedSensors`.
    case sensor(String)

    /// Orbit's own tiles; sensors from HWiNFO come on top.
    static let allCases: [PCReadingTile] = [
        .temperatures, .powerDraw, .fans, .storage, .vram, .network, .diskActivity, .coolant, .cpuClock, .uptime,
        .load, .memory, .cpuTemperature, .gpuTemperature, .cpuPower, .gpuPower, .fps
    ]

    init?(rawValue: String) {
        if let known = Self.allCases.first(where: { $0.rawValue == rawValue }) { self = known; return }
        guard rawValue.hasPrefix(sensorPrefix), rawValue.count > sensorPrefix.count else { return nil }
        self = .sensor(String(rawValue.dropFirst(sensorPrefix.count)))
    }

    // A plain switch: `==` and `hash` of a RawRepresentable type go through `rawValue`, so nothing here may compare.
    var rawValue: String {
        switch self {
        case .temperatures: return "temperatures"
        case .powerDraw: return "powerDraw"
        case .fans: return "fans"
        case .storage: return "storage"
        case .vram: return "vram"
        case .network: return "network"
        case .diskActivity: return "diskActivity"
        case .coolant: return "coolant"
        case .cpuClock: return "cpuClock"
        case .uptime: return "uptime"
        case .load: return "load"
        case .memory: return "memory"
        case .cpuTemperature: return "cpuTemperature"
        case .gpuTemperature: return "gpuTemperature"
        case .cpuPower: return "cpuPower"
        case .gpuPower: return "gpuPower"
        case .fps: return "fps"
        case .sensor(let id): return sensorPrefix + id
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let value = Self(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown tile \(raw)"))
        }
        self = value
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var id: String { rawValue }
    var sensorID: String? {
        if case .sensor(let id) = self { return id }
        return nil
    }
    var title: String {
        switch self {
        case .temperatures: return "Temperatures"
        case .powerDraw: return "Power draw"
        case .fans: return "Fans"
        case .storage: return "Storage"
        case .vram: return "VRAM"
        case .network: return "Network"
        case .diskActivity: return "Disk activity"
        case .coolant: return "Coolant"
        case .cpuClock: return "CPU clock"
        case .uptime: return "Uptime"
        case .load: return "Usage"
        case .memory: return "Memory"
        case .cpuTemperature: return "CPU temperature"
        case .gpuTemperature: return "GPU temperature"
        case .cpuPower: return "CPU power"
        case .gpuPower: return "GPU power"
        case .fps: return "Frame rate"
        case .sensor: return "Sensor"
        }
    }
    var symbol: String {
        switch self {
        case .temperatures, .cpuTemperature, .gpuTemperature: return "thermometer.medium"
        case .powerDraw, .cpuPower, .gpuPower: return "bolt"
        case .fans: return "fanblades"
        case .storage, .diskActivity: return "internaldrive"
        case .vram, .memory: return "memorychip"
        case .network: return "arrow.up.arrow.down"
        case .coolant: return "drop"
        case .cpuClock: return "cpu"
        case .uptime: return "clock"
        case .load: return "chart.bar"
        case .fps: return "gamecontroller"
        case .sensor: return "sensor"
        }
    }

    /// The tile an old Overview card now lives in; nil for the cards that became rings or the stream card.
    init?(legacy metric: DashboardMetric) {
        switch metric {
        case .cpuLoad, .gpuLoad, .memory, .fps: return nil
        case .storage: self = .storage
        case .vram: self = .vram
        case .cpuPower, .gpuPower: self = .powerDraw
        case .cpuTemperature, .gpuTemperature: self = .temperatures
        case .coolantTemperature: self = .coolant
        case .cpuClock: self = .cpuClock
        case .network: self = .network
        case .diskActivity: self = .diskActivity
        case .uptime: self = .uptime
        case .cpuFan, .gpuFan: self = .fans
        }
    }

    /// Tiles added after 1.1 come last, so a saved order keeps its place and the new tiles appear under it.
    static let defaultOrder: [PCReadingTile] = [.temperatures, .powerDraw, .storage, .network, .vram, .fans, .diskActivity, .cpuClock, .coolant, .uptime,
                                                .load, .memory, .cpuTemperature, .gpuTemperature, .cpuPower, .gpuPower, .fps]
    static let defaultVisible: [PCReadingTile] = [.temperatures, .powerDraw, .storage, .network]
}

enum LiveActivityFocus: String, CaseIterable, Codable, Identifiable {
    case overview, gaming, power
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Stable raw-value storage tolerates newer, removed, or reordered card types.
/// The PC tab reads `ringMetrics`, `orderedVisibleTiles` and `showsVolume`. The older card fields stay, so
/// layouts saved by earlier versions (and synced through iCloud) migrate into tiles the first time they load.
struct DashboardConfiguration: Equatable, Codable {
    /// Exactly three, different.
    var ringMetrics: [PCRingMetric]
    /// One colour per ring as a hex value (`PCRingColor`), nil for the theme's accent. Exactly three.
    var ringColors: [String?]
    /// Name, unit and kind of every HWiNFO sensor shown as a ring or tile.
    private(set) var pinnedSensors: [PCSensorPin]
    /// Every tile once, in the user's order.
    var tileOrder: [PCReadingTile]
    var visibleTiles: [PCReadingTile]
    var metricOrder: [DashboardMetric]
    var visibleMetrics: [DashboardMetric]
    var columnCount: Int
    var showsGame: Bool
    var showsVolume: Bool
    var showsQuickControls: Bool
    var showsSpecifications: Bool
    var showsConnectionStatus: Bool
    var activityFocus: LiveActivityFocus

    var orderedVisibleMetrics: [DashboardMetric] {
        metricOrder.filter { visibleMetrics.contains($0) }
    }

    var orderedVisibleTiles: [PCReadingTile] {
        tileOrder.filter { visibleTiles.contains($0) }
    }

    /// The sensors to ask the PC for on every reading: the ones on screen.
    var shownSensorIDs: [String] {
        var seen = Set<String>()
        return (ringMetrics.compactMap(\.sensorID) + orderedVisibleTiles.compactMap(\.sensorID)).filter { seen.insert($0).inserted }
    }

    func pin(_ id: String?) -> PCSensorPin? {
        guard let id else { return nil }
        return pinnedSensors.first { $0.id == id }
    }

    func title(_ metric: PCRingMetric) -> String { pin(metric.sensorID)?.title ?? metric.title }
    func longTitle(_ metric: PCRingMetric) -> String { pin(metric.sensorID)?.title ?? metric.longTitle }
    func title(_ tile: PCReadingTile) -> String { pin(tile.sensorID)?.title ?? tile.title }
    func symbol(_ tile: PCReadingTile) -> String { pin(tile.sensorID)?.symbol ?? tile.symbol }

    static var balanced: Self {
        Self(visibleMetrics: [.cpuLoad, .gpuLoad, .memory, .storage, .vram, .gpuPower])
    }
    static var gaming: Self {
        Self(metricOrder: [.fps, .gpuLoad, .vram, .cpuLoad, .gpuPower, .cpuPower, .gpuTemperature, .cpuTemperature],
             visibleMetrics: [.fps, .gpuLoad, .vram, .cpuLoad, .gpuPower, .cpuPower, .gpuTemperature, .cpuTemperature],
             activityFocus: .gaming, ringMetrics: [.cpu, .gpu, .vram],
             tileOrder: [.temperatures, .powerDraw, .fans, .network], visibleTiles: [.temperatures, .powerDraw, .fans, .network])
    }
    static var workstation: Self {
        Self(metricOrder: [.cpuLoad, .memory, .cpuClock, .cpuPower, .network, .diskActivity, .storage, .uptime],
             visibleMetrics: [.cpuLoad, .memory, .cpuClock, .cpuPower, .network, .diskActivity, .storage, .uptime],
             ringMetrics: [.cpu, .memory, .storage],
             tileOrder: [.cpuClock, .powerDraw, .diskActivity, .network, .uptime, .temperatures],
             visibleTiles: [.cpuClock, .powerDraw, .diskActivity, .network, .uptime, .temperatures])
    }
    static var cooling: Self {
        Self(metricOrder: [.cpuTemperature, .gpuTemperature, .coolantTemperature, .cpuFan, .gpuFan, .cpuPower, .gpuPower],
             visibleMetrics: [.cpuTemperature, .gpuTemperature, .coolantTemperature, .cpuFan, .gpuFan, .cpuPower, .gpuPower],
             activityFocus: .power,
             tileOrder: [.temperatures, .fans, .coolant, .powerDraw], visibleTiles: [.temperatures, .fans, .coolant, .powerDraw])
    }
    static var allMetrics: Self {
        Self(visibleMetrics: DashboardMetric.allCases, visibleTiles: PCReadingTile.defaultOrder)
    }

    /// The presets the readings editor offers, by name.
    static var presets: [(name: String, configuration: Self)] {
        [("Balanced", .balanced), ("Gaming", .gaming), ("Workstation", .workstation), ("Cooling", .cooling), ("All", .allMetrics)]
    }

    /// The same rings and tiles (what the PC tab shows), whatever the older card fields say.
    func showsSameReadings(as other: Self) -> Bool {
        ringMetrics == other.ringMetrics && orderedVisibleTiles == other.orderedVisibleTiles
    }

    init(metricOrder: [DashboardMetric] = DashboardMetric.allCases,
         visibleMetrics: [DashboardMetric] = [.cpuLoad, .gpuLoad, .memory, .storage, .vram, .gpuPower],
         columnCount: Int = 2, showsGame: Bool = true, showsVolume: Bool = true,
         showsQuickControls: Bool = true, showsSpecifications: Bool = true,
         showsConnectionStatus: Bool = true, activityFocus: LiveActivityFocus = .overview,
         ringMetrics: [PCRingMetric] = PCRingMetric.defaults,
         ringColors: [String?] = [nil, nil, nil],
         pinnedSensors: [PCSensorPin] = [],
         tileOrder: [PCReadingTile] = PCReadingTile.defaultOrder,
         visibleTiles: [PCReadingTile] = PCReadingTile.defaultVisible) {
        self.ringMetrics = ringMetrics
        self.ringColors = ringColors
        self.pinnedSensors = pinnedSensors
        self.tileOrder = tileOrder
        self.visibleTiles = visibleTiles
        self.metricOrder = metricOrder
        self.visibleMetrics = visibleMetrics
        self.columnCount = columnCount
        self.showsGame = showsGame
        self.showsVolume = showsVolume
        self.showsQuickControls = showsQuickControls
        self.showsSpecifications = showsSpecifications
        self.showsConnectionStatus = showsConnectionStatus
        self.activityFocus = activityFocus
        normalize()
    }

    mutating func setVisible(_ metric: DashboardMetric, _ visible: Bool) {
        visibleMetrics.removeAll { $0 == metric }
        if visible { visibleMetrics.append(metric) }
    }

    mutating func setTileVisible(_ tile: PCReadingTile, _ visible: Bool) {
        visibleTiles.removeAll { $0 == tile }
        if visible { visibleTiles.append(tile) }
    }

    /// Puts `metric` in ring `index`; a ring already showing it swaps with that slot, colour included.
    mutating func setRing(_ index: Int, to metric: PCRingMetric) {
        guard ringMetrics.indices.contains(index) else { return }
        if let other = ringMetrics.firstIndex(of: metric) {
            ringMetrics.swapAt(index, other)
            if ringColors.indices.contains(index), ringColors.indices.contains(other) { ringColors.swapAt(index, other) }
        } else {
            ringMetrics[index] = metric
        }
    }

    /// Shows a sensor from HWiNFO in ring `index`.
    mutating func setRing(_ index: Int, to pin: PCSensorPin) {
        keep(pin)
        setRing(index, to: .sensor(pin.id))
    }

    /// Adds a sensor from HWiNFO as the first tile (or just shows its tile again).
    mutating func addTile(_ pin: PCSensorPin) {
        keep(pin)
        let tile = PCReadingTile.sensor(pin.id)
        if !tileOrder.contains(tile) {
            // After the tiles already shown, before the hidden ones: right where the grid ends.
            let end = tileOrder.lastIndex { visibleTiles.contains($0) }.map { $0 + 1 } ?? 0
            tileOrder.insert(tile, at: end)
        }
        setTileVisible(tile, true)
    }

    /// Removes a sensor's tile for good (a ring showing the sensor keeps it).
    mutating func removeTile(_ tile: PCReadingTile) {
        guard tile.sensorID != nil else { return }
        tileOrder.removeAll { $0 == tile }
        visibleTiles.removeAll { $0 == tile }
        dropUnusedPins()
    }

    /// The user's own name for a sensor; "" goes back to HWiNFO's.
    mutating func rename(sensor id: String, to name: String) {
        guard let index = pinnedSensors.firstIndex(where: { $0.id == id }) else { return }
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        pinnedSensors[index].name = clean.isEmpty || clean == pinnedSensors[index].label ? nil : clean
    }

    /// A preset's rings, tiles and Live Activity focus. Colours, the volume card and pinned sensors stay the
    /// user's own; sensors the preset doesn't show are kept as hidden tiles.
    func applying(preset: Self) -> Self {
        var result = preset
        result.showsVolume = showsVolume
        result.ringColors = ringColors
        result.pinnedSensors = pinnedSensors
        result.tileOrder += pinnedSensors.map { .sensor($0.id) }
        result.normalize()
        return result
    }

    private mutating func keep(_ pin: PCSensorPin) {
        if let index = pinnedSensors.firstIndex(where: { $0.id == pin.id }) {
            let name = pinnedSensors[index].name
            pinnedSensors[index] = pin
            pinnedSensors[index].name = pin.name ?? name
        } else {
            pinnedSensors.append(pin)
        }
    }

    private mutating func dropUnusedPins() {
        let used = Set(ringMetrics.compactMap(\.sensorID) + tileOrder.compactMap(\.sensorID))
        var seen = Set<String>()
        pinnedSensors = pinnedSensors.filter { used.contains($0.id) && seen.insert($0.id).inserted }
    }

    mutating func normalize() {
        // A sensor without its name and unit (or a name without a ring or tile) says nothing: it goes.
        let known = Set(pinnedSensors.map(\.id))
        ringMetrics.removeAll { $0.sensorID.map { !known.contains($0) } ?? false }
        tileOrder.removeAll { $0.sensorID.map { !known.contains($0) } ?? false }
        visibleTiles.removeAll { $0.sensorID.map { !known.contains($0) } ?? false }
        ringColors = (0..<3).map { ringColors.indices.contains($0) ? PCRingColor.cleaned(ringColors[$0]) : nil }
        var rings = Set<PCRingMetric>()
        ringMetrics = Array((ringMetrics + PCRingMetric.defaults + PCRingMetric.allCases).filter { rings.insert($0).inserted }.prefix(3))
        var tiles = Set<PCReadingTile>()
        tileOrder = (tileOrder + PCReadingTile.defaultOrder).filter { tiles.insert($0).inserted }
        tiles.removeAll()
        visibleTiles = visibleTiles.filter { tiles.insert($0).inserted }
        var seen = Set<DashboardMetric>()
        metricOrder = (metricOrder + DashboardMetric.allCases).filter { seen.insert($0).inserted }
        seen.removeAll()
        visibleMetrics = visibleMetrics.filter { seen.insert($0).inserted }
        columnCount = columnCount == 1 ? 1 : 2
        dropUnusedPins()
    }

    private enum CodingKeys: String, CodingKey {
        case metricOrder, visibleMetrics, columnCount, showsGame, showsVolume, showsQuickControls
        case showsSpecifications, showsConnectionStatus, activityFocus
        case ringMetrics, tileOrder, visibleTiles, ringColors, pinnedSensors
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(metricOrder, forKey: .metricOrder)
        try c.encode(visibleMetrics, forKey: .visibleMetrics)
        try c.encode(columnCount, forKey: .columnCount)
        try c.encode(showsGame, forKey: .showsGame)
        try c.encode(showsVolume, forKey: .showsVolume)
        try c.encode(showsQuickControls, forKey: .showsQuickControls)
        try c.encode(showsSpecifications, forKey: .showsSpecifications)
        try c.encode(showsConnectionStatus, forKey: .showsConnectionStatus)
        try c.encode(activityFocus, forKey: .activityFocus)
        try c.encode(ringMetrics, forKey: .ringMetrics)
        try c.encode(tileOrder, forKey: .tileOrder)
        try c.encode(visibleTiles, forKey: .visibleTiles)
        // Written only when used, so an untouched layout stays byte for byte what earlier versions wrote.
        if ringColors.contains(where: { $0 != nil }) { try c.encode(ringColors.map { $0 ?? "" }, forKey: .ringColors) }
        if !pinnedSensors.isEmpty { try c.encode(pinnedSensors, forKey: .pinnedSensors) }
    }

    /// Rings and tiles for a layout saved before the PC tab: a preset keeps its new version, a hand-made
    /// layout keeps its cards as tiles in the same order (CPU and GPU cards of a kind share one tile).
    static func migratedReadings(metricOrder: [DashboardMetric], visibleMetrics: [DashboardMetric])
        -> (rings: [PCRingMetric], order: [PCReadingTile], visible: [PCReadingTile]) {
        for (_, preset) in presets where preset.metricOrder == metricOrder && Set(preset.visibleMetrics) == Set(visibleMetrics) {
            return (preset.ringMetrics, preset.tileOrder, preset.visibleTiles)
        }
        var seen = Set<PCReadingTile>()
        let order = (metricOrder.compactMap(PCReadingTile.init(legacy:)) + PCReadingTile.defaultOrder).filter { seen.insert($0).inserted }
        seen.removeAll()
        let visible = metricOrder.filter { visibleMetrics.contains($0) }.compactMap(PCReadingTile.init(legacy:)).filter { seen.insert($0).inserted }
        // A VRAM card without a Memory card asked for video memory more than system memory.
        var rings = PCRingMetric.defaults
        if visibleMetrics.contains(.vram), !visibleMetrics.contains(.memory) { rings = [.cpu, .gpu, .vram] }
        return (rings, order, visible)
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.balanced
        metricOrder = try c.decodeIfPresent([String].self, forKey: .metricOrder)?.compactMap(DashboardMetric.init(rawValue:)) ?? defaults.metricOrder
        visibleMetrics = try c.decodeIfPresent([String].self, forKey: .visibleMetrics)?.compactMap(DashboardMetric.init(rawValue:)) ?? defaults.visibleMetrics
        columnCount = try c.decodeIfPresent(Int.self, forKey: .columnCount) ?? 2
        showsGame = try c.decodeIfPresent(Bool.self, forKey: .showsGame) ?? true
        showsVolume = try c.decodeIfPresent(Bool.self, forKey: .showsVolume) ?? true
        showsQuickControls = try c.decodeIfPresent(Bool.self, forKey: .showsQuickControls) ?? true
        showsSpecifications = try c.decodeIfPresent(Bool.self, forKey: .showsSpecifications) ?? true
        showsConnectionStatus = try c.decodeIfPresent(Bool.self, forKey: .showsConnectionStatus) ?? true
        activityFocus = LiveActivityFocus(rawValue: try c.decodeIfPresent(String.self, forKey: .activityFocus) ?? "overview") ?? .overview
        ringColors = (try? c.decodeIfPresent([String].self, forKey: .ringColors))?.map { PCRingColor.cleaned($0) } ?? []
        pinnedSensors = (try? c.decodeIfPresent([PCSensorPin].self, forKey: .pinnedSensors)) ?? []
        let savedRings = try c.decodeIfPresent([String].self, forKey: .ringMetrics)?.compactMap(PCRingMetric.init(rawValue:))
        let savedVisible = try c.decodeIfPresent([String].self, forKey: .visibleTiles)?.compactMap(PCReadingTile.init(rawValue:))
        if let savedRings, let savedVisible {
            ringMetrics = savedRings
            tileOrder = try c.decodeIfPresent([String].self, forKey: .tileOrder)?.compactMap(PCReadingTile.init(rawValue:)) ?? PCReadingTile.defaultOrder
            visibleTiles = savedVisible
        } else {
            var seen = Set<DashboardMetric>()
            let fullOrder = (metricOrder + DashboardMetric.allCases).filter { seen.insert($0).inserted }
            let migrated = Self.migratedReadings(metricOrder: fullOrder, visibleMetrics: visibleMetrics)
            ringMetrics = migrated.rings
            tileOrder = migrated.order
            visibleTiles = migrated.visible
        }
        normalize()
    }
}
