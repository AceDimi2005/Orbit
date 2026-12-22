import SwiftUI

// The PC tab's hero: three rings (CPU, GPU and Memory unless the user picked others) and one verdict line
// that says in words how the PC is doing. Built on `OrbitRingCluster`, which turns into rows at
// accessibility text sizes. A long press on the rings changes any of them in place.

struct PCRingCluster: View {
    @ObservedObject var vm: OrbitViewModel
    /// 104 pt on iPhone, 128 in the iPad's left column (smaller when the column is narrower).
    var ringDiameter: CGFloat = 104
    var onSelect: (PCRingMetric) -> Void
    /// Opens PC › Readings › Edit from the rings' context menu.
    var onEdit: () -> Void = {}
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.l) {
            OrbitRingCluster(items: PCRingReading.items(vm.dashboardConfiguration, vm: vm, palette: palette), maxDiameter: ringDiameter) { item in
                if let metric = PCRingMetric(rawValue: item.id) { onSelect(metric) }
            }
            .contextMenu {
                ForEach(vm.dashboardConfiguration.ringMetrics.indices, id: \.self) { index in
                    PCRingMetricPicker(title: PCRingMetricPicker.slotName(index), selection: Binding(
                        get: { vm.dashboardConfiguration.ringMetrics[index] },
                        set: { metric in
                            OrbitHaptics.selection()
                            withAnimation(OrbitMotion.state) { vm.dashboardConfiguration.setRing(index, to: metric) }
                        }
                    ), sensors: vm.dashboardConfiguration.pinnedSensors)
                    .pickerStyle(.menu)
                }
                Divider()
                Menu {
                    ForEach(vm.dashboardConfiguration.ringColors.indices, id: \.self) { index in
                        PCRingColorMenu(title: PCRingMetricPicker.slotName(index), hex: Binding(
                            get: { vm.dashboardConfiguration.ringColors[index] },
                            set: { hex in
                                OrbitHaptics.selection()
                                withAnimation(OrbitMotion.state) { vm.dashboardConfiguration.ringColors[index] = hex }
                            }
                        ))
                    }
                } label: {
                    Label("Colours", systemImage: "paintpalette")
                }
                Button { onEdit() } label: { Label("Edit readings", systemImage: "slider.horizontal.3") }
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

/// The reading picker for one ring, grouped by kind (Usage, Temperature, Power, Performance, Fans, and the sensors
/// picked from HWiNFO): a menu row in the readings editor and a submenu in the rings' context menu.
struct PCRingMetricPicker: View {
    let title: String
    @Binding var selection: PCRingMetric
    var sensors: [PCSensorPin] = []

    private static let slotNames = ["Left ring", "Middle ring", "Right ring"]

    static func categories(_ sensors: [PCSensorPin]) -> [PCRingMetric.Category] {
        PCRingMetric.Category.allCases.filter { $0 != .sensors || !sensors.isEmpty }
    }

    @ViewBuilder
    static func options(_ category: PCRingMetric.Category, sensors: [PCSensorPin]) -> some View {
        ForEach(category.metrics) { metric in
            Text(metric.longTitle).tag(metric)
        }
        if category == .sensors {
            ForEach(sensors) { pin in Text(verbatim: pin.title).tag(PCRingMetric.sensor(pin.id)) }
        }
    }

    static func slotName(_ index: Int) -> String {
        slotNames.indices.contains(index) ? slotNames[index] : "Ring \(index + 1)"
    }

    var body: some View {
        Picker(selection: $selection) {
            ForEach(Self.categories(sensors)) { category in
                Section(category.title) { Self.options(category, sensors: sensors) }
            }
        } label: {
            Text(title)
        }
    }
}

/// The same choice as a row of the editor. All of it opens the menu: a plain menu picker only answers on its value,
/// and a tap beside it landed on the colours underneath.
struct PCRingMetricRow: View {
    let title: String
    let value: String
    @Binding var selection: PCRingMetric
    var sensors: [PCSensorPin] = []
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Menu {
            // One picker per group: a single inline one drops the groups' names.
            ForEach(PCRingMetricPicker.categories(sensors)) { category in
                Picker(category.title, selection: $selection) { PCRingMetricPicker.options(category, sensors: sensors) }
                    .pickerStyle(.inline)
            }
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: title).foregroundStyle(palette.text1)
                Spacer(minLength: 8)
                Text(verbatim: value).foregroundStyle(palette.text2).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 13, weight: .medium)).foregroundStyle(palette.text2)
            }
            .font(.orbitBody)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

