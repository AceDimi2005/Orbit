import Foundation

@main
struct DashboardConfigurationTests {
    static func main() throws {
        let defaults = DashboardConfiguration.balanced
        precondition(defaults.orderedVisibleMetrics.count == 6)
        var custom = DashboardConfiguration.gaming
        custom.columnCount = 1
        custom.showsGame = false
        custom.showsVolume = false
        custom.showsQuickControls = false
        custom.setVisible(.cpuLoad, false)
        custom.setVisible(.network, true)
        custom.metricOrder.swapAt(0, 1)
        let data = try JSONEncoder().encode(custom)
        let restored = try JSONDecoder().decode(DashboardConfiguration.self, from: data)
        precondition(restored == custom, "Save/load must preserve order, visibility and layout")
        precondition(!restored.orderedVisibleMetrics.contains(.cpuLoad) && restored.orderedVisibleMetrics.contains(.network))
        precondition(restored.activityFocus == .gaming && !restored.showsVolume)

        let future = Data(#"{"metricOrder":["vram","futureMetric","vram","cpuPower"],"visibleMetrics":["futureMetric","cpuPower","cpuPower"],"columnCount":9,"activityFocus":"futureFocus"}"#.utf8)
        let migrated = try JSONDecoder().decode(DashboardConfiguration.self, from: future)
        precondition(migrated.metricOrder.prefix(2) == [.vram, .cpuPower])
        precondition(Set(migrated.metricOrder).count == DashboardMetric.allCases.count)
        precondition(migrated.visibleMetrics == [.cpuPower] && migrated.columnCount == 2 && migrated.activityFocus == .overview)
        let empty = try JSONDecoder().decode(DashboardConfiguration.self, from: Data(#"{"visibleMetrics":[]}"#.utf8))
        precondition(empty.orderedVisibleMetrics.isEmpty, "Hiding every card is an intentional choice")
        let legacy = try JSONDecoder().decode(DashboardConfiguration.self, from: Data("{}".utf8))
        precondition(legacy == defaults)
        precondition(DashboardConfiguration.allMetrics.orderedVisibleMetrics.count == 17)

        // The PC tab: three rings and combined tiles, migrated from the old cards.
        precondition(legacy.ringMetrics == [.cpu, .gpu, .memory] && legacy.orderedVisibleTiles == [.temperatures, .powerDraw, .storage, .network],
                     "An untouched layout gets the new default readings")
        let handMade = try JSONDecoder().decode(DashboardConfiguration.self, from: Data(#"{"visibleMetrics":["cpuTemperature","network","gpuPower","cpuLoad","gpuTemperature"]}"#.utf8))
        precondition(handMade.orderedVisibleTiles == [.powerDraw, .temperatures, .network], "Old cards become tiles in their old order, pairs once")
        precondition(handMade.ringMetrics == [.cpu, .gpu, .memory])
        let oldGaming = try JSONDecoder().decode(DashboardConfiguration.self, from: Data(#"{"metricOrder":["fps","gpuLoad","vram","cpuLoad","gpuPower","cpuPower","gpuTemperature","cpuTemperature"],"visibleMetrics":["fps","gpuLoad","vram","cpuLoad","gpuPower","cpuPower","gpuTemperature","cpuTemperature"],"activityFocus":"gaming"}"#.utf8))
        precondition(oldGaming.showsSameReadings(as: .gaming), "A saved preset becomes the same preset's rings and tiles")
        var picked = DashboardConfiguration.balanced
        picked.setRing(2, to: .storage)
        picked.setRing(0, to: .gpu)
        precondition(picked.ringMetrics == [.gpu, .cpu, .storage], "Choosing a ring that is shown elsewhere swaps them")
        picked.setTileVisible(.fans, true)
        picked.setTileVisible(.network, false)
        picked.tileOrder.swapAt(0, 1)
        let pickedBack = try JSONDecoder().decode(DashboardConfiguration.self, from: try JSONEncoder().encode(picked))
        precondition(pickedBack == picked && pickedBack.orderedVisibleTiles == [.powerDraw, .temperatures, .storage, .fans], "Rings and tiles round trip")
        let junk = try JSONDecoder().decode(DashboardConfiguration.self, from: Data(#"{"ringMetrics":["gpu","gpu","future"],"visibleTiles":["fans","future"]}"#.utf8))
        precondition(junk.ringMetrics.count == 3 && Set(junk.ringMetrics).count == 3 && junk.ringMetrics.first == .gpu && junk.visibleTiles == [.fans])
        // Any three rings out of usage, temperatures, power, frame rate, clock and fans.
        var power = DashboardConfiguration.balanced
        power.setRing(0, to: .gpuPower)
        power.setRing(1, to: .fps)
        power.setRing(2, to: .cpuTemperature)
        let powerBack = try JSONDecoder().decode(DashboardConfiguration.self, from: try JSONEncoder().encode(power))
        precondition(powerBack.ringMetrics == [.gpuPower, .fps, .cpuTemperature], "New ring readings round trip")
        precondition(PCRingMetric.Category.allCases.flatMap(\.metrics).count == PCRingMetric.allCases.count, "Every ring reading sits in one picker group")
        precondition(PCRingMetric.allCases.filter(\.isNeutral).allSatisfy { $0.peakFloor != nil || $0 == .gpuFan })
        precondition(Set(PCReadingTile.defaultOrder) == Set(PCReadingTile.allCases) && PCReadingTile.defaultOrder.count == PCReadingTile.allCases.count,
                     "Every tile is in the default order once")
        let savedOrder = try JSONDecoder().decode(DashboardConfiguration.self,
                                                  from: Data(#"{"ringMetrics":["cpu","gpu","memory"],"tileOrder":["network","temperatures"],"visibleTiles":["network"]}"#.utf8))
        precondition(Array(savedOrder.tileOrder.suffix(7)) == [.load, .memory, .cpuTemperature, .gpuTemperature, .cpuPower, .gpuPower, .fps]
                     && savedOrder.tileOrder.prefix(2) == [.network, .temperatures] && savedOrder.visibleTiles == [.network],
                     "New tiles go under a saved order, hidden")

        // Peaks: what a full ring of watts, frames, clock or CPU fan stands for.
        var peaks = PCReadingPeaks()
        precondition(peaks.fullScale(for: .gpuPower) == 100 && peaks.fullScale(for: .cpu) == nil && peaks.fullScale(for: .gpuTemperature) == nil)
        precondition(peaks.record([.gpuPower: 80, .cpu: 50]) && peaks.highest(.cpu) == nil && peaks.fullScale(for: .gpuPower) == 100,
                     "Below the floor the ring still fills against the floor; percentages keep no peak")
        precondition(peaks.record([.gpuPower: 320, .fps: 144]) && peaks.fullScale(for: .gpuPower) == 320 && peaks.fullScale(for: .fps) == 144)
        precondition(!peaks.record([.gpuPower: 200]) && !peaks.record([.gpuPower: 65_535]) && !peaks.record([.fps: .nan]) && peaks.highest(.gpuPower) == 320,
                     "Lower readings and sensor glitches leave the peak")
        let peaksBack = try JSONDecoder().decode(PCReadingPeaks.self, from: try JSONEncoder().encode(peaks))
        precondition(peaksBack == peaks, "Peaks round trip")
        print("PASS: dashboard presets, order/visibility/layout round trip, unknown metric migration, empty selection, legacy defaults, PC tab rings and tiles with migration, new ring readings and tiles, reading peaks")
    }
}
