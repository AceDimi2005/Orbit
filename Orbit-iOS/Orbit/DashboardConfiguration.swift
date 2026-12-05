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

/// One of the three rings at the top of the PC tab (any three of these). The raw values are saved and synced,
/// so they never change; new readings are new cases.
enum PCRingMetric: String, CaseIterable, Identifiable, Codable {
    case cpu, gpu, memory, vram, storage
    case cpuTemperature, gpuTemperature, coolantTemperature
    case cpuPower, gpuPower, totalPower
    case fps, cpuClock, cpuFan, gpuFan

    var id: String { rawValue }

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
        }
    }

    /// How the ring pickers group the readings.
    enum Category: String, CaseIterable, Identifiable {
        case usage, temperature, power, performance, fans
        var id: String { rawValue }
        var title: String {
            switch self {
            case .usage: return "Usage"
            case .temperature: return "Temperature"
            case .power: return "Power"
            case .performance: return "Performance"
            case .fans: return "Fans"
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
enum PCReadingTile: String, CaseIterable, Identifiable, Codable {
    case temperatures, powerDraw, fans, storage, vram, network, diskActivity, coolant, cpuClock, uptime
    case load, memory, cpuTemperature, gpuTemperature, cpuPower, gpuPower, fps

    var id: String { rawValue }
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
         tileOrder: [PCReadingTile] = PCReadingTile.defaultOrder,
         visibleTiles: [PCReadingTile] = PCReadingTile.defaultVisible) {
        self.ringMetrics = ringMetrics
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

    /// Puts `metric` in ring `index`; a ring already showing it swaps with that slot.
    mutating func setRing(_ index: Int, to metric: PCRingMetric) {
        guard ringMetrics.indices.contains(index) else { return }
        if let other = ringMetrics.firstIndex(of: metric) { ringMetrics.swapAt(index, other) } else { ringMetrics[index] = metric }
    }

    mutating func normalize() {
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
    }

    private enum CodingKeys: String, CodingKey {
        case metricOrder, visibleMetrics, columnCount, showsGame, showsVolume, showsQuickControls
        case showsSpecifications, showsConnectionStatus, activityFocus
        case ringMetrics, tileOrder, visibleTiles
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
