import Combine
import SwiftUI

// Sensor source and "All sensors" (Settings › PC › Sensors & FPS). The PC side is `orbit_hwinfo.py` in PC Companion
// 4.7.0 and later (features `sensors` and `hwinfo`): GET /api/sensors, GET and PUT /api/sensors/source. HWiNFO is an
// optional source the PC reads through HWiNFO's shared memory; an older PC Companion answers 404, which the screens
// show as "update the PC Companion". Both routes need the encrypted connection.
// The sensors a layout pins to the PC tab come through the small `GET /api/sensors/readings?ids=` (4.8.0, feature
// `sensorReadings`); an older PC Companion sends its full list instead.

// MARK: - Models

/// The setting. Raw values are the PC's API names.
enum OrbitSensorSource: String, CaseIterable, Identifiable, Sendable {
    case auto, hwinfo, builtin

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "Automatic"
        case .hwinfo: "HWiNFO"
        case .builtin: "Standard"
        }
    }

    var subtitle: String {
        switch self {
        case .auto: "HWiNFO when it is sharing sensors, otherwise the usual sources"
        case .hwinfo: "Only HWiNFO. Readings stop when it isn't sharing"
        case .builtin: "MSI Afterburner, LibreHardwareMonitor and system sensors"
        }
    }

    var symbol: String {
        switch self {
        case .auto: "wand.and.stars"
        case .hwinfo: "waveform.path.ecg"
        case .builtin: "sensor"
        }
    }
}

/// What the PC says about HWiNFO right now.
struct OrbitHWiNFOState: Decodable, Sendable {
    var available: Bool
    /// live, notRunning, inactive, stale, error or unavailable.
    var state: String
    var message: String
    var help: String?
    var pollAgeSeconds: Double?
    var sensorCount: Int
    var readingCount: Int
}

/// `GET /api/sensors/source` (and the answer to a change).
struct OrbitSensorSourceStatus: Decodable, Sendable {
    var setting: String
    /// hwinfo, builtin, or none (HWiNFO only was chosen and it isn't sharing).
    var active: String
    var activeName: String?
    var hwinfo: OrbitHWiNFOState

    var choice: OrbitSensorSource { OrbitSensorSource(rawValue: setting) ?? .auto }
    var usesHWiNFO: Bool { active == "hwinfo" }

    /// One line for the footer under the three choices.
    var summary: String {
        switch active {
        case "hwinfo": "Using HWiNFO: \(hwinfo.readingCount) readings from \(hwinfo.sensorCount) sensors."
        case "none": hwinfo.message
        default:
            choice == .builtin ? "Using \(activeName ?? "the usual sensor sources")."
                : "\(hwinfo.message) Using \(activeName ?? "the usual sensor sources") for now."
        }
    }
}

struct OrbitSensorReading: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var label: String
    var type: String
    var unit: String
    var value: Double?
    /// Lowest, highest and average since HWiNFO started (or was reset).
    var min: Double?
    var max: Double?
    var avg: Double?

    /// "58.0 °C", "1450 RPM", "1.215 V": decimals fit the kind of reading.
    var formatted: String {
        guard let value, value.isFinite else { return "—" }
        let decimals: Int
        switch type {
        case "fan", "clock": decimals = 0
        case "voltage", "current": decimals = 3
        default: decimals = abs(value) >= 1000 ? 0 : 1
        }
        let number = String(format: "%.\(decimals)f", value)
        if unit.isEmpty { return number }
        return unit == "%" ? "\(number)%" : "\(number) \(unit)"
    }
}

struct OrbitSensorGroup: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    /// cpu, gpu, drive, network, memory or other.
    var kind: String
    var readings: [OrbitSensorReading]

    var symbol: String {
        switch kind {
        case "cpu": "cpu"
        case "gpu": "square.stack.3d.up"
        case "drive": "internaldrive"
        case "network": "network"
        case "memory": "memorychip"
        default: "sensor"
        }
    }
}

/// `GET /api/sensors`: the source status and every HWiNFO sensor, grouped.
struct OrbitSensorsSnapshot: Decodable, Sendable {
    var source: OrbitSensorSourceStatus
    var groups: [OrbitSensorGroup]
}

