import Charts
import SwiftUI

// Metric detail (§5.1): one reading up close. A large ring (or the value), the component, the last minute
// as a line chart from `vm.history`, the related readings as rows, and "See history" (Session graphs, Pro).

/// A ring or a tile, opened from the PC tab.
enum PCMetricDetail: Identifiable, Hashable {
    case ring(PCRingMetric)
    case tile(PCReadingTile)

    var id: String {
        switch self {
        case .ring(let metric): "ring.\(metric.rawValue)"
        case .tile(let tile): "tile.\(tile.rawValue)"
        }
    }

    func title(in layout: DashboardConfiguration) -> String {
        switch self {
        case .ring(.cpu): "Processor"
        case .ring(.gpu): "Graphics"
        case .ring(let metric): layout.longTitle(metric)
        case .tile(let tile): layout.title(tile)
        }
    }

    var sensorID: String? {
        switch self {
        case .ring(let metric): metric.sensorID
        case .tile(let tile): tile.sensorID
        }
    }
}

struct MetricDetailSheet: View {
    @ObservedObject var vm: OrbitViewModel
    let detail: PCMetricDetail
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// One line of the chart.
    private struct Series: Identifiable {
        var id: String { name }
        let name: String
        let values: [Double]
        let isPrimary: Bool
    }