/// What a ring shows for one metric.
enum PCRingReading {
    /// The three rings of a layout (the one in use, or a draft in the editor) with their colours.
    @MainActor
    static func items(_ layout: DashboardConfiguration, vm: OrbitViewModel, palette: OrbitPalette) -> [OrbitRingItem] {
        layout.ringMetrics.enumerated().map { index, metric in
            let hex = layout.ringColors.indices.contains(index) ? layout.ringColors[index] : nil
            return item(metric, layout: layout, color: hex.flatMap(Color.init(orbitHex:)), vm: vm, palette: palette)
        }
    }

    @MainActor
    private static func item(_ metric: PCRingMetric, layout: DashboardConfiguration, color: Color?, vm: OrbitViewModel,
                             palette: OrbitPalette) -> OrbitRingItem {
        let m = vm.metrics
        let live = m.telemetryAvailable != false
        if let pin = layout.pin(metric.sensorID) {
            let reading = vm.sensorReadings[pin.id], value = live ? reading?.value : nil
            let shown = value.map { PCSensorFormat.part($0, pin: pin, compact: true) }
            return OrbitRingItem(id: metric.rawValue, value: shown?.value ?? "—", unit: shown?.unit, label: pin.ringTitle,
                                 caption: live ? PCSensorFormat.caption(reading, pin: pin) : nil,
                                 progress: pin.fraction(value, highest: vm.fullScale(of: pin)),
                                 tint: pin.isNeutral ? color ?? palette.accent : nil, baseTint: color)
        }
        let shown = live ? value(metric, metrics: m) : nil
        return OrbitRingItem(id: metric.rawValue, value: shown?.value ?? "—", unit: shown?.unit, label: metric.title,
                             caption: live ? caption(metric, vm: vm) : nil,
                             progress: live ? fraction(metric, metrics: m, peaks: vm.readingPeaks) : nil,
                             tint: metric.isNeutral ? color ?? palette.accent : nil, baseTint: color)
    }

    /// The reading in its own unit (%, °C, W, fps, MHz, rpm), nil when the PC doesn't report it.
    static func reading(_ metric: PCRingMetric, metrics m: PCMetrics) -> Double? {
        switch metric {
        case .cpu: return m.cpuUsage
        case .gpu: return m.gpuUsage
        case .memory, .vram, .storage: return fraction(metric, metrics: m, peaks: PCReadingPeaks()).map { $0 * 100 }
        case .cpuTemperature: return m.cpuTemp
        case .gpuTemperature: return m.gpuTemp
        case .coolantTemperature: return m.liquidTemp
        case .cpuPower: return m.cpuPowerWatts
        case .gpuPower: return m.gpuPowerWatts
        case .totalPower:
            let parts = [m.cpuPowerWatts, m.gpuPowerWatts].compactMap { $0 }
            return parts.isEmpty ? nil : parts.reduce(0, +)
        case .fps: return m.fps
        case .cpuClock: return m.cpuClockMHz
        case .cpuFan: return m.cpuFanRPM
        case .gpuFan: return m.gpuFanPercent
        case .sensor: return nil  // Not in the status answer: `OrbitViewModel.sensorReadings` has it.
        }
    }

    /// A raw reading as the ring writes it: "62" + "°", "245" + "W", "4.85" + "GHz".
    static func part(_ metric: PCRingMetric, _ raw: Double) -> PCValuePart {
        switch metric {
        case .cpu, .gpu, .memory, .vram, .storage, .gpuFan: return PCValuePart(value: "\(Int(raw.rounded()))", unit: "%")
        case .cpuTemperature, .gpuTemperature, .coolantTemperature: return PCValuePart(value: PCFormat.whole(raw), unit: "°")
        case .cpuPower, .gpuPower, .totalPower: return PCValuePart(value: PCFormat.whole(raw), unit: "W")
        case .fps: return PCValuePart(value: PCFormat.whole(raw), unit: "fps")
        case .cpuClock: return PCValuePart(value: PCFormat.number(raw / 1000, digits: 2), unit: "GHz")
        case .cpuFan: return PCValuePart(value: PCFormat.whole(raw), unit: "rpm")
        case .sensor: return PCValuePart(value: PCFormat.number(raw))
        }
    }

