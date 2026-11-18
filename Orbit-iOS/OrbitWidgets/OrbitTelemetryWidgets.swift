import AppIntents
import Foundation
import SwiftUI
import WidgetKit
import Security
import CryptoKit

/// The PC chosen in a telemetry widget's configuration. Saved widget configurations refer to this
/// entity type by name, so it keeps its name and its identifiers (the PC profile id) instead of being
/// replaced by the shared `OrbitPCEntity` that Shortcuts actions use; renaming it would reset every
/// configured widget to the default PC. The lookups are shared with `OrbitPCEntity`.
struct OrbitWidgetPC: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Paired PC")
    static var defaultQuery = OrbitWidgetPCQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}
struct OrbitWidgetPCQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [OrbitWidgetPC] {
        OrbitPCEntity.all().filter { identifiers.contains($0.id) }.map(OrbitWidgetPC.init)
    }
    func suggestedEntities() async throws -> [OrbitWidgetPC] {
        OrbitPCEntity.all().map(OrbitWidgetPC.init)
    }
    func defaultResult() async -> OrbitWidgetPC? {
        OrbitPCEntity.defaultPC().map(OrbitWidgetPC.init)
    }
}
extension OrbitWidgetPC {
    init(_ pc: OrbitPCEntity) { self.init(id: pc.id, name: pc.name) }
}
extension OrbitPCEntity {
    /// The same PC as a Shortcuts action parameter, for buttons in a configured widget.
    init(_ pc: OrbitWidgetPC) { self.init(id: pc.id, name: pc.name) }
}

/// Configuration intent for multi-metric panel widgets (Overview, Gaming, Power, Thermal, Cooling, Storage, Network).
/// Does not ask for a single metric because panel widgets display their full metric group automatically.
struct OrbitPanelWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Widget Appearance & PC"
    static var description = IntentDescription("Choose a paired PC and visual theme.")
    @Parameter(title: "PC") var pc: OrbitWidgetPC?
    @Parameter(title: "Theme", default: .noir) var theme: OrbitWidgetTheme
    @Parameter(title: "Use one accent colour", default: false) var monochrome: Bool
    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$pc)") { \.$theme; \.$monochrome }
    }
}

/// Configuration intent for the single-metric widget where the user picks one specific metric to watch.
struct OrbitPCWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Choose PC & Metric"
    static var description = IntentDescription("Choose a paired PC and the specific hardware metric to display.")
    @Parameter(title: "PC") var pc: OrbitWidgetPC?
    @Parameter(title: "Metric", default: .cpuUsage) var metric: OrbitWidgetMetric
    @Parameter(title: "Theme", default: .noir) var theme: OrbitWidgetTheme
    @Parameter(title: "Use one accent colour", default: false) var monochrome: Bool
    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$pc) · \(\.$metric)") { \.$theme; \.$monochrome }
    }
}

enum OrbitWidgetTheme: String, AppEnum {
    case noir, ocean, aurora, violet, ember, graphite, signal
    case cyberpunk, solarGold, crimson, matrix, arctic, sakura, titanium, deepField
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Theme")
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .noir: "Same as app", .ocean: "Ocean", .aurora: "Aurora", .violet: "Violet", .ember: "Ember", .graphite: "Graphite",
        .signal: "Signal",
        .cyberpunk: "Cyberpunk (Pro)", .solarGold: "Solar Gold (Pro)", .crimson: "Crimson (Pro)",
        .matrix: "Matrix (Pro)", .arctic: "Arctic (Pro)", .sakura: "Sakura (Pro)",
        .titanium: "Titanium (Pro)", .deepField: "Deep Field (Pro)"
    ]
    /// The theme the widget draws with: "Orbit" (the default, `noir`) follows the app's theme; any other choice
    /// pins this widget to that accent. Shared/OrbitDesignSystem.swift has the accent table.
    var paletteTheme: String? { self == .noir ? nil : rawValue }
    var accent: Color { OrbitThemeAccent.forTheme(rawValue).darkColor }
}