/// `GET /api/sensors/readings?ids=…`: only the sensors asked for.
struct OrbitSensorReadingsReply: Decodable, Sendable {
    /// HWiNFO is sharing its sensors right now.
    var available: Bool
    var readings: [OrbitSensorReading]
}

private struct OrbitSensorSourceBody: Encodable { let source: String }

extension OrbitSensorsSnapshot {
    private static func reading(_ id: String, _ label: String, _ type: String, _ unit: String, _ value: Double) -> OrbitSensorReading {
        OrbitSensorReading(id: id, label: label, type: type, unit: unit, value: value, min: value * 0.72, max: value * 1.12, avg: value * 0.94)
    }

    /// Demo mode's sample sensors: clearly sample values, never read from a PC.
    static let demo = OrbitSensorsSnapshot(
        source: OrbitSensorSourceStatus(
            setting: "auto", active: "hwinfo", activeName: "HWiNFO",
            hwinfo: OrbitHWiNFOState(available: true, state: "live", message: "HWiNFO is sharing its sensors.", help: nil,
                                     pollAgeSeconds: 1, sensorCount: 4, readingCount: 14)),
        groups: [
            OrbitSensorGroup(id: "d1", name: "CPU [#0]: Intel Core i7-13700K", kind: "cpu", readings: [
                reading("d1.1", "CPU Package", "temperature", "°C", 58),
                reading("d1.2", "CPU Package Power", "power", "W", 95.5),
                reading("d1.3", "Core 0 Clock", "clock", "MHz", 5400),
                reading("d1.4", "Total CPU Usage", "usage", "%", 12.5)]),
            OrbitSensorGroup(id: "d2", name: "GPU [#0]: NVIDIA GeForce RTX 4080", kind: "gpu", readings: [
                reading("d2.1", "GPU Temperature", "temperature", "°C", 66),
                reading("d2.2", "GPU Hot Spot Temperature", "temperature", "°C", 78),
                reading("d2.3", "GPU Power", "power", "W", 301.5),
                reading("d2.4", "GPU Core Load", "usage", "%", 97),
                reading("d2.5", "GPU Memory Allocated", "other", "MB", 8192)]),
            OrbitSensorGroup(id: "d3", name: "ASUS ROG STRIX Z790-E", kind: "other", readings: [
                reading("d3.1", "Motherboard", "temperature", "°C", 36),
                reading("d3.2", "CPU", "fan", "RPM", 1450),
                reading("d3.3", "Vcore", "voltage", "V", 1.215),
                reading("d3.4", "+12V", "voltage", "V", 12.096)]),
            OrbitSensorGroup(id: "d4", name: "Drive: Samsung SSD 980 PRO 1TB", kind: "drive", readings: [
                reading("d4.1", "Drive Temperature", "temperature", "°C", 41)])
        ])
}

// MARK: - Requests

enum OrbitSensorsAPI {
    static let sensorsPath = "/api/sensors"
    static let sourcePath = "/api/sensors/source"
    static let readingsPath = "/api/sensors/readings"

    /// nil: the PC Companion predates sensor sources (404).
    static func sensors(_ client: OrbitAPIClient) async throws -> OrbitSensorsSnapshot? {
        do {
            let reply: OrbitSensorsSnapshot = try await client.get(sensorsPath)
            return reply
        } catch let error as OrbitError where error.statusCode == 404 { return nil }
    }

    /// Only these sensors. nil: the PC Companion has no such route (before 4.8.0).
    static func readings(_ client: OrbitAPIClient, ids: [String]) async throws -> OrbitSensorReadingsReply? {
        do {
            let reply: OrbitSensorReadingsReply = try await client.get(readingsPath, query: [URLQueryItem(name: "ids", value: ids.joined(separator: ","))])
            return reply
        } catch let error as OrbitError where error.statusCode == 404 { return nil }
    }

    static func sourceStatus(_ client: OrbitAPIClient) async throws -> OrbitSensorSourceStatus? {
        do {
            let reply: OrbitSensorSourceStatus = try await client.get(sourcePath)
            return reply
        } catch let error as OrbitError where error.statusCode == 404 { return nil }
    }

    static func setSource(_ client: OrbitAPIClient, _ source: OrbitSensorSource) async throws -> OrbitSensorSourceStatus {
        try await client.send(sourcePath, method: "PUT", body: OrbitSensorSourceBody(source: source.rawValue))
    }
}

