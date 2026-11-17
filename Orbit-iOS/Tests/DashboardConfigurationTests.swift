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
        print("PASS: dashboard presets, order/visibility/layout round trip, unknown metric migration, empty selection, legacy defaults, PC tab rings and tiles with migration")
    }
}