enum OrbitWidgetMetric: String, AppEnum {
    case cpuUsage, gpuUsage, ramUsage, vramUsage, vramUsed, cpuPower, gpuPower
    case cpuTemperature, gpuTemperature, cpuClock, cpuFan, gpuFan, coolantTemperature
    case diskRead, diskWrite, networkDownload, networkUpload, fps

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Metric")
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .cpuUsage: "CPU load", .gpuUsage: "GPU load", .ramUsage: "RAM usage",
        .vramUsage: "VRAM usage", .vramUsed: "VRAM used", .cpuPower: "CPU power",
        .gpuPower: "GPU power", .cpuTemperature: "CPU temperature", .gpuTemperature: "GPU temperature",
        .cpuClock: "Reported CPU clock", .cpuFan: "CPU fan", .gpuFan: "GPU fan", .coolantTemperature: "Coolant temperature",
        .diskRead: "Disk read", .diskWrite: "Disk write", .networkDownload: "Network download",
        .networkUpload: "Network upload", .fps: "Game FPS"
    ]
    var title: String {
        switch self {
        case .cpuUsage: "CPU"
        case .gpuUsage: "GPU"
        case .ramUsage: "RAM"
        case .vramUsage, .vramUsed: "VRAM"
        case .cpuPower: "CPU power"
        case .gpuPower: "GPU power"
        case .cpuTemperature: "CPU temperature"
        case .gpuTemperature: "GPU temperature"
        case .cpuClock: "Reported clock"
        case .cpuFan: "CPU fan"
        case .gpuFan: "GPU fan"
        case .coolantTemperature: "Coolant"
        case .diskRead: "Disk read"
        case .diskWrite: "Disk write"
        case .networkDownload: "Download"
        case .networkUpload: "Upload"
        case .fps: "Game FPS"
        }
    }
    var shortTitle: String {
        switch self {
        case .cpuTemperature: "CPU Temp"
        case .gpuTemperature: "GPU Temp"
        case .coolantTemperature: "Coolant"
        case .cpuPower: "CPU Power"
        case .gpuPower: "GPU Power"
        case .cpuClock: "Clock"
        case .networkDownload: "Down"
        case .networkUpload: "Up"
        default: title
        }
    }
    var symbol: String {
        switch self {
        case .cpuUsage, .cpuClock: "cpu"
        case .gpuUsage, .vramUsage, .vramUsed: "rectangle.3.group"
        case .ramUsage: "memorychip"
        case .cpuPower, .gpuPower: "bolt.fill"
        case .cpuTemperature, .gpuTemperature: "thermometer.medium"
        case .cpuFan, .gpuFan: "fanblades"
        case .coolantTemperature: "drop.fill"
        case .diskRead, .diskWrite: "internaldrive"
        case .networkDownload, .networkUpload: "arrow.up.arrow.down"
        case .fps: "gamecontroller.fill"
        }
    }
}

private struct OrbitWidgetSnapshot: Decodable {
    var pcName: String?
    var timestamp: Double?
    var telemetryAvailable: Bool?
    var cpuUsage: Double?
    var gpuUsage: Double?
    var ramUsage: Double?
    var cpuTemp: Double?
    var gpuTemp: Double?
    var vramUsed: Double?
    var vramTotal: Double?
    var cpuPower: Double?
    var gpuPower: Double?
    var cpuClock: Double?
    var cpuFan: Double?
    var gpuFan: Double?
    var coolantTemp: Double?
    var diskRead: Double?
    var diskWrite: Double?
    var networkDownload: Double?
    var networkUpload: Double?
    var fps: Double?
    var gameName: String?

    enum CodingKeys: String, CodingKey {
        case pcName = "pc_name", timestamp, telemetryAvailable = "telemetry_available"
        case cpuUsage = "cpu_usage", gpuUsage = "gpu_usage", ramUsage = "ram_usage"
        case cpuTemp = "cpu_temp", gpuTemp = "gpu_temp", vramUsed = "vram_used", vramTotal = "vram_total"
        case cpuPower = "cpu_power", gpuPower = "gpu_power", cpuClock = "cpu_clock"
        case cpuFan = "cpu_fan", gpuFan = "gpu_fan", coolantTemp = "coolant_temp"
        case diskRead = "disk_read", diskWrite = "disk_write"
        case networkDownload = "network_download", networkUpload = "network_upload"
        case fps, gameName = "game_name"
    }

    /// What the widget gallery and placeholders show.
    static var sample: OrbitWidgetSnapshot {
        OrbitWidgetSnapshot(
            pcName: "Gaming PC", timestamp: Date().timeIntervalSince1970, telemetryAvailable: true,
            cpuUsage: 34, gpuUsage: 71, ramUsage: 58, cpuTemp: 62, gpuTemp: 68, vramUsed: 9.4, vramTotal: 16,
            cpuPower: 78, gpuPower: 286, cpuClock: 4850, cpuFan: 1180, gpuFan: 54, coolantTemp: 33,
            diskRead: 182.4, diskWrite: 46.1, networkDownload: 38.2, networkUpload: 4.6, fps: 144, gameName: "Cyberpunk 2077"
        )
    }

    var measuredAt: Date? {
        guard let timestamp, timestamp.isFinite, timestamp > 0, timestamp < 253402300800 else { return nil }
        return Date(timeIntervalSince1970: timestamp)
    }
    func value(_ metric: OrbitWidgetMetric) -> Double? {
        let raw: Double?
        switch metric {
        case .cpuUsage: raw = cpuUsage
        case .gpuUsage: raw = gpuUsage
        case .ramUsage: raw = ramUsage
        case .vramUsage:
            if let used = vramUsed, let total = vramTotal, total > 0 { raw = used / total * 100 } else { raw = nil }
        case .vramUsed: raw = vramUsed
        case .cpuPower: raw = cpuPower
        case .gpuPower: raw = gpuPower
        case .cpuTemperature: raw = cpuTemp
        case .gpuTemperature: raw = gpuTemp
        case .cpuClock: raw = cpuClock
        case .cpuFan: raw = cpuFan
        case .gpuFan: raw = gpuFan
        case .coolantTemperature: raw = coolantTemp
        case .diskRead: raw = diskRead
        case .diskWrite: raw = diskWrite
        case .networkDownload: raw = networkDownload
        case .networkUpload: raw = networkUpload
        case .fps: raw = fps
        }
        guard let raw, raw.isFinite, raw >= 0, raw <= 1_000_000_000 else { return nil }
        switch metric {
        case .cpuUsage, .gpuUsage, .ramUsage, .vramUsage, .gpuFan: return raw <= 100 ? raw : nil
        default: return raw
        }
    }