// MARK: - Screen state

/// Sensor source and sensors for one PC at a time. `reset()` (another PC, the screen closing) makes answers to
/// requests still running land nowhere.
@MainActor
final class OrbitSensorsController: ObservableObject {
    @Published private(set) var status: OrbitSensorSourceStatus?
    @Published private(set) var groups: [OrbitSensorGroup] = []
    /// The PC Companion predates sensor sources.
    @Published private(set) var olderAgent = false
    @Published private(set) var isLoading = false
    @Published private(set) var saving: OrbitSensorSource?
    @Published private(set) var error: String?
    private var lifetime = 0

    /// The small answer: the setting and whether HWiNFO is live (Settings polls this).
    func refreshStatus(_ makeClient: () throws -> OrbitAPIClient) async {
        guard !isLoading, saving == nil else { return }
        let current = lifetime
        isLoading = true
        defer { if current == lifetime { isLoading = false } }
        do {
            let reply = try await OrbitSensorsAPI.sourceStatus(try makeClient())
            guard current == lifetime else { return }
            olderAgent = reply == nil
            status = reply
            error = nil
        } catch {
            guard current == lifetime else { return }
            self.error = error.localizedDescription
        }
    }

    /// The full answer with every sensor (the All sensors screen polls this).
    func refreshSensors(_ makeClient: () throws -> OrbitAPIClient) async {
        guard !isLoading else { return }
        let current = lifetime
        isLoading = true
        defer { if current == lifetime { isLoading = false } }
        do {
            let reply = try await OrbitSensorsAPI.sensors(try makeClient())
            guard current == lifetime else { return }
            olderAgent = reply == nil
            status = reply?.source
            groups = reply?.groups ?? []
            error = nil
        } catch {
            guard current == lifetime else { return }
            self.error = error.localizedDescription
        }
    }

    func choose(_ source: OrbitSensorSource, _ makeClient: () throws -> OrbitAPIClient) async {
        guard saving == nil, status?.choice != source else { return }
        let current = lifetime
        let client: OrbitAPIClient
        do { client = try makeClient() } catch { self.error = error.localizedDescription; return }
        saving = source
        error = nil
        defer { if current == lifetime { saving = nil } }
        do {
            let reply = try await OrbitSensorsAPI.setSource(client, source)
            guard current == lifetime else { return }
            status = reply
        } catch {
            guard current == lifetime else { return }
            self.error = error.localizedDescription
        }
    }

    func showDemo() {
        if status == nil { status = OrbitSensorsSnapshot.demo.source }
        if groups.isEmpty { groups = OrbitSensorsSnapshot.demo.groups }
        olderAgent = false
    }

    func chooseDemo(_ source: OrbitSensorSource) {
        guard var demo = status else { return }
        demo.setting = source.rawValue
        demo.active = source == .builtin ? "builtin" : "hwinfo"
        demo.activeName = source == .builtin ? "MSI Afterburner" : "HWiNFO"
        status = demo
    }

    func reset() {
        lifetime += 1
        status = nil; groups = []; olderAgent = false; isLoading = false; saving = nil; error = nil
    }
}

// MARK: - Sensor source (inside Sensors & FPS)