    /// The value in the ring, nil when the PC doesn't report it.
    static func value(_ metric: PCRingMetric, metrics m: PCMetrics) -> PCValuePart? {
        reading(metric, metrics: m).map { part(metric, $0) }
    }

    /// The line under the ring.
    @MainActor
    static func caption(_ metric: PCRingMetric, vm: OrbitViewModel) -> String? {
        let m = vm.metrics
        func degrees(_ value: Double?) -> String? { value.map { "\(PCFormat.whole($0))°" } }
        func load(_ value: Double?) -> String? { value.map { "\(PCFormat.percent($0)) load" } }
        func peak() -> String? {
            vm.readingPeaks.highest(metric).map { peak in
                let shown = part(metric, peak)
                return "Peak \(shown.value) \(shown.unit ?? "")".trimmingCharacters(in: .whitespaces)
            }
        }
        switch metric {
        case .cpu:
            return degrees(m.cpuTemp) ?? m.cpuClockMHz.map { "\(PCFormat.number($0 / 1000, digits: 2)) GHz" }
        case .gpu:
            return degrees(m.gpuTemp)
        case .memory:
            return m.ramTotalGB > 0 ? "\(PCFormat.number(m.ramUsedGB)) of \(PCFormat.whole(m.ramTotalGB)) GB" : nil
        case .vram:
            guard let used = m.vramUsedGB, let total = m.vramTotalGB, total > 0 else { return nil }
            return "\(PCFormat.number(used)) of \(PCFormat.whole(total)) GB"
        case .storage:
            guard m.ssdTotalTB > 0 else { return nil }
            let free = PCFormat.capacity(terabytes: max(0, m.ssdTotalTB - m.ssdUsedTB))
            return "\(free.value) \(free.unit ?? "") free"
        case .cpuTemperature: return load(m.cpuUsage)
        case .gpuTemperature: return load(m.gpuUsage)
        case .coolantTemperature: return degrees(m.cpuTemp).map { "CPU \($0)" }
        case .cpuPower, .gpuPower, .cpuClock, .cpuFan: return peak()
        case .totalPower:
            if let cpu = m.cpuPowerWatts, let gpu = m.gpuPowerWatts { return "\(PCFormat.whole(cpu)) + \(PCFormat.whole(gpu)) W" }
            return peak()
        case .fps:
            guard let game = m.activeGame, !game.isEmpty else { return m.fps == nil ? "No game" : nil }
            return game
        case .gpuFan: return degrees(m.gpuTemp)
        case .sensor: return nil
        }
    }

    /// 0…1: load, fill or temperature out of 100 °C (coolant out of 60 °C); watts, frames, clock and CPU fan
    /// against this PC's peak. nil when the PC doesn't report it.
    static func fraction(_ metric: PCRingMetric, metrics m: PCMetrics, peaks: PCReadingPeaks) -> Double? {
        switch metric {
        case .cpu: return m.cpuUsage / 100
        case .gpu: return m.gpuUsage.map { $0 / 100 }
        case .memory: return m.ramTotalGB > 0 ? m.ramUsedGB / m.ramTotalGB : nil
        case .vram:
            guard let used = m.vramUsedGB, let total = m.vramTotalGB, total > 0 else { return nil }
            return used / total
        case .storage: return m.ssdTotalTB > 0 ? m.ssdUsedTB / m.ssdTotalTB : nil
        case .cpuTemperature: return m.cpuTemp.map { $0 / 100 }
        case .gpuTemperature: return m.gpuTemp.map { $0 / 100 }
        case .coolantTemperature: return m.liquidTemp.map { $0 / 60 }
        case .gpuFan: return m.gpuFanPercent.map { $0 / 100 }
        case .cpuPower, .gpuPower, .totalPower, .fps, .cpuClock, .cpuFan:
            guard let value = reading(metric, metrics: m), let full = peaks.fullScale(for: metric), full > 0 else { return nil }
            return min(1, max(0, value / full))
        case .sensor: return nil
        }
    }

    /// The readings whose rings fill against a peak, from one status poll.
    static func peakReadings(_ m: PCMetrics) -> [PCRingMetric: Double] {
        var readings: [PCRingMetric: Double] = [:]
        for metric in PCRingMetric.allCases where metric.peakFloor != nil {
            if let value = reading(metric, metrics: m) { readings[metric] = value }
        }
        return readings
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