    /// The number and its unit, drawn in two sizes.
    func parts(_ metric: OrbitWidgetMetric) -> (value: String, unit: String) {
        guard let value = value(metric) else { return ("—", "") }
        switch metric {
        case .cpuUsage, .gpuUsage, .ramUsage, .vramUsage, .gpuFan: return ("\(Int(value.rounded()))", "%")
        case .vramUsed: return (String(format: value >= 10 ? "%.0f" : "%.1f", value), "GB")
        case .cpuPower, .gpuPower: return ("\(Int(value.rounded()))", "W")
        case .cpuTemperature, .gpuTemperature, .coolantTemperature: return ("\(Int(value.rounded()))", "°")
        case .cpuClock: return (String(format: "%.2f", value / 1000), "GHz")
        case .cpuFan: return ("\(Int(value.rounded()))", "rpm")
        case .diskRead, .diskWrite, .networkDownload, .networkUpload:
            if value >= 1 { return (String(format: value >= 100 ? "%.0f" : "%.1f", value), "MB/s") }
            if value >= 0.001 { return (String(format: "%.0f", value * 1000), "KB/s") }
            return ("\(Int((value * 1_000_000).rounded()))", "B/s")
        case .fps: return ("\(Int(value.rounded()))", "fps")
        }
    }

    func formatted(_ metric: OrbitWidgetMetric) -> String {
        let parts = parts(metric)
        guard !parts.unit.isEmpty else { return parts.value }
        return ["%", "°"].contains(parts.unit) ? parts.value + parts.unit : "\(parts.value) \(parts.unit)"
    }
}

private struct OrbitPCWidgetEntry: TimelineEntry {
    var date: Date
    var pc: OrbitWidgetPC?
    var metric: OrbitWidgetMetric = .cpuUsage
    var theme: OrbitWidgetTheme = .noir
    var monochrome: Bool = false
    var snapshot: OrbitWidgetSnapshot?
    /// Shown instead of readings when there are none at all (not paired, no access, never reached).
    var message: String?
    /// The reading is a few minutes old (or the PC didn't answer just now): the values stay on screen,
    /// dimmed, with the time they were taken.
    var isStale = false
    /// The PC didn't answer the last request.
    var isUnreachable = false

    var hasReadings: Bool { snapshot != nil && message == nil }
    var name: String { snapshot?.pcName ?? pc?.name ?? "Your PC" }
    var measuredAt: Date? { snapshot?.measuredAt }

    func formatted(_ metric: OrbitWidgetMetric) -> String {
        hasReadings ? snapshot?.formatted(metric) ?? "—" : "—"
    }

    func parts(_ metric: OrbitWidgetMetric) -> (value: String, unit: String) {
        guard hasReadings, let snapshot else { return ("—", "") }
        return snapshot.parts(metric)
    }

    func normalizedProgress(_ metric: OrbitWidgetMetric) -> Double? {
        guard hasReadings, let raw = snapshot?.value(metric) else { return nil }
        switch metric {
        case .cpuUsage, .gpuUsage, .ramUsage, .vramUsage, .gpuFan:
            return min(max(raw / 100.0, 0), 1)
        case .cpuTemperature, .gpuTemperature:
            return min(max((raw - 25.0) / 70.0, 0.05), 1)
        case .coolantTemperature:
            return min(max((raw - 20.0) / 30.0, 0.05), 1)
        case .cpuPower:
            return min(max(raw / 200.0, 0.04), 1)
        case .gpuPower:
            return min(max(raw / 450.0, 0.04), 1)
        case .fps:
            return min(max(raw / 165.0, 0.05), 1)
        case .cpuFan:
            return min(max(raw / 2500.0, 0.04), 1)
        case .cpuClock:
            return min(max(raw / 6000.0, 0.04), 1)
        case .vramUsed:
            if let total = snapshot?.vramTotal, total > 0 {
                return min(max(raw / total, 0.04), 1)
            }
            return min(max(raw / 16.0, 0.04), 1)
        default:
            return nil
        }
    }
}

private enum OrbitWidgetRequestError: Error {
    case address, token, denied, invalidResponse, unavailable

    var message: String {
        switch self {
        case .address: "Pair your PC in Orbit"
        case .token: "Open Orbit to enable widget access"
        case .denied: "Reconnect this PC in Orbit"
        case .invalidResponse: "Update Orbit on your PC"
        case .unavailable: "PC offline · open Orbit"
        }
    }

    /// Problems the user fixes in Orbit; showing old numbers would hide them.
    var needsAttention: Bool { self == .address || self == .token || self == .denied }
}