/// The sensor source choice and the way into All sensors, as sections of `MonitoringSourcesView`'s list.
struct SensorSourceSection: View {
    @ObservedObject var vm: OrbitViewModel
    @StateObject private var model = OrbitSensorsController()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.orbitPalette) private var palette
    @State private var showsAllSensors = false
    @State private var showsHWiNFOHelp = false

    private var canUsePC: Bool { !vm.isDemoMode && vm.metrics.isOnline }

    var body: some View {
        Group {
            if model.olderAgent {
                Section {
                    OrbitEmptyState(icon: "arrow.down.circle", title: "Update the PC Companion",
                                    message: "Choosing the sensor source and seeing all sensors needs PC Companion 4.7.0 or later on the PC.")
                }
                .orbitRow()
            } else if let status = model.status {
                Section {
                    ForEach(OrbitSensorSource.allCases) { source in choiceRow(source, status: status) }
                } header: {
                    PCSubpageHeader("Sensor source")
                } footer: {
                    Text(model.error ?? status.summary)
                }
                .orbitRow()

                Section {
                    Button { showsAllSensors = true } label: {
                        OrbitListRow("All sensors", systemImage: "list.bullet.rectangle",
                                     value: status.hwinfo.available ? "\(status.hwinfo.readingCount)" : nil,
                                     numericValue: true, glyphStyle: .settings)
                    }
                    .orbitSettingsRow()
                    Button { showsHWiNFOHelp = true } label: {
                        OrbitListRow("Set up HWiNFO", systemImage: "questionmark.circle", glyphStyle: .settings)
                    }
                    .orbitSettingsRow()
                }
                .orbitRow()
            } else if let error = model.error {
                Section { PCSubpageMessage(text: error, kind: .error) }
                    .orbitRow()
            } else if !canUsePC && !vm.isDemoMode {
                Section {
                    Button { showsHWiNFOHelp = true } label: {
                        OrbitListRow("Set up HWiNFO", systemImage: "questionmark.circle", glyphStyle: .settings)
                    }
                    .orbitSettingsRow()
                } header: {
                    PCSubpageHeader("Sensor source")
                } footer: {
                    Text("Connect to your PC to choose a sensor source or view live sensors.")
                }
                .orbitRow()
            } else {
                // Loading (demo, or a PC that's online). This row must exist: inside a List an empty Group renders
                // nothing, so the `.task` below would never start and the status would never load.
                Section {
                    HStack(spacing: OrbitSpacing.s) {
                        ProgressView().controlSize(.small)
                        Text("Checking sensor sources…")
                            .font(.orbitSubhead)
                            .foregroundStyle(palette.text2)
                    }
                } header: {
                    PCSubpageHeader("Sensor source")
                }
                .orbitRow()
            }
        }
        .navigationDestination(isPresented: $showsAllSensors) { AllSensorsView(vm: vm) }
        .navigationDestination(isPresented: $showsHWiNFOHelp) { HWiNFOHelpView() }
        // Another PC or demo mode turning on or off starts over. The setting changes rarely and HWiNFO's
        // state only when a program starts or stops: a slow poll keeps it honest.
        .task(id: "\(vm.connectionID)|\(vm.isDemoMode)") {
            model.reset()
            while !Task.isCancelled {
                if vm.isDemoMode { model.showDemo() }
                else if scenePhase == .active, vm.metrics.isOnline { await model.refreshStatus(vm.companionClient) }
                do { try await Task.sleep(for: .seconds(8)) } catch { break }
            }
        }
    }

    private func choiceRow(_ source: OrbitSensorSource, status: OrbitSensorSourceStatus) -> some View {
        let selected = status.choice == source
        return Button {
            OrbitHaptics.selection()
            if vm.isDemoMode { model.chooseDemo(source); return }
            Task { await model.choose(source, vm.companionClient) }
        } label: {
            OrbitListRow(source.title, systemImage: source.symbol, subtitle: source.subtitle,
                         showsChevron: false, glyphStyle: .settings) {
                if model.saving == source {
                    ProgressView().controlSize(.small)
                } else if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.accentText)
                        .accessibilityHidden(true)
                }
            }
        }
        .orbitSettingsRow()
        .disabled(model.saving != nil || (!canUsePC && !vm.isDemoMode))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(source.subtitle)
    }
}

// MARK: - All sensors

/// Every sensor HWiNFO shares, grouped as HWiNFO groups them, with live values. Tapping one adds it to the PC tab.
struct AllSensorsView: View {
    @ObservedObject var vm: OrbitViewModel
    /// The layout a tap changes: the readings editor's draft, else the one in use.
    var layout: Binding<DashboardConfiguration>? = nil
    @StateObject private var model = OrbitSensorsController()
    @Environment(\.scenePhase) private var scenePhase
    @State private var search = ""

    private var canUsePC: Bool { !vm.isDemoMode && vm.metrics.isOnline }

    private var target: Binding<DashboardConfiguration> {
        layout ?? Binding(get: { vm.dashboardConfiguration }, set: { vm.dashboardConfiguration = $0 })
    }

