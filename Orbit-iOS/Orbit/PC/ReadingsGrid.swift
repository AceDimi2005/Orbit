import SwiftUI

// The PC tab's readings: what each ring and tile says (worked out once here, so the tiles, the rings and
// the Metric detail sheet never disagree), the metric tile (§3.2) and the two-column grid.

// MARK: - Values

/// One number with its unit, e.g. "47" + "°" or "4.0" + "of 12 GB".
struct PCValuePart: Equatable {
    var value: String
    var unit: String?
}

/// A number (or a pair) rendered as one line: SF Pro Rounded with monospaced digits for the numbers, the
/// units in `text2`, shrinking as a whole (never below 60 %) instead of clipping.
struct PCReadingValueText: View {
    var parts: [PCValuePart]
    var separator: String = " · "
    var style: OrbitNumberStyle = .stat
    var color: Color? = nil
    @Environment(\.orbitPalette) private var palette
    @ScaledMetric private var size: CGFloat

    init(_ parts: [PCValuePart], separator: String = " · ", style: OrbitNumberStyle = .stat, color: Color? = nil) {
        self.parts = parts
        self.separator = separator
        self.style = style
        self.color = color
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.textStyle)
    }

    var body: some View {
        composed
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .allowsTightening(true)
            .contentTransition(.numericText())
    }

    private var composed: Text {
        let numberFont = Font.system(size: size, weight: style.weight, design: .rounded).monospacedDigit()
        guard !parts.isEmpty else {
            return Text(verbatim: "—").font(numberFont).foregroundStyle(palette.text3)
        }
        var text = Text(verbatim: "")
        for (index, part) in parts.enumerated() {
            if index > 0 {
                text = text + Text(verbatim: separator).font(.orbitUnit).foregroundStyle(palette.text2)
            }
            text = text + Text(verbatim: part.value).font(numberFont).foregroundStyle(color ?? palette.text1)
            if let unit = part.unit, !unit.isEmpty {
                let gap = unit.hasPrefix("°") || unit == "%" ? "" : " "
                text = text + Text(verbatim: gap + unit).font(.orbitUnit).foregroundStyle(palette.text2)
            }
        }
        return text
    }
}

/// Number formatting for readings: locale-aware decimals, no grouping surprises.
enum PCFormat {
    static func number(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).grouping(.never))
    }

    static func whole(_ value: Double) -> String { number(value.rounded(), digits: 0) }

    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    /// "1.14 TB" or "450 GB" from terabytes.
    static func capacity(terabytes: Double) -> PCValuePart {
        terabytes >= 1 ? PCValuePart(value: number(terabytes, digits: 2), unit: "TB")
            : PCValuePart(value: whole(terabytes * 1000), unit: "GB")
    }

    /// Megabits per second from the agent's megabytes per second ("69", "0.4").
    static func megabits(_ megabytesPerSecond: Double) -> String {
        let bits = max(0, megabytesPerSecond * 8)
        return bits >= 10 ? whole(bits) : number(bits, digits: 1)
    }

    /// Megabytes per second ("42", "0.8").
    static func megabytes(_ value: Double) -> String {
        let value = max(0, value)
        return value >= 10 ? whole(value) : number(value, digits: 1)
    }

    /// "2 h 50 min" as parts.
    static func uptime(_ seconds: Int) -> [PCValuePart] {
        let hours = seconds / 3600, minutes = (seconds % 3600) / 60
        if hours >= 48 { return [PCValuePart(value: "\(hours / 24)", unit: "d"), PCValuePart(value: "\(hours % 24)", unit: "h")] }
        if hours > 0 { return [PCValuePart(value: "\(hours)", unit: "h"), PCValuePart(value: "\(minutes)", unit: "min")] }
        return [PCValuePart(value: "\(minutes)", unit: "min")]
    }

    /// "up 4 h 12 min" for the status line.
    static func uptimeShort(_ seconds: Int) -> String {
        uptime(seconds).map { "\($0.value) \($0.unit ?? "")" }.joined(separator: " ")
    }
}

/// What one tile shows: its value (or a pair), its heat for the value colour, and exactly one picture.
struct PCTileReading {
    enum Visual {
        case bar(Double)
        case sparkline([Double])
        case caption(String)
        case none
    }

    var parts: [PCValuePart]
    var separator: String = " · "
    /// 0…1 where 0.85 turns the value `warning` and 0.95 `danger`; nil never heats up.
    var heat: Double?
    var visual: Visual