/// Never forward the read-only credential to a different address via redirects.
private final class OrbitWidgetSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let fingerprint: String
    init(fingerprint: String) { self.fingerprint = fingerprint }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let certificate = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        let received = SHA256.hash(data: SecCertificateCopyData(certificate) as Data).map { String(format: "%02x", $0) }.joined()
        guard received == fingerprint,
              SecTrustSetPolicies(trust, SecPolicyCreateBasicX509()) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [certificate] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private enum OrbitWidgetLoader {
    /// How old a reading may be before the widget dims it.
    static let freshFor: TimeInterval = 3 * 60
    /// The oldest reading still worth showing (dimmed) when the PC doesn't answer.
    static let keepFor: TimeInterval = 24 * 60 * 60

    static func timeline(for entry: OrbitPCWidgetEntry) -> Timeline<OrbitPCWidgetEntry> {
        var entries = [entry]
        // Dim the numbers by themselves once they get old, even if iOS refreshes the widget later.
        if entry.hasReadings, !entry.isStale, let measured = entry.measuredAt {
            let dimAt = measured.addingTimeInterval(freshFor)
            if dimAt > entry.date {
                var stale = entry
                stale.date = dimAt
                stale.isStale = true
                entries.append(stale)
            }
        }
        return Timeline(entries: entries, policy: .after(Date().addingTimeInterval(10 * 60)))
    }

    /// The app's own latest reading for this PC, if it is younger than `maxAge`.
    private static func cached(_ connection: OrbitWidgetConnection, maxAge: TimeInterval, now: Date) -> OrbitWidgetSnapshot? {
        guard let data = OrbitWidgetConnectionStore.cachedSnapshot(for: connection.id, maxAge: maxAge),
              let snapshot = try? JSONDecoder().decode(OrbitWidgetSnapshot.self, from: data),
              snapshot.telemetryAvailable == true, let measured = snapshot.measuredAt,
              now.timeIntervalSince(measured) <= maxAge, measured.timeIntervalSince(now) <= 60 else { return nil }
        return snapshot
    }

    static func load(pc: OrbitWidgetPC?, metric: OrbitWidgetMetric, theme: OrbitWidgetTheme, monochrome: Bool) async -> OrbitPCWidgetEntry {
        let now = Date()
        func entry(_ snapshot: OrbitWidgetSnapshot?, message: String? = nil, stale: Bool = false, unreachable: Bool = false) -> OrbitPCWidgetEntry {
            OrbitPCWidgetEntry(date: now, pc: pc, metric: metric, theme: theme, monochrome: monochrome,
                               snapshot: snapshot, message: message, isStale: stale, isUnreachable: unreachable)
        }
        let connection: OrbitWidgetConnection?
        if let pc {
            connection = OrbitWidgetConnectionStore.connections().first { $0.id == pc.id }
        } else {
            connection = OrbitWidgetConnectionStore.defaultConnection()
        }
        guard let connection else { return entry(nil, message: OrbitWidgetRequestError.address.message) }
        // What the user just saw in Orbit: no network round trip needed (iOS may not even allow one now).
        if let fresh = cached(connection, maxAge: 120, now: now) { return entry(fresh) }
        do {
            let (snapshot, data) = try await fetch(connection)
            guard snapshot.telemetryAvailable == true, let measured = snapshot.measuredAt else {
                if let last = cached(connection, maxAge: keepFor, now: now) { return entry(last, stale: true) }
                return entry(snapshot, message: "Waiting for the PC's sensors")
            }
            OrbitWidgetConnectionStore.cacheSnapshot(data, for: connection.id, reloadInterval: .infinity)
            let old = now.timeIntervalSince(measured) > freshFor || measured.timeIntervalSince(now) > 60
            return entry(snapshot, stale: old)
        } catch {
            let problem = error as? OrbitWidgetRequestError ?? .unavailable
            if !problem.needsAttention, let last = cached(connection, maxAge: keepFor, now: now) {
                return entry(last, stale: true, unreachable: true)
            }
            return entry(nil, message: problem.message, unreachable: problem == .unavailable)
        }
    }

    /// The PC's address first, then its Secondary IP (for example Tailscale) when nothing answered there.
    private static func fetch(_ connection: OrbitWidgetConnection) async throws -> (OrbitWidgetSnapshot, Data) {
        let token: String
        do { token = try OrbitWidgetConnectionStore.readOnlyToken(for: connection.id) }
        catch { throw OrbitWidgetRequestError.token }
        let hosts = connection.hosts
        var lastError: Error = OrbitWidgetRequestError.unavailable
        for host in hosts {
            do {
                return try await fetch(connection, host: host, token: token, timeout: hosts.count > 1 ? 4 : 6)
            } catch where OrbitWidgetConnection.reachedNobody(error) {
                lastError = error
            }
        }
        throw lastError
    }

    private static func fetch(_ connection: OrbitWidgetConnection, host: String, token: String, timeout: TimeInterval) async throws -> (OrbitWidgetSnapshot, Data) {
        let url = try endpoint(connection, host: host)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.httpCookieStorage = nil
        sessionConfiguration.urlCredentialStorage = nil
        sessionConfiguration.timeoutIntervalForRequest = timeout
        sessionConfiguration.timeoutIntervalForResource = timeout + 2
        let session = URLSession(configuration: sessionConfiguration, delegate: OrbitWidgetSessionDelegate(fingerprint: connection.certificateSHA256), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw OrbitWidgetRequestError.invalidResponse }
        if response.statusCode == 401 || response.statusCode == 403 { throw OrbitWidgetRequestError.denied }
        guard response.statusCode == 200, data.count <= 64 * 1024 else { throw OrbitWidgetRequestError.invalidResponse }
        do {
            return (try JSONDecoder().decode(OrbitWidgetSnapshot.self, from: data), data)
        } catch {
            throw OrbitWidgetRequestError.invalidResponse
        }
    }

    private static func endpoint(_ connection: OrbitWidgetConnection, host: String) throws -> URL {
        guard !host.isEmpty, !host.contains("/"), !host.contains(":"),
              (1...65535).contains(connection.port) else { throw OrbitWidgetRequestError.address }
        var parts = URLComponents()
        parts.scheme = "https"; parts.host = host; parts.port = connection.port
        parts.path = "/api/widget/status"
        guard let url = parts.url else { throw OrbitWidgetRequestError.address }
        return url
    }
}