    private var visibleGroups: [OrbitSensorGroup] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.groups }
        return model.groups.compactMap { group in
            if group.name.localizedCaseInsensitiveContains(query) { return group }
            let matches = group.readings.filter { $0.label.localizedCaseInsensitiveContains(query) }
            return matches.isEmpty ? nil : OrbitSensorGroup(id: group.id, name: group.name, kind: group.kind, readings: matches)
        }
    }

    var body: some View {
        List {
            if vm.isDemoMode {
                Section { PCSubpageMessage(text: "Demo · sample sensors. Connect your PC to see its own.") }
                    .orbitRow()
            }
            if model.olderAgent {
                Section {
                    OrbitEmptyState(icon: "arrow.down.circle", title: "Update the PC Companion",
                                    message: "All sensors needs PC Companion 4.7.0 or later on the PC.")
                }
                .orbitRow()
            } else if let status = model.status, !status.hwinfo.available {
                Section {
                    OrbitEmptyState(icon: "waveform.path.ecg", title: "HWiNFO isn't sharing",
                                    message: [status.hwinfo.message, status.hwinfo.help].compactMap { $0 }.joined(separator: " "))
                }
                .orbitRow()
            } else if let error = model.error {
                Section { PCSubpageMessage(text: error, kind: .error) }
                    .orbitRow()
            } else if !canUsePC && !vm.isDemoMode && model.groups.isEmpty {
                Section {
                    OrbitEmptyState(icon: "desktopcomputer.trianglebadge.exclamationmark", title: "PC offline",
                                    message: "Connect to your PC to view live sensors.")
                }
                .orbitRow()
            } else if model.status == nil && model.groups.isEmpty && canUsePC {
                Section {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
                .orbitRow()
            }

            if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && visibleGroups.isEmpty && !model.groups.isEmpty {
                Section {
                    OrbitEmptyState(icon: "magnifyingglass", title: "No matching sensors",
                                    message: "No sensor matches \"\(search)\".")
                }
                .orbitRow()
            }

            if !visibleGroups.isEmpty {
                Section { PCSubpageMessage(text: "Tap a sensor to show it on the PC tab, as a tile or in one of the three rings.") }
                    .orbitRow()
            }

            ForEach(visibleGroups) { group in
                Section {
                    ForEach(group.readings) { reading in
                        SensorPinRow(reading: reading, group: group, layout: target)
                            .listRowInsets(EdgeInsets())
                    }
                } header: {
                    PCSubpageHeader(group.name)
                }
                .orbitRow()
            }
        }
        .pcSubpageList(title: "All sensors")
        .searchable(text: $search, prompt: "Search sensors")
        .refreshable { if canUsePC { await model.refreshSensors(vm.companionClient) } }
        // HWiNFO polls every second or two; a two second refresh keeps the values live without hammering the PC.
        .task(id: "\(vm.connectionID)|\(vm.isDemoMode)") {
            model.reset()
            while !Task.isCancelled {
                if vm.isDemoMode { model.showDemo() }
                else if scenePhase == .active, vm.metrics.isOnline { await model.refreshSensors(vm.companionClient) }
                do { try await Task.sleep(for: .seconds(2)) } catch { break }
            }
        }
    }
}

// MARK: - Help

/// How to turn on HWiNFO's shared memory, and what the free version does.
struct HWiNFOHelpView: View {
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        List {
            Section {
                step(1, "Install HWiNFO64 on the PC (hwinfo.com) and start it. Sensors-only mode is fine.")
                step(2, "In HWiNFO, open Settings and turn on Shared Memory Support. It is off until you do.")
                step(3, "Keep HWiNFO running. Orbit then shows its sensors, and Automatic uses them.")
            } header: {
                PCSubpageHeader("Turn on HWiNFO")
            }
            .orbitRow()

            Section {
                PCSubpageMessage(text: "The free version of HWiNFO switches shared memory off after about 12 hours. Orbit tells you when that happens and, in Automatic, goes back to the usual sources. To continue, turn Shared Memory Support off and on again, restart HWiNFO, or use HWiNFO Pro.")
            } header: {
                PCSubpageHeader("Free version limit")
            }
            .orbitRow()
        }
        .pcSubpageList(title: "Set up HWiNFO")
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.orbitFootnote.weight(.semibold))
                .foregroundStyle(palette.text1)
                .frame(width: 24, height: 24)
                .background(palette.surface3, in: Circle())
                .accessibilityHidden(true)
            Text(text)
                .font(.orbitBody)
                .foregroundStyle(palette.text1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number): \(text)")
    }
}
