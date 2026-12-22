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

        // Sensors from HWiNFO as rings and tiles, and one colour per ring.
        for metric in PCRingMetric.allCases { precondition(PCRingMetric(rawValue: metric.rawValue) == metric && !metric.rawValue.isEmpty) }
        for tile in PCReadingTile.allCases { precondition(PCReadingTile(rawValue: tile.rawValue) == tile && !tile.rawValue.isEmpty) }
        precondition(PCRingMetric(rawValue: "sensor:") == nil && PCRingMetric(rawValue: "future") == nil && PCRingMetric(rawValue: "sensor:f0:0:1") == .sensor("f0:0:1"))
        let plain = String(decoding: try JSONEncoder().encode(DashboardConfiguration.balanced), as: UTF8.self)
        precondition(PCRingColor.cleaned("#5ce08a") == "5CE08A" && PCRingColor.cleaned("5CE08") == nil && PCRingColor.cleaned("") == nil)
        precondition(!plain.contains("ringColors") && !plain.contains("pinnedSensors"), "Nothing new in an untouched layout")
        let hotSpot = PCSensorPin(id: "50000001:0:1f", label: "GPU Hot Spot Temperature", sensor: "GPU [#0]", type: "temperature", unit: "°C")
        let vcore = PCSensorPin(id: "70000000:0:2e", label: "Vcore", sensor: "Board", type: "voltage", unit: "V")
        var named = hotSpot
        named.name = "My own temperature"
        let gpuPower = PCSensorPin(id: "p", label: "GPU Power", sensor: "GPU [#0]", type: "power", unit: "W")
        precondition([hotSpot, vcore, named, gpuPower].map(\.ringTitle) == ["GPU Hot Spot", "Vcore", "My own temperature", "GPU Power"], "A ring drops only a word its unit repeats")
        var sensors = DashboardConfiguration.balanced
        sensors.ringColors = PCRingColor.distinct
        sensors.setRing(1, to: hotSpot)
        sensors.addTile(vcore)
        sensors.addTile(hotSpot)
        precondition(sensors.orderedVisibleTiles == [.temperatures, .powerDraw, .storage, .network, .sensor(vcore.id), .sensor(hotSpot.id)], "New sensor tiles end the grid")
        precondition(sensors.shownSensorIDs == [hotSpot.id, vcore.id], "Each shown sensor is asked for once")
        sensors.rename(sensor: hotSpot.id, to: "  Hot spot ")
        precondition(sensors.title(PCRingMetric.sensor(hotSpot.id)) == "Hot spot" && sensors.title(PCReadingTile.sensor(vcore.id)) == "Vcore" && sensors.title(PCRingMetric.fps) == "FPS")
        let sensorsBack = try JSONDecoder().decode(DashboardConfiguration.self, from: try JSONEncoder().encode(sensors))
        precondition(sensorsBack == sensors && sensorsBack.ringColors == PCRingColor.distinct && sensorsBack.pinnedSensors.count == 2, "Sensors and colours round trip")
        sensors.setRing(0, to: .sensor(hotSpot.id))
        precondition(sensors.ringMetrics == [.sensor(hotSpot.id), .cpu, .memory] && sensors.ringColors == [PCRingColor.purple.rawValue, PCRingColor.cyan.rawValue, PCRingColor.green.rawValue],
                     "A ring takes its colour along when two swap")
        sensors.removeTile(.sensor(hotSpot.id))
        precondition(sensors.pinnedSensors.count == 2, "The ring still needs the sensor")
        sensors.removeTile(.sensor(vcore.id))
        precondition(sensors.pinnedSensors.map(\.id) == [hotSpot.id] && !sensors.tileOrder.contains(.sensor(vcore.id)))
        let gamingWithSensors = sensorsBack.applying(preset: .gaming)
        precondition(gamingWithSensors.showsSameReadings(as: .gaming) && gamingWithSensors.ringColors == PCRingColor.distinct
                     && gamingWithSensors.tileOrder.suffix(2).allSatisfy { $0.sensorID != nil } && gamingWithSensors.pinnedSensors.count == 2, "A preset keeps colours and sensors")
        let orphan = try JSONDecoder().decode(DashboardConfiguration.self, from: Data(#"{"ringMetrics":["sensor:1:0:1","fps"],"visibleTiles":["sensor:1:0:1","fans"],"ringColors":["ff0000","nope"]}"#.utf8))
        precondition(orphan.ringMetrics == [.fps, .cpu, .gpu] && orphan.visibleTiles == [.fans] && orphan.ringColors == ["FF0000", nil, nil], "A sensor without its details is dropped")
        precondition(hotSpot.fraction(85, highest: nil) == 0.85 && vcore.fraction(1.2, highest: nil) == nil && vcore.fraction(1.2, highest: 2.4) == 0.5
                     && vcore.fraction(nil, highest: 2) == nil && hotSpot.fraction(-5, highest: nil) == 0 && !hotSpot.isNeutral && vcore.isNeutral)
        var sensorPeaks = PCReadingPeaks()
        precondition(sensorPeaks.record(sensor: vcore.id, 1.2) && !sensorPeaks.record(sensor: vcore.id, 1.1) && !sensorPeaks.record(sensor: vcore.id, .infinity)
                     && sensorPeaks.highest(sensor: vcore.id) == 1.2 && sensorPeaks.highest(sensor: hotSpot.id) == nil)
        print("PASS: dashboard presets, order/visibility/layout round trip, unknown metric migration, empty selection, legacy defaults, PC tab rings and tiles with migration, new ring readings and tiles, reading peaks, HWiNFO sensors, ring colours")
    }
}