private struct OrbitPanelWidgetProvider: AppIntentTimelineProvider {
    typealias Intent = OrbitPanelWidgetIntent
    typealias Entry = OrbitPCWidgetEntry

    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), snapshot: .sample)
    }

    func snapshot(for configuration: Intent, in context: Context) async -> Entry {
        if context.isPreview {
            return Entry(date: Date(), pc: configuration.pc, theme: configuration.theme, monochrome: configuration.monochrome, snapshot: .sample)
        }
        return await OrbitWidgetLoader.load(pc: configuration.pc, metric: .cpuUsage, theme: configuration.theme, monochrome: configuration.monochrome)
    }

    func timeline(for configuration: Intent, in context: Context) async -> Timeline<Entry> {
        let entry = await OrbitWidgetLoader.load(pc: configuration.pc, metric: .cpuUsage, theme: configuration.theme, monochrome: configuration.monochrome)
        return OrbitWidgetLoader.timeline(for: entry)
    }
}

private struct OrbitPCWidgetProvider: AppIntentTimelineProvider {
    typealias Intent = OrbitPCWidgetIntent
    typealias Entry = OrbitPCWidgetEntry

    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), snapshot: .sample)
    }

    func snapshot(for configuration: Intent, in context: Context) async -> Entry {
        if context.isPreview {
            return Entry(date: Date(), pc: configuration.pc, metric: configuration.metric, theme: configuration.theme, monochrome: configuration.monochrome, snapshot: .sample)
        }
        return await OrbitWidgetLoader.load(pc: configuration.pc, metric: configuration.metric, theme: configuration.theme, monochrome: configuration.monochrome)
    }

    func timeline(for configuration: Intent, in context: Context) async -> Timeline<Entry> {
        let entry = await OrbitWidgetLoader.load(pc: configuration.pc, metric: configuration.metric, theme: configuration.theme, monochrome: configuration.monochrome)
        return OrbitWidgetLoader.timeline(for: entry)
    }
}

private enum OrbitTelemetryWidgetKind {
    case overview, gaming, power, thermal, cooling, storage, network, metric

    var title: String {
        switch self {
        case .overview: "PC Overview"
        case .gaming: "Gaming"
        case .power: "Power"
        case .thermal: "Temperatures"
        case .cooling: "Cooling"
        case .storage: "Storage"
        case .network: "Network"
        case .metric: "PC Metric"
        }
    }

    func metrics(_ selected: OrbitWidgetMetric) -> [OrbitWidgetMetric] {
        switch self {
        case .overview: [.cpuUsage, .gpuUsage, .ramUsage, .vramUsage]
        case .gaming: [.fps, .gpuUsage, .vramUsed, .gpuTemperature]
        case .power: [.cpuPower, .gpuPower]
        case .thermal: [.cpuTemperature, .gpuTemperature, .coolantTemperature]
        case .cooling: [.cpuFan, .gpuFan, .coolantTemperature]
        case .storage: [.diskRead, .diskWrite]
        case .network: [.networkDownload, .networkUpload]
        case .metric: [selected]
        }
    }

    /// Readings without a natural scale (throughput) are drawn as tiles instead of rings.
    var usesRings: Bool { self != .storage && self != .network }
}