    @MainActor
    static func make(_ tile: PCReadingTile, vm: OrbitViewModel) -> PCTileReading {
        let m = vm.metrics, h = vm.history
        let live = m.telemetryAvailable != false
        func temp(_ value: Double?) -> PCValuePart? { value.map { PCValuePart(value: PCFormat.whole($0), unit: "°") } }
        func watts(_ value: Double?) -> PCValuePart? { value.map { PCValuePart(value: PCFormat.whole($0), unit: "W") } }
        /// One reading: its sparkline once there are three samples, else the caption.
        func single(_ part: PCValuePart?, heat: Double?, series: [Double], caption: String?) -> PCTileReading {
            guard live, let part else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            let visual: Visual
            if series.count >= 3 { visual = .sparkline(series) } else if let caption { visual = .caption(caption) } else { visual = .none }
            return PCTileReading(parts: [part], heat: heat, visual: visual)
        }
        switch tile {
        case .sensor(let id):
            guard let pin = vm.dashboardConfiguration.pin(id) else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            let reading = vm.sensorReadings[id]
            guard live, let value = reading?.value else {
                return PCTileReading(parts: [], heat: nil, visual: .caption(vm.sensorNote ?? "Not reported"))
            }
            let series = vm.sensorHistory[id] ?? []
            return PCTileReading(parts: [PCSensorFormat.part(value, pin: pin)], heat: pin.isNeutral ? nil : pin.fraction(value, highest: nil),
                                 visual: series.count >= 3 ? .sparkline(series) : .caption(PCSensorFormat.shortSource(pin.sensor)))
        case .load:
            guard live else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            var parts = [PCValuePart(value: PCFormat.whole(m.cpuUsage), unit: "%")], labels = ["CPU"]
            if let gpu = m.gpuUsage { parts.append(PCValuePart(value: PCFormat.whole(gpu), unit: "%")); labels.append("GPU") }
            return PCTileReading(parts: parts, heat: max(m.cpuUsage, m.gpuUsage ?? 0) / 100, visual: .caption(labels.joined(separator: " · ")))
        case .memory:
            guard live, m.ramTotalGB > 0 else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            let fraction = min(1, max(0, m.ramUsedGB / m.ramTotalGB))
            return PCTileReading(parts: [PCValuePart(value: PCFormat.number(m.ramUsedGB), unit: "of \(PCFormat.whole(m.ramTotalGB)) GB")],
                                 heat: fraction, visual: .bar(fraction))
        case .cpuTemperature:
            return single(temp(m.cpuTemp), heat: m.cpuTemp.map { $0 / 100 }, series: h.cpuTemp, caption: "\(PCFormat.percent(m.cpuUsage)) load")
        case .gpuTemperature:
            return single(temp(m.gpuTemp), heat: m.gpuTemp.map { $0 / 100 }, series: h.gpuTemp, caption: m.gpuUsage.map { "\(PCFormat.percent($0)) load" })
        case .cpuPower:
            return single(watts(m.cpuPowerWatts), heat: nil, series: h.cpuPower, caption: "CPU")
        case .gpuPower:
            return single(watts(m.gpuPowerWatts), heat: nil, series: h.gpuPower, caption: "GPU")
        case .fps:
            let game = m.activeGame.flatMap { $0.isEmpty ? nil : $0 }
            guard live, let fps = m.fps else {
                return PCTileReading(parts: [], heat: nil, visual: .caption(live && game == nil ? "No game running" : "Not reported"))
            }
            let visual: Visual
            if let game { visual = .caption(game) } else if h.fps.count >= 3 { visual = .sparkline(h.fps) } else { visual = .none }
            return PCTileReading(parts: [PCValuePart(value: PCFormat.whole(fps), unit: "fps")], heat: nil, visual: visual)
        case .temperatures:
            let pairs: [(String, PCValuePart)] = [("CPU", temp(m.cpuTemp)), ("GPU", temp(m.gpuTemp))].compactMap { label, part in part.map { (label, $0) } }
            let hottest = [m.cpuTemp, m.gpuTemp].compactMap { $0 }.max()
            return PCTileReading(parts: live ? pairs.map(\.1) : [], heat: hottest.map { $0 / 100 },
                                 visual: pairs.isEmpty || !live ? .caption("Not reported") : .caption(pairs.map(\.0).joined(separator: " · ")))
        case .powerDraw:
            let total = [m.cpuPowerWatts, m.gpuPowerWatts].compactMap { $0 }
            guard live, !total.isEmpty else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            let sum = total.reduce(0, +)
            let series = Self.summed(h.cpuPower, h.gpuPower)
            return PCTileReading(parts: [PCValuePart(value: PCFormat.whole(sum), unit: "W")], heat: nil,
                                 visual: series.count >= 3 ? .sparkline(series) : .caption(m.cpuPowerWatts != nil && m.gpuPowerWatts != nil ? "CPU · GPU" : (m.cpuPowerWatts != nil ? "CPU" : "GPU")))
        case .fans:
            var parts: [PCValuePart] = [], labels: [String] = []
            if let rpm = m.cpuFanRPM { parts.append(PCValuePart(value: PCFormat.whole(rpm), unit: "rpm")); labels.append("CPU") }
            if let percent = m.gpuFanPercent { parts.append(PCValuePart(value: PCFormat.whole(percent), unit: "%")); labels.append("GPU") }
            return PCTileReading(parts: live ? parts : [], heat: nil, visual: .caption(parts.isEmpty || !live ? "Not reported" : labels.joined(separator: " · ")))
        case .storage:
            guard m.ssdTotalTB > 0 else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            var free = PCFormat.capacity(terabytes: max(0, m.ssdTotalTB - m.ssdUsedTB))
            free.unit = (free.unit ?? "") + " free"
            let used = min(1, max(0, m.ssdUsedTB / m.ssdTotalTB))
            return PCTileReading(parts: [free], heat: used, visual: .bar(used))
        case .vram:
            guard live, let used = m.vramUsedGB else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            if let total = m.vramTotalGB, total > 0 {
                let fraction = min(1, max(0, used / total))
                return PCTileReading(parts: [PCValuePart(value: PCFormat.number(used), unit: "of \(PCFormat.whole(total)) GB")], heat: fraction, visual: .bar(fraction))
            }
            return PCTileReading(parts: [PCValuePart(value: PCFormat.number(used), unit: "GB")], heat: nil,
                                 visual: h.vramUsed.count >= 3 ? .sparkline(h.vramUsed) : .none)
        case .network:
            guard live, m.networkDownloadMBps != nil || m.networkUploadMBps != nil else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            let down = m.networkDownloadMBps.map { PCValuePart(value: "↓ " + PCFormat.megabits($0), unit: nil) }
            let up = m.networkUploadMBps.map { PCValuePart(value: "↑ " + PCFormat.megabits($0), unit: nil) }
            var parts = [down, up].compactMap { $0 }
            parts[parts.count - 1].unit = "Mb/s"
            return PCTileReading(parts: parts, heat: nil, visual: .caption(m.networkInterface ?? "Network"))
        case .diskActivity:
            guard live, m.diskReadMBps != nil || m.diskWriteMBps != nil else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            var parts = [m.diskReadMBps, m.diskWriteMBps].compactMap { $0 }.map { PCValuePart(value: PCFormat.megabytes($0), unit: nil) }
            parts[parts.count - 1].unit = "MB/s"
            let labels = [m.diskReadMBps.map { _ in "Read" }, m.diskWriteMBps.map { _ in "Write" }].compactMap { $0 }
            return PCTileReading(parts: parts, heat: nil, visual: .caption(labels.joined(separator: " · ")))
        case .coolant:
            guard live, let coolant = temp(m.liquidTemp) else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            let cooler = vm.componentName("cooler", detected: m.coolerName)
            return PCTileReading(parts: [coolant], heat: m.liquidTemp.map { $0 / 60 },
                                 visual: .caption(cooler == "Unavailable" ? "Coolant loop" : cooler))
        case .cpuClock:
            guard live, let clock = m.cpuClockMHz else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            return PCTileReading(parts: [PCValuePart(value: PCFormat.number(clock / 1000, digits: 2), unit: "GHz")], heat: nil,
                                 visual: h.cpuClock.count >= 3 ? .sparkline(h.cpuClock) : .none)
        case .uptime:
            guard live, m.uptimeSeconds > 0 else { return PCTileReading(parts: [], heat: nil, visual: .caption("Not reported")) }
            let since = Date().addingTimeInterval(-Double(m.uptimeSeconds))
            let sinceText = Calendar.current.isDateInToday(since) ? since.formatted(date: .omitted, time: .shortened)
                : since.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            return PCTileReading(parts: PCFormat.uptime(m.uptimeSeconds), separator: " ", heat: nil, visual: .caption("Since \(sinceText)"))
        }
    }

