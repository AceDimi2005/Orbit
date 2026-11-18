import SwiftUI

// The PC tab's hero: three rings (CPU, GPU and Memory unless the user picked others) and one verdict line
// that says in words how the PC is doing. Built on `OrbitRingCluster`, which turns into rows at
// accessibility text sizes.

struct PCRingCluster: View {
    @ObservedObject var vm: OrbitViewModel
    /// 104 pt on iPhone, 128 in the iPad's left column (smaller when the column is narrower).
    var ringDiameter: CGFloat = 104
    var onSelect: (PCRingMetric) -> Void
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.l) {
            OrbitRingCluster(items: vm.dashboardConfiguration.ringMetrics.map { PCRingReading.item($0, vm: vm) },
                             maxDiameter: ringDiameter) { item in
                if let metric = PCRingMetric(rawValue: item.id) { onSelect(metric) }
            }
            Text(PCVerdict.text(vm: vm))
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
                .animation(OrbitMotion.state, value: PCVerdict.text(vm: vm))
        }
    }
}

/// What a ring shows for one metric.
enum PCRingReading {
    @MainActor
    static func item(_ metric: PCRingMetric, vm: OrbitViewModel) -> OrbitRingItem {
        let m = vm.metrics
        let live = m.telemetryAvailable != false
        func degrees(_ value: Double?) -> String? { value.map { "\(PCFormat.whole($0))°" } }
        let fraction = Self.fraction(metric, metrics: m)
        let value = live ? fraction.map { "\(Int(($0 * 100).rounded()))" } : nil
        var caption: String?
        switch metric {
        case .cpu:
            caption = degrees(m.cpuTemp) ?? m.cpuClockMHz.map { "\(PCFormat.number($0 / 1000, digits: 2)) GHz" }
        case .gpu:
            caption = degrees(m.gpuTemp)
        case .memory:
            if m.ramTotalGB > 0 { caption = "\(PCFormat.number(m.ramUsedGB)) of \(PCFormat.whole(m.ramTotalGB)) GB" }
        case .vram:
            if let used = m.vramUsedGB, let total = m.vramTotalGB, total > 0 { caption = "\(PCFormat.number(used)) of \(PCFormat.whole(total)) GB" }
        case .storage:
            if m.ssdTotalTB > 0 {
                let free = PCFormat.capacity(terabytes: max(0, m.ssdTotalTB - m.ssdUsedTB))
                caption = "\(free.value) \(free.unit ?? "") free"
            }
        }
        return OrbitRingItem(id: metric.rawValue, value: value ?? "—", unit: value == nil ? nil : "%", label: metric.title,
                             caption: live ? caption : nil, progress: live ? fraction : nil)
    }

    /// 0…1 load or fill, nil when the PC doesn't report it.
    static func fraction(_ metric: PCRingMetric, metrics m: PCMetrics) -> Double? {
        switch metric {
        case .cpu: return m.cpuUsage / 100
        case .gpu: return m.gpuUsage.map { $0 / 100 }
        case .memory: return m.ramTotalGB > 0 ? m.ramUsedGB / m.ramTotalGB : nil
        case .vram:
            guard let used = m.vramUsedGB, let total = m.vramTotalGB, total > 0 else { return nil }
            return used / total
        case .storage: return m.ssdTotalTB > 0 ? m.ssdUsedTB / m.ssdTotalTB : nil
        }
    }
}

/// One line, at most two, built from simple rules: what is working hard (or hot), what is playing, or that
/// all is calm.
enum PCVerdict {
    @MainActor
    static func text(vm: OrbitViewModel) -> String {
        let m = vm.metrics
        guard m.telemetryAvailable != false else { return "Collecting the first readings from \(vm.isDemoMode ? m.hostname : vm.selectedPCName)…" }
        var sentences: [String] = []

        // The busiest part at 85 % or more, or the hottest at 85 °C or more.
        let loads: [(String, Double?, Double?)] = [
            ("GPU", m.gpuUsage.map { $0 / 100 }, m.gpuTemp),
            ("CPU", m.cpuUsage / 100, m.cpuTemp),
            ("Memory", m.ramTotalGB > 0 ? m.ramUsedGB / m.ramTotalGB : nil, nil),
        ]
        if let busy = loads.filter({ ($0.1 ?? 0) >= 0.85 }).max(by: { ($0.1 ?? 0) < ($1.1 ?? 0) }) {
            if busy.0 == "Memory" {
                sentences.append("Memory is almost full — \(PCFormat.percent((busy.1 ?? 0) * 100)).")
            } else if let temperature = busy.2 {
                sentences.append("\(busy.0) is working hard — \(PCFormat.whole(temperature)) °C.")
            } else {
                sentences.append("\(busy.0) is working hard.")
            }
        } else if let hot = [("GPU", m.gpuTemp), ("CPU", m.cpuTemp)].filter({ ($0.1 ?? 0) >= 85 }).max(by: { ($0.1 ?? 0) < ($1.1 ?? 0) }),
                  let temperature = hot.1 {
            sentences.append("\(hot.0) is hot — \(PCFormat.whole(temperature)) °C.")
        }

        if let game = m.activeGame, !game.isEmpty {
            if let fps = m.fps, fps > 0 {
                sentences.append("\(game) at \(PCFormat.whole(fps)) fps.")
            } else {
                sentences.append("Playing \(game).")
            }
        }

        if sentences.isEmpty {
            let busiest = max(m.cpuUsage, m.gpuUsage ?? 0)
            let hottest = [m.cpuTemp, m.gpuTemp].compactMap { $0 }.max()
            if busiest < 15 {
                sentences.append(hottest.map { $0 < 70 } ?? true ? "Idle and running cool." : "Idle, but warm — \(PCFormat.whole(hottest ?? 0)) °C.")
            } else if let hottest, hottest >= 75 {
                sentences.append("Busy and warm — \(PCFormat.whole(hottest)) °C.")
            } else {
                sentences.append("Running cool.")
            }
        }
        return sentences.joined(separator: " ")
    }
}