struct OrbitOverviewWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OrbitOverview", intent: OrbitPanelWidgetIntent.self, provider: OrbitPanelWidgetProvider()) { entry in
            OrbitTelemetryWidgetView(entry: entry, kind: .overview)
        }
        .configurationDisplayName("PC Overview")
        .description("CPU, GPU, RAM, VRAM, temperatures, and power at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct OrbitGamingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OrbitGaming", intent: OrbitPanelWidgetIntent.self, provider: OrbitPanelWidgetProvider()) { entry in
            OrbitTelemetryWidgetView(entry: entry, kind: .gaming)
        }
        .configurationDisplayName("Gaming Snapshot")
        .description("Game FPS, VRAM, GPU load, and temperatures.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct OrbitPowerWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OrbitPower", intent: OrbitPanelWidgetIntent.self, provider: OrbitPanelWidgetProvider()) { entry in
            OrbitTelemetryWidgetView(entry: entry, kind: .power)
        }
        .configurationDisplayName("CPU & GPU Power")
        .description("CPU package and GPU board power in watts.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct OrbitThermalWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OrbitThermal", intent: OrbitPanelWidgetIntent.self, provider: OrbitPanelWidgetProvider()) { entry in
            OrbitTelemetryWidgetView(entry: entry, kind: .thermal)
        }
        .configurationDisplayName("Temperatures")
        .description("CPU, GPU, and coolant temperature sensors.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct OrbitCoolingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OrbitCooling", intent: OrbitPanelWidgetIntent.self, provider: OrbitPanelWidgetProvider()) { entry in
            OrbitTelemetryWidgetView(entry: entry, kind: .cooling)
        }
        .configurationDisplayName("PC Cooling")
        .description("CPU and GPU fan speeds plus coolant temperature.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct OrbitStorageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OrbitStorage", intent: OrbitPanelWidgetIntent.self, provider: OrbitPanelWidgetProvider()) { entry in
            OrbitTelemetryWidgetView(entry: entry, kind: .storage)
        }
        .configurationDisplayName("Storage Activity")
        .description("Physical drive read and write throughput.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct OrbitNetworkWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OrbitNetwork", intent: OrbitPanelWidgetIntent.self, provider: OrbitPanelWidgetProvider()) { entry in
            OrbitTelemetryWidgetView(entry: entry, kind: .network)
        }
        .configurationDisplayName("Network Activity")
        .description("Download and upload throughput across active adapters.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct OrbitMetricWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OrbitMetric", intent: OrbitPCWidgetIntent.self, provider: OrbitPCWidgetProvider()) { entry in
            OrbitTelemetryWidgetView(entry: entry, kind: .metric)
        }
        .configurationDisplayName("Single PC Metric")
        .description("Pick any single metric (CPU, GPU, RAM, VRAM, FPS, Power, Temps, Fans, Disk, or Network).")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}


// MARK: - Views