    /// Two histories added sample by sample over the stretch both cover.
    static func summed(_ a: [Double], _ b: [Double]) -> [Double] {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        let count = min(a.count, b.count)
        return zip(a.suffix(count), b.suffix(count)).map { $0 + $1 }
    }
}

// MARK: - Tile

/// A metric tile: the label and a chevron, the value (warm or hot values change colour, nothing else), and
/// one picture under it: a 4 pt bar, a 28 pt sparkline or a caption.
struct PCReadingTileView: View {
    let title: String
    let reading: PCTileReading
    var dimmed = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.orbitSubheadStrong)
                    .foregroundStyle(palette.text2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .minimumScaleFactor(0.85)
                    .allowsTightening(true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.glyph)
                    .accessibilityHidden(true)
            }
            PCReadingValueText(reading.parts, separator: reading.separator, style: .stat,
                               color: dimmed ? palette.text2 : palette.valueColor(reading.heat))
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            visual
        }
        .padding(OrbitSpacing.cardPadding)
        .frame(maxWidth: .infinity, minHeight: 112, maxHeight: .infinity, alignment: .topLeading)
        .orbitCard(radius: OrbitRadius.tile)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(spokenValue)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var visual: some View {
        switch reading.visual {
        case .bar(let fraction):
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.track)
                    Capsule()
                        .fill(dimmed ? palette.text3 : palette.loadTint(fraction))
                        .frame(width: max(4, geometry.size.width * min(1, max(0, fraction))))
                }
            }
            .frame(height: 4)
            .animation(OrbitMotion.ring, value: fraction)
        case .sparkline(let values):
            OrbitSparkline(values: values, tint: dimmed ? palette.text3 : palette.accent, lineWidth: 1.5)
                .frame(height: 28)
        case .caption(let text):
            Text(text)
                .font(.orbitFootnote)
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        case .none:
            EmptyView()
        }
    }

    private var spokenValue: String {
        guard !reading.parts.isEmpty else { return "Not reported" }
        var words = reading.parts.map { [$0.value, $0.unit].compactMap { $0 }.joined(separator: " ") }.joined(separator: ", ")
        if case .caption(let caption) = reading.visual { words += ", " + caption }
        return words
    }
}