    /// Readings arrive every 2 seconds: the last 30 are the last minute.
    private static let window = 30
    private static let step = 2.0

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let gutter = OrbitSpacing.gutter(forWidth: geometry.size.width)
                ScrollView {
                    VStack(alignment: .leading, spacing: OrbitSpacing.xl) {
                        hero
                        if !series.isEmpty { chart }
                        if !rows.isEmpty {
                            OrbitListGroup {
                                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                                    if index > 0 { OrbitListDivider(leadingInset: 16) }
                                    OrbitListRow(row.0, value: row.1, numericValue: true, showsChevron: false)
                                }
                            }
                        }
                        OrbitListGroup {
                            NavigationLink {
                                OrbitProGate(title: "Session Graphs", message: "Recorded sessions with FPS, temperature and power history are part of Orbit Pro.") {
                                    SessionHistoryView(vm: vm)
                                }
                            } label: {
                                OrbitListRow("See history", systemImage: "chart.xyaxis.line")
                            }
                            .buttonStyle(OrbitRowButtonStyle())
                        }
                    }
                    .padding(.horizontal, gutter)
                    .padding(.bottom, OrbitSpacing.xl)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .orbitToolbarIcon()
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .modifier(OrbitSheetBackground())
        .orbitAppearance()
    }

    // MARK: Hero

    private var title: String { detail.title(in: vm.dashboardConfiguration) }

    /// The HWiNFO sensor this sheet is about, if it is one.
    private var pin: PCSensorPin? { vm.dashboardConfiguration.pin(detail.sensorID) }
    private var sensorReading: OrbitSensorReading? { pin.flatMap { vm.sensorReadings[$0.id] } }

    /// The colour the user gave this ring, if any.
    private var ringColor: Color? {
        guard case .ring(let metric) = detail, let index = vm.dashboardConfiguration.ringMetrics.firstIndex(of: metric),
              vm.dashboardConfiguration.ringColors.indices.contains(index) else { return nil }
        return vm.dashboardConfiguration.ringColors[index].flatMap(Color.init(orbitHex:))
    }

    @ViewBuilder
    private var hero: some View {
        VStack(spacing: OrbitSpacing.s) {
            if let progress = ringProgress {
                OrbitRing(progress: progress, tint: isNeutral ? ringColor ?? palette.accent : palette.loadTint(progress, base: ringColor), lineWidth: 14)
                    .frame(width: 168, height: 168)
                    .overlay {
                        PCReadingValueText(heroParts, style: .hero, color: isNeutral ? nil : palette.valueColor(progress))
                            .padding(24)
                            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    }
            } else {
                PCReadingValueText(heroParts, separator: heroSeparator, style: .hero, color: palette.valueColor(heroHeat))
                    .frame(minHeight: 72)
            }
            Text(componentName)
                .font(.orbitHeadline)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let caption = heroCaption {
                Text(caption)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, OrbitSpacing.xs)
        .accessibilityElement(children: .combine)
    }

    private var metrics: PCMetrics { vm.metrics }

    /// Watts, frames, clock and fans fill in the accent and never turn orange or red.
    private var isNeutral: Bool {
        if let pin { return pin.isNeutral }
        if case .ring(let metric) = detail { return metric.isNeutral }
        return false
    }

    private var ringProgress: Double? {
        guard metrics.telemetryAvailable != false else { return nil }
        if let pin { return pin.fraction(sensorReading?.value, highest: vm.fullScale(of: pin)) }
        switch detail {
        case .ring(let metric): return PCRingReading.fraction(metric, metrics: metrics, peaks: vm.readingPeaks)
        case .tile(.storage): return PCRingReading.fraction(.storage, metrics: metrics, peaks: vm.readingPeaks)
        case .tile(.vram): return PCRingReading.fraction(.vram, metrics: metrics, peaks: vm.readingPeaks)
        case .tile(.memory): return PCRingReading.fraction(.memory, metrics: metrics, peaks: vm.readingPeaks)
        case .tile: return nil
        }
    }

    private var heroParts: [PCValuePart] {
        if let pin {
            guard metrics.telemetryAvailable != false, let value = sensorReading?.value else { return [] }
            return [PCSensorFormat.part(value, pin: pin)]
        }
        switch detail {
        case .ring(let metric):
            guard metrics.telemetryAvailable != false, let value = PCRingReading.value(metric, metrics: metrics) else { return [] }
            return [value]
        case .tile(let tile):
            if let ringProgress { return [PCValuePart(value: "\(Int((ringProgress * 100).rounded()))", unit: "%")] }
            return PCTileReading.make(tile, vm: vm).parts
        }
    }

    private var heroSeparator: String {
        if case .tile(let tile) = detail { return PCTileReading.make(tile, vm: vm).separator }
        return " · "
    }

    private var heroHeat: Double? {
        if case .tile(let tile) = detail { return PCTileReading.make(tile, vm: vm).heat }
        return nil
    }

    private var heroCaption: String? {
        if pin != nil { return sensorReading == nil ? vm.sensorNote : "Read by HWiNFO" }
        switch detail {
        case .ring(.fps):
            // The game is already the heading.
            return nil
        case .ring(let metric):
            return PCRingReading.caption(metric, vm: vm)
        case .tile(let tile):
            if case .caption(let caption) = PCTileReading.make(tile, vm: vm).visual { return caption }
            return nil
        }
    }

    private var componentName: String {
        switch detail {
        case .ring(.cpu), .ring(.cpuTemperature), .ring(.cpuPower), .ring(.cpuClock),
             .tile(.cpuClock), .tile(.cpuTemperature), .tile(.cpuPower):
            return vm.componentName("cpu", detected: metrics.cpuName)
        case .ring(.gpu), .ring(.vram), .ring(.gpuTemperature), .ring(.gpuPower), .ring(.gpuFan),
             .tile(.vram), .tile(.gpuTemperature), .tile(.gpuPower):
            return vm.componentName("gpu", detected: metrics.gpuName)
        case .ring(.memory), .tile(.memory): return vm.componentName("memory", detected: "System memory")
        case .ring(.storage), .tile(.storage), .tile(.diskActivity):
            return vm.componentName("storage", detected: vm.specs?.disks.first?.name ?? "System drive")
        case .ring(.coolantTemperature), .ring(.cpuFan), .tile(.coolant), .tile(.fans):
            return vm.componentName("cooler", detected: metrics.coolerName == "Unavailable" ? "Cooling" : metrics.coolerName)
        case .tile(.network): return metrics.networkInterface ?? "Network"
        case .ring(.totalPower), .tile(.temperatures), .tile(.powerDraw), .tile(.load): return "CPU and GPU"
        case .ring(.fps), .tile(.fps):
            guard let game = metrics.activeGame, !game.isEmpty else { return "No game running" }
            return game
        case .tile(.uptime): return "Since Windows started"
        case .ring(.sensor), .tile(.sensor): return pin?.sensor ?? "HWiNFO"
        }
    }

    // MARK: Chart

    private var series: [Series] {
        let h = vm.history
        func last(_ values: [Double]) -> [Double] { Array(values.suffix(Self.window)) }
        if let pin {
            let scale = PCSensorFormat.chartScale(pin, highest: vm.fullScale(of: pin))
            return [Series(name: pin.title, values: last(vm.sensorHistory[pin.id] ?? []).map { $0 / scale.divisor }, isPrimary: true)]
                .filter { $0.values.count >= 2 }
        }
        switch detail {
        case .ring(.cpu): return [Series(name: "CPU", values: last(h.cpuUsage), isPrimary: true)].filter { $0.values.count >= 2 }
        case .ring(.gpu): return [Series(name: "GPU", values: last(h.gpuUsage), isPrimary: true)].filter { $0.values.count >= 2 }
        case .tile(.load):
            return [Series(name: "CPU", values: last(h.cpuUsage), isPrimary: true), Series(name: "GPU", values: last(h.gpuUsage), isPrimary: false)]
                .filter { $0.values.count >= 2 }
        case .ring(.memory), .tile(.memory): return [Series(name: "Used", values: last(h.ramUsed), isPrimary: true)].filter { $0.values.count >= 2 }
        case .ring(.cpuTemperature), .tile(.cpuTemperature): return [Series(name: "CPU", values: last(h.cpuTemp), isPrimary: true)].filter { $0.values.count >= 2 }
        case .ring(.gpuTemperature), .tile(.gpuTemperature): return [Series(name: "GPU", values: last(h.gpuTemp), isPrimary: true)].filter { $0.values.count >= 2 }
        case .ring(.cpuPower), .tile(.cpuPower): return [Series(name: "CPU", values: last(h.cpuPower), isPrimary: true)].filter { $0.values.count >= 2 }
        case .ring(.gpuPower), .tile(.gpuPower): return [Series(name: "GPU", values: last(h.gpuPower), isPrimary: true)].filter { $0.values.count >= 2 }
        case .ring(.totalPower):
            return [Series(name: "Together", values: last(PCTileReading.summed(h.cpuPower, h.gpuPower)), isPrimary: true)].filter { $0.values.count >= 2 }
        case .ring(.fps), .tile(.fps): return [Series(name: "FPS", values: last(h.fps), isPrimary: true)].filter { $0.values.count >= 2 }
        case .ring(.cpuClock): return [Series(name: "Clock", values: last(h.cpuClock).map { $0 / 1000 }, isPrimary: true)].filter { $0.values.count >= 2 }
        case .ring(.vram), .tile(.vram): return [Series(name: "Used", values: last(h.vramUsed), isPrimary: true)].filter { $0.values.count >= 2 }
        case .tile(.temperatures):
            return [Series(name: "CPU", values: last(h.cpuTemp), isPrimary: true), Series(name: "GPU", values: last(h.gpuTemp), isPrimary: false)]
                .filter { $0.values.count >= 2 }
        case .tile(.powerDraw):
            return [Series(name: "CPU", values: last(h.cpuPower), isPrimary: true), Series(name: "GPU", values: last(h.gpuPower), isPrimary: false)]
                .filter { $0.values.count >= 2 }
        case .tile(.network): return [Series(name: "Download", values: last(h.download).map { $0 * 8 }, isPrimary: true)].filter { $0.values.count >= 2 }
        case .tile(.diskActivity): return [Series(name: "Read", values: last(h.diskRead), isPrimary: true)].filter { $0.values.count >= 2 }
        case .tile(.cpuClock): return [Series(name: "Clock", values: last(h.cpuClock).map { $0 / 1000 }, isPrimary: true)].filter { $0.values.count >= 2 }
        case .ring(.storage), .tile(.storage), .tile(.fans), .tile(.coolant), .tile(.uptime),
             .ring(.coolantTemperature), .ring(.cpuFan), .ring(.gpuFan), .ring(.sensor), .tile(.sensor): return []
        }
    }

    private var unit: String {
        if let pin { return PCSensorFormat.chartScale(pin, highest: vm.fullScale(of: pin)).unit }
        switch detail {
        case .ring(.cpu), .ring(.gpu), .tile(.load): return "%"
        case .ring(.memory), .ring(.vram), .tile(.vram), .tile(.memory): return "GB"
        case .tile(.temperatures), .ring(.cpuTemperature), .ring(.gpuTemperature), .tile(.cpuTemperature), .tile(.gpuTemperature): return "°C"
        case .tile(.powerDraw), .ring(.cpuPower), .ring(.gpuPower), .ring(.totalPower), .tile(.cpuPower), .tile(.gpuPower): return "W"
        case .ring(.fps), .tile(.fps): return "fps"
        case .tile(.network): return "Mb/s"
        case .tile(.diskActivity): return "MB/s"
        case .tile(.cpuClock), .ring(.cpuClock): return "GHz"
        default: return ""
        }
    }

    private var yDomain: ClosedRange<Double>? {
        switch detail {
        case .ring(.cpu), .ring(.gpu), .tile(.load): return 0...100
        case .ring(.memory), .tile(.memory): return metrics.ramTotalGB > 0 ? 0...metrics.ramTotalGB : nil
        case .ring(.vram), .tile(.vram): return (metrics.vramTotalGB ?? 0) > 0 ? 0...(metrics.vramTotalGB ?? 1) : nil
        default: return nil
        }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last minute")
                    .font(.orbitSubheadStrong)
                    .foregroundStyle(palette.text2)
                Spacer(minLength: 8)
                if series.count > 1 {
                    HStack(spacing: 12) {
                        ForEach(series) { line in
                            HStack(spacing: 6) {
                                Capsule().fill(line.isPrimary ? palette.accent : palette.text2).frame(width: 12, height: 3)
                                Text(line.name).font(.orbitFootnote).foregroundStyle(palette.text2)
                            }
                        }
                    }
                    .lineLimit(1)
                }
            }
            Chart {
                ForEach(series) { line in
                    ForEach(Array(line.values.enumerated()), id: \.offset) { index, value in
                        LineMark(
                            x: .value("Seconds", -Double(line.values.count - 1 - index) * Self.step),
                            y: .value(unit, value),
                            series: .value("Reading", line.name)
                        )
                        .foregroundStyle(line.isPrimary ? palette.accent : palette.text2)
                        .lineStyle(StrokeStyle(lineWidth: line.isPrimary ? 2 : 1.5, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                    }
                }
            }
            .chartXScale(domain: -Double(Self.window - 1) * Self.step...0)
            .modifier(OptionalYDomain(domain: yDomain))
            .chartXAxis {
                AxisMarks(values: [-60.0, -30.0, 0.0]) { value in
                    AxisValueLabel {
                        if let seconds = value.as(Double.self) {
                            Text(seconds == 0 ? "Now" : "\(Int(-seconds)) s")
                                .font(.orbitCaption)
                                .foregroundStyle(palette.text3)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(palette.separator)
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(verbatim: PCFormat.number(number, digits: number < 10 && unit != "%" ? 1 : 0) + (unit.isEmpty ? "" : " " + unit))
                                .font(.orbitCaption.monospacedDigit())
                                .foregroundStyle(palette.text3)
                        }
                    }
                }
            }
            .frame(height: dynamicTypeSize.isAccessibilitySize ? 220 : 160)
            .animation(.linear(duration: 0.3), value: series.map(\.values))
            .accessibilityLabel("\(title) over the last minute")
        }
        .padding(OrbitSpacing.cardPadding)
        .orbitCard()
    }

    // MARK: Rows

    private var rows: [(String, String)] {
        let m = metrics
        guard m.telemetryAvailable != false else { return [] }
        func temp(_ value: Double?) -> String? { value.map { "\(PCFormat.whole($0)) °C" } }
        func watts(_ value: Double?) -> String? { value.map { "\(PCFormat.whole($0)) W" } }
        func gigabytes(_ value: Double?) -> String? { value.map { "\(PCFormat.number($0)) GB" } }
        func percent(_ value: Double?) -> String? { value.map { PCFormat.percent($0) } }
        var list: [(String, String?)] = []
        switch detail {
        case .ring(.cpu), .ring(.cpuTemperature), .ring(.cpuPower), .ring(.cpuClock),
             .tile(.cpuClock), .tile(.cpuTemperature), .tile(.cpuPower):
            list = [("Temperature", temp(m.cpuTemp)),
                    ("Clock", m.cpuClockMHz.map { "\(PCFormat.number($0 / 1000, digits: 2)) GHz" }),
                    ("Power", watts(m.cpuPowerWatts)),
                    ("Fan", m.cpuFanRPM.map { "\(PCFormat.whole($0)) rpm" })]
            // The CPU ring's hero is already its usage.
            if detail != .ring(.cpu) { list.insert(("Usage", percent(m.cpuUsage)), at: 0) }
        case .ring(.gpu), .ring(.gpuTemperature), .ring(.gpuPower), .ring(.gpuFan),
             .tile(.gpuTemperature), .tile(.gpuPower):
            list = [("Temperature", temp(m.gpuTemp)), ("Power", watts(m.gpuPowerWatts)),
                    ("Fan", m.gpuFanPercent.map { PCFormat.percent($0) }),
                    ("Video memory", m.vramUsedGB.map { used in m.vramTotalGB.map { "\(PCFormat.number(used)) of \(PCFormat.whole($0)) GB" } ?? "\(PCFormat.number(used)) GB" })]
            if detail != .ring(.gpu) { list.insert(("Usage", percent(m.gpuUsage)), at: 0) }
        case .tile(.load):
            list = [("CPU", percent(m.cpuUsage)), ("GPU", percent(m.gpuUsage))]
        case .ring(.fps), .tile(.fps):
            list = [("Frame rate", m.fps.map { "\(PCFormat.whole($0)) fps" }), ("GPU usage", percent(m.gpuUsage)),
                    ("GPU temperature", temp(m.gpuTemp)), ("CPU usage", percent(m.cpuUsage))]
        case .ring(.memory), .tile(.memory):
            list = m.ramTotalGB > 0 ? [("Used", gigabytes(m.ramUsedGB)), ("Free", gigabytes(max(0, m.ramTotalGB - m.ramUsedGB))), ("Total", gigabytes(m.ramTotalGB))] : []
        case .ring(.vram), .tile(.vram):
            list = [("Used", gigabytes(m.vramUsedGB)), ("Total", gigabytes(m.vramTotalGB)), ("GPU temperature", temp(m.gpuTemp))]
        case .ring(.storage), .tile(.storage):
            if m.ssdTotalTB > 0 {
                let used = PCFormat.capacity(terabytes: m.ssdUsedTB), free = PCFormat.capacity(terabytes: max(0, m.ssdTotalTB - m.ssdUsedTB))
                let total = PCFormat.capacity(terabytes: m.ssdTotalTB)
                list = [("Used", "\(used.value) \(used.unit ?? "")"), ("Free", "\(free.value) \(free.unit ?? "")"), ("Total", "\(total.value) \(total.unit ?? "")")]
            }
        case .tile(.temperatures):
            list = [("CPU", temp(m.cpuTemp)), ("GPU", temp(m.gpuTemp)), ("Coolant", temp(m.liquidTemp)), ("Sensors", m.sensorSource)]
        case .tile(.powerDraw), .ring(.totalPower):
            let total = [m.cpuPowerWatts, m.gpuPowerWatts].compactMap { $0 }
            list = [("CPU", watts(m.cpuPowerWatts)), ("GPU", watts(m.gpuPowerWatts)), ("Together", total.isEmpty ? nil : watts(total.reduce(0, +)))]
        case .tile(.fans), .ring(.cpuFan):
            list = [("CPU fan", m.cpuFanRPM.map { "\(PCFormat.whole($0)) rpm" }), ("GPU fan", m.gpuFanPercent.map { PCFormat.percent($0) })]
        case .tile(.network):
            list = [("Download", m.networkDownloadMBps.map { "\(PCFormat.megabits($0)) Mb/s" }),
                    ("Upload", m.networkUploadMBps.map { "\(PCFormat.megabits($0)) Mb/s" })]
        case .tile(.diskActivity):
            list = [("Read", m.diskReadMBps.map { "\(PCFormat.megabytes($0)) MB/s" }), ("Write", m.diskWriteMBps.map { "\(PCFormat.megabytes($0)) MB/s" })]
        case .tile(.coolant), .ring(.coolantTemperature):
            list = [("Coolant", temp(m.liquidTemp)), ("CPU", temp(m.cpuTemp))]
        case .ring(.sensor), .tile(.sensor):
            guard let pin else { return [] }
            func shown(_ value: Double?) -> String? {
                value.map { let part = PCSensorFormat.part($0, pin: pin); return PCSensorFormat.text(part) }
            }
            list = [("Now", shown(sensorReading?.value)), ("Lowest", shown(sensorReading?.min)), ("Average", shown(sensorReading?.avg)),
                    ("Highest", shown(sensorReading?.max)), ("HWiNFO name", pin.name == nil ? nil : pin.label)]
        case .tile(.uptime):
            list = [("Uptime", m.uptimeSeconds > 0 ? PCFormat.uptimeShort(m.uptimeSeconds) : nil),
                    ("Last reading", vm.lastUpdated?.formatted(date: .omitted, time: .standard))]
        }
        // The peak a ring of watts, frames, clock or fan speed fills against.
        if case .ring(let metric) = detail, let peak = vm.readingPeaks.highest(metric) {
            let shown = PCRingReading.part(metric, peak)
            list.append(("Highest seen", "\(shown.value) \(shown.unit ?? "")".trimmingCharacters(in: .whitespaces)))
        }
        return list.compactMap { title, value in value.map { (title, $0) } }
    }
}

/// `chartYScale(domain:)` only when there is a natural range (0–100 %, 0–total GB).
private struct OptionalYDomain: ViewModifier {
    let domain: ClosedRange<Double>?

    func body(content: Content) -> some View {
        if let domain {
            content.chartYScale(domain: domain)
        } else {
            content
        }
    }
}