private struct OrbitTelemetryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: OrbitPCWidgetEntry
    var kind: OrbitTelemetryWidgetKind

    private var palette: OrbitPalette { OrbitWidgetStyle.palette(theme: entry.theme.paletteTheme) }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .accessoryInline: inline
            default: panel
            }
        }
        .environment(\.orbitPalette, palette)
        .widgetURL(OrbitWidgetStyle.dashboardURL)
        .containerBackground(for: .widget) { palette.bg0 }
    }

    private var status: OrbitWidgetStatus {
        if entry.hasReadings { return entry.isStale ? .stale : .live }
        return .offline
    }

    // MARK: Home Screen

    private var panel: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 8 : 10) {
            header
            if let message = entry.message, !entry.hasReadings {
                unavailable(message)
            } else {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .opacity(entry.isStale ? 0.62 : 1)
            }
        }
    }

    /// The PC name and its status dot; the time of the reading once it is old.
    private var header: some View {
        OrbitWidgetHeader(title: entry.name, status: status) {
            if entry.hasReadings, entry.isStale, let measured = entry.measuredAt {
                Text(measured, style: .time)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.text3)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemSmall: smallContent
        case .systemLarge: largeContent
        default: mediumContent
        }
    }

    // MARK: Small: one 72 pt ring and one line

    /// The reading of the small widget's ring.
    private var smallMetric: OrbitWidgetMetric {
        switch kind {
        case .overview: .cpuUsage
        case .gaming: .fps
        case .power: .gpuPower
        case .thermal: .cpuTemperature
        case .cooling: .cpuFan
        case .storage: .diskRead
        case .network: .networkDownload
        case .metric: entry.metric
        }
    }

    /// The line under the small widget's ring: "47° · 115 fps".
    private var smallCaption: String {
        switch kind {
        case .overview:
            let second = entry.snapshot?.fps != nil ? entry.formatted(.fps) : "GPU \(entry.formatted(.gpuUsage))"
            return "\(entry.formatted(.cpuTemperature)) · \(second)"
        case .gaming: return entry.snapshot?.gameName ?? String(localized: "No game running")
        case .power: return "CPU \(entry.formatted(.cpuPower))"
        case .thermal: return "GPU \(entry.formatted(.gpuTemperature))"
        case .cooling: return "GPU fan \(entry.formatted(.gpuFan))"
        case .storage, .network, .metric: return entry.metric.title
        }
    }

    @ViewBuilder
    private var smallContent: some View {
        switch kind {
        case .storage, .network:
            VStack(alignment: .leading, spacing: 12) {
                ForEach(metrics(limit: 2), id: \.self) { metric in
                    throughput(metric, size: 22)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(spacing: 8) {
                Spacer(minLength: 0)
                ring(smallMetric, diameter: 72, labelInside: true)
                Spacer(minLength: 0)
                Text(verbatim: smallCaption)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Medium: three 64 pt rings and the game line

    private func metrics(limit: Int) -> [OrbitWidgetMetric] {
        let all: [OrbitWidgetMetric] = switch kind {
        case .overview: [.cpuUsage, .gpuUsage, .ramUsage]
        case .gaming: [.fps, .gpuUsage, .vramUsed]
        default: kind.metrics(entry.metric)
        }
        return Array(all.prefix(limit))
    }

    @ViewBuilder
    private var mediumContent: some View {
        switch kind {
        case .metric:
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    bigValue(entry.metric, size: 40)
                    Text(entry.metric == .fps ? (entry.snapshot?.gameName ?? String(localized: "No game running")) : entry.metric.title)
                        .font(.caption)
                        .foregroundStyle(palette.text2)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ring(entry.metric, diameter: 72, labelInside: false)
            }
            .frame(maxHeight: .infinity)
        case .storage, .network:
            HStack(spacing: 16) {
                ForEach(metrics(limit: 2), id: \.self) { metric in
                    throughput(metric, size: 28)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxHeight: .infinity)
        default:
            VStack(spacing: 8) {
                ringRow(metrics(limit: 3), diameter: 64)
                if kind == .overview || kind == .gaming {
                    gameLine
                }
            }
        }
    }

    private func ringRow(_ items: [OrbitWidgetMetric], diameter: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(items, id: \.self) { metric in
                VStack(spacing: 4) {
                    ring(metric, diameter: diameter, labelInside: false)
                    ringCaption(metric)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// "CPU 47°" under a ring: the label in `text1`, its temperature (if it has one) in `text2`.
    private func ringCaption(_ metric: OrbitWidgetMetric) -> some View {
        let label = Text(metric.ringLabel).foregroundStyle(palette.text1)
        let temperature: OrbitWidgetMetric? = switch metric {
        case .cpuUsage: .cpuTemperature
        case .gpuUsage: .gpuTemperature
        default: nil
        }
        let extra = temperature.map { Text(verbatim: " " + entry.formatted($0)).foregroundStyle(palette.text2) } ?? Text(verbatim: "")
        return Text("\(label)\(extra)")
            .font(.caption.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    /// "Cyberpunk 2077 · 115 fps", or that nothing is running.
    private var gameLine: some View {
        HStack(spacing: 6) {
            if let game = entry.snapshot?.gameName, !game.isEmpty {
                Circle().fill(palette.positive).frame(width: 6, height: 6)
                Text(game)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if entry.snapshot?.fps != nil {
                    Text(verbatim: entry.formatted(.fps))
                        .font(.system(.caption, design: .rounded).weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                }
            } else {
                Text("No game running")
                    .font(.caption)
                    .foregroundStyle(palette.text3)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Large: rings, four readings, Lock · Sleep · Wake

    private var largeContent: some View {
        VStack(spacing: 10) {
            if kind == .metric {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        bigValue(entry.metric, size: 44)
                        Text(entry.metric.title)
                            .font(.caption)
                            .foregroundStyle(palette.text2)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ring(entry.metric, diameter: 80, labelInside: false)
                }
            } else {
                ringRow(metrics(limit: 3), diameter: 64)
                gameLine
            }
            VStack(spacing: 0) {
                ForEach(Array(largeReadings.enumerated()), id: \.offset) { index, reading in
                    if index > 0 {
                        Rectangle().fill(palette.separator).frame(height: 0.5)
                    }
                    readingRow(reading.title, value: reading.value)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                OrbitPowerPill(action: .lock, pcID: entry.pc?.id, fullWidth: true)
                OrbitPowerPill(action: .sleep, pcID: entry.pc?.id, fullWidth: true)
                OrbitPowerPill(action: .wake, pcID: entry.pc?.id, fullWidth: true)
            }
        }
    }

    /// Four readings the rings don't already show, paired the way the PC tab's tiles pair them.
    private var largeReadings: [(title: String, value: String)] {
        func pair(_ a: OrbitWidgetMetric, _ b: OrbitWidgetMetric) -> String { "\(entry.formatted(a)) · \(entry.formatted(b))" }
        let temperatures = (String(localized: "Temperatures"), pair(.cpuTemperature, .gpuTemperature))
        let power = (String(localized: "Power draw"), pair(.cpuPower, .gpuPower))
        let network = (String(localized: "Network"), "↓ \(entry.formatted(.networkDownload))")
        let videoMemory: (String, String) = {
            guard let used = entry.snapshot?.vramUsed, let total = entry.snapshot?.vramTotal, total > 0, entry.hasReadings else {
                return (String(localized: "Video memory"), entry.formatted(.vramUsed))
            }
            return (String(localized: "Video memory"), String(format: "%.1f of %.0f GB", used, total))
        }()
        switch kind {
        case .gaming:
            return [(String(localized: "CPU"), entry.formatted(.cpuUsage)), temperatures, power, (String(localized: "Memory"), entry.formatted(.ramUsage))]
        default:
            return [temperatures, power, videoMemory, network]
        }
    }

    private func readingRow(_ title: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(palette.text2)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.system(.footnote, design: .rounded).weight(.semibold).monospacedDigit())
                .foregroundStyle(palette.text1)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(minHeight: 26)
    }

    // MARK: Pieces

    private static let loadMetrics: Set<OrbitWidgetMetric> = [.cpuUsage, .gpuUsage, .ramUsage, .vramUsage]

    private func ring(_ metric: OrbitWidgetMetric, diameter: CGFloat, labelInside: Bool) -> some View {
        let parts = entry.parts(metric)
        return OrbitWidgetRing(progress: entry.normalizedProgress(metric), value: parts.value, unit: parts.unit,
                               label: labelInside ? metric.ringLabel : nil, diameter: diameter,
                               isLoad: Self.loadMetrics.contains(metric))
            .accessibilityLabel("\(metric.title) \(entry.formatted(metric))")
    }

    /// A single reading in SF Pro Rounded, its unit in `text2`. Hot loads turn `warning` / `danger`.
    private func bigValue(_ metric: OrbitWidgetMetric, size: CGFloat) -> some View {
        let parts = entry.parts(metric)
        let color = Self.loadMetrics.contains(metric) ? palette.valueColor(entry.normalizedProgress(metric)) : palette.text1
        return HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(verbatim: parts.value)
                .font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .contentTransition(.numericText())
            Text(verbatim: parts.unit)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.text2)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(metric.title) \(entry.formatted(metric))")
    }

    /// Disk and network rates: the label, then the number with its unit.
    private func throughput(_ metric: OrbitWidgetMetric, size: CGFloat) -> some View {
        let parts = entry.parts(metric)
        let arrow = metric == .diskRead || metric == .networkDownload ? "↓" : "↑"
        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "\(arrow) \(metric.shortTitle)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: parts.value)
                    .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.text1)
                Text(verbatim: parts.unit)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.text2)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(metric.title) \(entry.formatted(metric))")
    }

    /// No readings at all: what to do, and Wake when the PC is away.
    private func unavailable(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer(minLength: 0)
            Image(systemName: entry.isUnreachable ? "moon.zzz" : "desktopcomputer")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(palette.text3)
            Text(message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.text1)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if entry.isUnreachable {
                OrbitPowerPill(action: .wake, compact: family == .systemSmall, pcID: entry.pc?.id, fullWidth: family == .systemSmall)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    // MARK: Lock Screen

    @ViewBuilder
    private var circular: some View {
        let parts = entry.parts(entry.metric)
        if let progress = entry.normalizedProgress(entry.metric) {
            Gauge(value: progress) {
                Text(entry.metric.ringLabel)
            } currentValueLabel: {
                Text(verbatim: parts.value)
                    .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                    .minimumScaleFactor(0.5)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .accessibilityLabel("\(entry.metric.title): \(entry.formatted(entry.metric))")
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text(entry.metric.ringLabel)
                        .font(.caption2.weight(.semibold))
                    Text(verbatim: parts.value)
                        .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                }
                .padding(4)
            }
            .accessibilityLabel("\(entry.metric.title): \(entry.formatted(entry.metric))")
        }
    }

    /// "Gaming PC", then "CPU 26% · 47°".
    private var rectangular: some View {
        let temperature: OrbitWidgetMetric? = switch entry.metric {
        case .cpuUsage: .cpuTemperature
        case .gpuUsage: .gpuTemperature
        default: nil
        }
        let line = ["\(entry.metric.ringLabel) \(entry.formatted(entry.metric))", temperature.map { entry.formatted($0) }]
            .compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 1) {
            Text(entry.name)
                .font(.headline)
                .lineLimit(1)
                .widgetAccentable()
            if entry.hasReadings {
                Text(verbatim: line)
                    .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if entry.isStale, let measured = entry.measuredAt {
                    Text(measured, style: .time)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(entry.message ?? entry.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inline: some View {
        Text("\(entry.metric.shortTitle) \(entry.formatted(entry.metric))")
    }
}

private extension OrbitWidgetMetric {
    /// One short word for ring labels.
    var ringLabel: String {
        switch self {
        case .cpuUsage: "CPU"
        case .gpuUsage: "GPU"
        case .ramUsage: "RAM"
        case .vramUsage, .vramUsed: "VRAM"
        case .cpuPower: "CPU W"
        case .gpuPower: "GPU W"
        case .cpuTemperature: "CPU"
        case .gpuTemperature: "GPU"
        case .cpuClock: "Clock"
        case .cpuFan: "CPU fan"
        case .gpuFan: "GPU fan"
        case .coolantTemperature: "Coolant"
        case .diskRead: "Read"
        case .diskWrite: "Write"
        case .networkDownload: "Down"
        case .networkUpload: "Up"
        case .fps: "FPS"
        }
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Overview · small", as: .systemSmall) {
    OrbitOverviewWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample, isStale: true)
    OrbitPCWidgetEntry(date: Date(), message: "PC offline · open Orbit", isUnreachable: true)
}

#Preview("Overview · medium", as: .systemMedium) {
    OrbitOverviewWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}

#Preview("Overview · large", as: .systemLarge) {
    OrbitOverviewWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}

#Preview("Gaming · medium", as: .systemMedium) {
    OrbitGamingWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}

#Preview("Network · small", as: .systemSmall) {
    OrbitNetworkWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}

#Preview("Metric · circular", as: .accessoryCircular) {
    OrbitMetricWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}

#Preview("Metric · rectangular", as: .accessoryRectangular) {
    OrbitMetricWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}
#endif