// MARK: - Grid

/// Tiles in two columns (three in the iPad's right column) with a 12 pt gap; rows share their height and a lone
/// last tile spans the row. One column at accessibility text sizes.
struct PCReadingsGrid: View {
    @ObservedObject var vm: OrbitViewModel
    let tiles: [PCReadingTile]
    var dimmed = false
    var maxColumns = 2
    var onSelect: (PCReadingTile) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var columns: Int { dynamicTypeSize.isAccessibilitySize ? 1 : maxColumns }
    var body: some View {
        Group {
            if columns > 2 {
                rows
            } else {
                grid
            }
        }
        .animation(OrbitMotion.state, value: tiles)
    }

    private func rowTiles(from start: Int) -> [PCReadingTile] {
        Array(tiles[start..<min(start + columns, tiles.count)])
    }

    private func tileButton(_ tile: PCReadingTile) -> some View {
        Button { onSelect(tile) } label: {
            PCReadingTileView(title: vm.dashboardConfiguration.title(tile), reading: PCTileReading.make(tile, vm: vm), dimmed: dimmed)
        }
        .buttonStyle(OrbitPlainPressStyle())
    }

    /// Two columns (iPhone): a lone last tile spans both.
    private var grid: some View {
        Grid(horizontalSpacing: OrbitSpacing.item, verticalSpacing: OrbitSpacing.item) {
            ForEach(Array(stride(from: 0, to: tiles.count, by: columns)), id: \.self) { start in
                GridRow {
                    let row = rowTiles(from: start)
                    ForEach(row) { tile in
                        tileButton(tile)
                            .gridCellColumns(row.count == 1 ? columns : 1)
                    }
                }
            }
        }
    }

    /// Three columns (iPad): rows of equal-width tiles of one height; a short last row shares the width evenly.
    private var rows: some View {
        VStack(spacing: OrbitSpacing.item) {
            ForEach(Array(stride(from: 0, to: tiles.count, by: columns)), id: \.self) { start in
                HStack(spacing: OrbitSpacing.item) {
                    ForEach(rowTiles(from: start)) { tile in
                        tileButton(tile)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
