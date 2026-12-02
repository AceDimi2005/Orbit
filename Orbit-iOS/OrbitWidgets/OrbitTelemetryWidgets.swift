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
    @Parameter(title: "Theme", default: .noir, optionsProvider: OrbitWidgetThemeOptions()) var theme: OrbitWidgetTheme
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
    @Parameter(title: "Theme", default: .noir, optionsProvider: OrbitWidgetThemeOptions()) var theme: OrbitWidgetTheme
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
    /// The eight Orbit Pro themes (the same split as the app's `OrbitTheme.isPro`).
    var isPro: Bool {
        switch self {
        case .noir, .ocean, .aurora, .violet, .ember, .graphite, .signal: false
        case .cyberpunk, .solarGold, .crimson, .matrix, .arctic, .sakura, .titanium, .deepField: true
        }
    }

    /// The theme the widget draws with: "Orbit" (the default, `noir`) follows the app's theme; any other choice
    /// pins this widget to that accent. A Pro theme picked without Orbit Pro (or after a refund) follows the app's
    /// theme instead. Shared/OrbitDesignSystem.swift has the accent table.
    var paletteTheme: String? {
        if self == .noir || (isPro && !OrbitProEntitlement.cachedIsUnlocked) { return nil }
        return rawValue
    }
    var accent: Color { OrbitThemeAccent.forTheme(paletteTheme ?? OrbitSharedAppearance.theme).darkColor }
}

/// The widget theme picker: free themes for everyone, the Pro themes only once Orbit Pro is unlocked.
struct OrbitWidgetThemeOptions: DynamicOptionsProvider {
    func results() async throws -> [OrbitWidgetTheme] {
        let unlocked = OrbitProEntitlement.cachedIsUnlocked
        return OrbitWidgetTheme.allCases.filter { unlocked || !$0.isPro }
    }
    func defaultResult() async -> OrbitWidgetTheme? { .noir }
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
        // The PC the entry names: the configured one, or the default PC once it is known.
        var named = pc
        func entry(_ snapshot: OrbitWidgetSnapshot?, message: String? = nil, stale: Bool = false, unreachable: Bool = false) -> OrbitPCWidgetEntry {
            OrbitPCWidgetEntry(date: now, pc: named, metric: metric, theme: theme, monochrome: monochrome,
                               snapshot: snapshot, message: message, isStale: stale, isUnreachable: unreachable)
        }
        #if DEBUG
        if let demo = OrbitWidgetConnectionStore.debugWidgetDemo {
            return OrbitPCWidgetEntry.demo(demo, date: now, pc: pc, metric: metric, theme: theme, monochrome: monochrome)
        }
        #endif
        let connection: OrbitWidgetConnection?
        if let pc {
            connection = OrbitWidgetConnectionStore.connections().first { $0.id == pc.id }
        } else {
            connection = OrbitWidgetConnectionStore.defaultConnection()
        }
        guard let connection else { return entry(nil, message: OrbitWidgetRequestError.address.message) }
        if named == nil { named = OrbitWidgetPC(id: connection.id, name: connection.name) }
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
                .orbitWidgetAppearance(theme: entry.theme.paletteTheme)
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
                .orbitWidgetAppearance(theme: entry.theme.paletteTheme)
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
                .orbitWidgetAppearance(theme: entry.theme.paletteTheme)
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
                .orbitWidgetAppearance(theme: entry.theme.paletteTheme)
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
                .orbitWidgetAppearance(theme: entry.theme.paletteTheme)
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
                .orbitWidgetAppearance(theme: entry.theme.paletteTheme)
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
                .orbitWidgetAppearance(theme: entry.theme.paletteTheme)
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
                .orbitWidgetAppearance(theme: entry.theme.paletteTheme)
        }
        .configurationDisplayName("Single PC Metric")
        .description("Pick any single metric (CPU, GPU, RAM, VRAM, FPS, Power, Temps, Fans, Disk, or Network).")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}


// MARK: - Sample readings (gallery, previews and the DEBUG demo)

private extension OrbitWidgetSnapshot {
    /// Nothing running: low loads, cool, no game.
    static var idleSample: OrbitWidgetSnapshot {
        var snapshot = sample
        snapshot.cpuUsage = 6; snapshot.gpuUsage = 3; snapshot.ramUsage = 41
        snapshot.cpuTemp = 41; snapshot.gpuTemp = 38; snapshot.vramUsed = 1.2
        snapshot.cpuPower = 18; snapshot.gpuPower = 22; snapshot.cpuFan = 640; snapshot.gpuFan = 0
        snapshot.diskRead = 0.4; snapshot.diskWrite = 1.1; snapshot.networkDownload = 0.08; snapshot.networkUpload = 0.02
        snapshot.fps = nil; snapshot.gameName = nil
        return snapshot
    }

    /// A heavy game: the GPU at its limit and hot, so the heat colours show.
    static var hotSample: OrbitWidgetSnapshot {
        var snapshot = sample
        snapshot.cpuUsage = 88; snapshot.gpuUsage = 97; snapshot.ramUsage = 74
        snapshot.cpuTemp = 86; snapshot.gpuTemp = 95; snapshot.vramUsed = 15.1
        snapshot.cpuPower = 142; snapshot.gpuPower = 431; snapshot.cpuFan = 2140; snapshot.gpuFan = 92
        snapshot.fps = 61
        return snapshot
    }

    /// Air cooled (no coolant sensor), so the Temperatures and Cooling widgets show two readings.
    static var airCooledSample: OrbitWidgetSnapshot {
        var snapshot = sample
        snapshot.coolantTemp = nil
        return snapshot
    }
}

#if DEBUG
private extension OrbitPCWidgetEntry {
    /// `OrbitWidgetConnectionStore.debugWidgetDemo`: sample readings instead of a PC.
    static func demo(_ mode: String, date: Date, pc: OrbitWidgetPC?, metric: OrbitWidgetMetric,
                     theme: OrbitWidgetTheme, monochrome: Bool) -> OrbitPCWidgetEntry {
        var entry = OrbitPCWidgetEntry(date: date, pc: pc ?? OrbitWidgetPC(id: "demo", name: "Gaming PC"), metric: metric,
                                       theme: theme, monochrome: monochrome, snapshot: .sample)
        switch mode {
        case "idle": entry.snapshot = .idleSample
        case "hot": entry.snapshot = .hotSample
        case "stale":
            entry.snapshot?.timestamp = date.addingTimeInterval(-18 * 60).timeIntervalSince1970
            entry.isStale = true
            entry.isUnreachable = true
        case "offline":
            entry.snapshot = nil
            entry.message = OrbitWidgetRequestError.unavailable.message
            entry.isUnreachable = true
        default:
            break
        }
        return entry
    }
}
#endif

// MARK: - Views

private extension OrbitWidgetMetric {
    /// A real share of something (a load or a fill): only these get a ring. Temperatures, watts, clocks, fan speeds,
    /// FPS and throughput are numbers, the way the PC tab's tiles show them, never a ring on an invented scale.
    var isFraction: Bool {
        switch self {
        case .cpuUsage, .gpuUsage, .ramUsage, .vramUsage, .gpuFan: true
        default: false
        }
    }

    /// Loads take the heat colours from 85 % and 95 % (a fan's duty doesn't).
    var isLoad: Bool {
        switch self {
        case .cpuUsage, .gpuUsage, .ramUsage, .vramUsage: true
        default: false
        }
    }

    /// The temperature that belongs to a load: "CPU 62°" under the CPU ring.
    var temperature: OrbitWidgetMetric? {
        switch self {
        case .cpuUsage: .cpuTemperature
        case .gpuUsage: .gpuTemperature
        default: nil
        }
    }

    /// The name beside a ring in the medium and large Single PC Metric widget.
    var ringTitle: String {
        switch self {
        case .cpuUsage: "CPU load"
        case .gpuUsage: "GPU load"
        case .ramUsage: "Memory in use"
        case .vramUsage: "Video memory"
        case .gpuFan: "GPU fan"
        default: title
        }
    }

    /// One short word for ring labels and the Lock Screen gauge.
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

    /// The label over a number in the Power, Temperatures, Cooling, Storage and Network widgets (the unit says the
    /// rest: "CPU" over "62°" is a temperature, over "78 W" a power draw).
    var statLabel: String {
        switch self {
        case .cpuUsage, .cpuTemperature, .cpuPower: "CPU"
        case .gpuUsage, .gpuTemperature, .gpuPower: "GPU"
        case .ramUsage: "Memory"
        case .vramUsage, .vramUsed: "Video memory"
        case .coolantTemperature: "Coolant"
        case .cpuFan: "CPU fan"
        case .gpuFan: "GPU fan"
        case .cpuClock: "CPU clock"
        case .diskRead: "↓ Read"
        case .diskWrite: "↑ Write"
        case .networkDownload: "↓ Download"
        case .networkUpload: "↑ Upload"
        case .fps: "FPS"
        }
    }
}

/// Every telemetry widget. Home Screen: the PC name and status dot, then the kind's readings — rings for loads
/// (Overview, Gaming, a load picked in Single PC Metric), big rounded numbers for everything else — sized to the
/// space the device gives (an iPhone SE's medium widget is 30 pt shorter than a Pro Max's), and on the large
/// widget four readings rows and power buttons. Lock Screen: a gauge, a line with a bar, or one line of text.
private struct OrbitTelemetryWidgetView: View {
    var entry: OrbitPCWidgetEntry
    var kind: OrbitTelemetryWidgetKind
    @Environment(\.widgetFamily) private var family
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .accessoryInline: inline
            default: panel
            }
        }
        .widgetURL(OrbitWidgetStyle.dashboardURL)
    }

    private var isSmall: Bool { family == .systemSmall }
    private var isLarge: Bool { family == .systemLarge }
    /// A reading from the last few minutes (an older one stays on screen, dimmed, with its time).
    private var isLive: Bool { entry.hasReadings && !entry.isStale }

    private var status: OrbitWidgetStatus {
        guard entry.hasReadings else { return .offline }
        return entry.isStale ? .stale : .live
    }

    private var game: String? {
        guard entry.hasReadings, let name = entry.snapshot?.gameName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        return name
    }

    private var hasFPS: Bool { entry.hasReadings && entry.snapshot?.value(.fps) != nil }

    // MARK: Colour

    private func progress(_ metric: OrbitWidgetMetric) -> Double? {
        metric.isFraction ? entry.normalizedProgress(metric) : nil
    }

    /// `warning` from 85 % load or 85 °C, `danger` from 95; nil while cool (and always with "Use one accent colour").
    private func heat(_ metric: OrbitWidgetMetric) -> Color? {
        guard entry.hasReadings, !entry.monochrome else { return nil }
        let fraction: Double?
        if metric.isLoad {
            fraction = entry.normalizedProgress(metric)
        } else if metric == .cpuTemperature || metric == .gpuTemperature {
            fraction = entry.snapshot?.value(metric).map { $0 / 100 }
        } else {
            return nil
        }
        guard let fraction, fraction >= 0.85 else { return nil }
        return fraction >= 0.95 ? palette.danger : palette.warning
    }

    private func ringTint(_ metric: OrbitWidgetMetric) -> Color { heat(metric) ?? palette.accent }
    private func valueColor(_ metric: OrbitWidgetMetric) -> Color { heat(metric) ?? palette.text1 }

    // MARK: Home Screen

    private var panel: some View {
        VStack(alignment: .leading, spacing: isSmall ? 6 : 10) {
            header
            if let message = entry.message, !entry.hasReadings {
                unavailable(message)
            } else {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(entry.isStale ? 0.6 : 1)
                if isLarge {
                    actions
                }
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
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .overview: overview
        case .gaming: gaming
        case .metric: single
        case .power, .thermal, .cooling, .storage, .network: stats
        }
    }

    // MARK: Overview: CPU, GPU and RAM rings

    @ViewBuilder
    private var overview: some View {
        if isSmall {
            VStack(spacing: 8) {
                ring(.cpuUsage, label: "CPU", maxDiameter: 104)
                inlineStats([("GPU", .gpuUsage), ("RAM", .ramUsage)])
            }
        } else {
            VStack(spacing: isLarge ? 14 : 8) {
                ringRow([.cpuUsage, .gpuUsage, .ramUsage], maxDiameter: isLarge ? 100 : 84)
                gameLine
                if isLarge {
                    readings(overviewReadings)
                }
            }
        }
    }

    // MARK: Gaming: the game and its FPS, GPU and video memory rings

    @ViewBuilder
    private var gaming: some View {
        if isSmall {
            if hasFPS {
                ViewThatFits(in: .vertical) {
                    gamingSmall(titleLines: 2, showsStats: true)
                    gamingSmall(titleLines: 1, showsStats: true)
                    gamingSmall(titleLines: 1, showsStats: false)
                }
            } else {
                VStack(spacing: 8) {
                    ring(.gpuUsage, label: "GPU", maxDiameter: 104)
                    gameTitle(lines: 1, font: .caption.weight(.semibold))
                }
            }
        } else {
            VStack(spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        gameTitle(lines: 2)
                        if hasFPS {
                            OrbitWidgetNumber(value: entry.parts(.fps).value, unit: "fps", size: isLarge ? 52 : 40)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ringRow([.gpuUsage, .vramUsage], maxDiameter: isLarge ? 88 : 72)
                        .frame(maxWidth: .infinity)
                }
                .frame(maxHeight: .infinity)
                if isLarge {
                    readings(gamingReadings)
                }
            }
        }
    }

    /// The game, its FPS large, and the GPU under them.
    private func gamingSmall(titleLines: Int, showsStats: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Spacer(minLength: 0)
            gameTitle(lines: titleLines)
            OrbitWidgetNumber(value: entry.parts(.fps).value, unit: "fps", size: 40)
            Spacer(minLength: 4)
            if showsStats {
                inlineStats([("GPU", .gpuUsage), (nil, .gpuTemperature)])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The game's name, or that none runs.
    private func gameTitle(lines: Int, font: Font = .subheadline.weight(.semibold)) -> some View {
        Text(game ?? String(localized: "No game running"))
            .font(font)
            .foregroundStyle(game == nil ? palette.text2 : palette.text1)
            .lineLimit(lines)
            .minimumScaleFactor(0.85)
            .allowsTightening(true)
    }

    // MARK: Single PC Metric: a ring for a load, a big number for anything else

    @ViewBuilder
    private var single: some View {
        let metric = entry.metric
        VStack(spacing: 14) {
            Group {
                if isSmall {
                    singleSmall(metric)
                } else {
                    singleWide(metric)
                }
            }
            .frame(maxHeight: .infinity)
            if isLarge {
                readings(metricReadings)
            }
        }
    }

    @ViewBuilder
    private func singleSmall(_ metric: OrbitWidgetMetric) -> some View {
        if metric.isFraction {
            VStack(spacing: 8) {
                ring(metric, label: metric.ringLabel, maxDiameter: 104)
                if let context = context(metric) {
                    contextText(context, font: .caption.weight(.semibold))
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Spacer(minLength: 0)
                Text(metric.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                bigNumber(metric, size: 40)
                if let context = context(metric) {
                    contextText(context, font: .caption)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func singleWide(_ metric: OrbitWidgetMetric) -> some View {
        HStack(spacing: 16) {
            if metric.isFraction {
                ring(metric, label: nil, maxDiameter: isLarge ? 124 : 100)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(metric.isFraction ? metric.ringTitle : metric.title)
                    .font(metric.isFraction ? .headline : .subheadline.weight(.semibold))
                    .foregroundStyle(metric.isFraction ? palette.text1 : palette.text2)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                if !metric.isFraction {
                    bigNumber(metric, size: isLarge ? 60 : 48)
                }
                if let context = context(metric) {
                    contextText(context, font: .subheadline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// What a reading means beside its number: the temperature of a load, the size of video memory, the game.
    private func context(_ metric: OrbitWidgetMetric) -> String? {
        guard entry.hasReadings, let snapshot = entry.snapshot else { return nil }
        switch metric {
        case .cpuUsage, .gpuUsage:
            guard let temperature = metric.temperature, snapshot.value(temperature) != nil else { return nil }
            return entry.formatted(temperature)
        case .vramUsage:
            guard let used = snapshot.vramUsed, let total = snapshot.vramTotal, total > 0 else { return nil }
            return String(format: "%.1f of %.0f GB", used, total)
        case .vramUsed:
            guard let total = snapshot.vramTotal, total > 0 else { return nil }
            return String(format: String(localized: "of %.0f GB"), total)
        case .fps:
            return game
        case .cpuPower, .gpuPower:
            guard let cpu = snapshot.value(.cpuPower), let gpu = snapshot.value(.gpuPower) else { return nil }
            return String(format: String(localized: "%.0f W together"), cpu + gpu)
        default:
            return nil
        }
    }

    private func contextText(_ text: String, font: Font) -> some View {
        Text(verbatim: text)
            .font(font.monospacedDigit())
            .foregroundStyle(palette.text2)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
    }

    private func bigNumber(_ metric: OrbitWidgetMetric, size: CGFloat) -> some View {
        let parts = entry.parts(metric)
        return OrbitWidgetNumber(value: parts.value, unit: parts.unit, size: size, color: valueColor(metric))
            .accessibilityLabel("\(metric.title) \(entry.formatted(metric))")
    }

    // MARK: Power, Temperatures, Cooling, Storage, Network: numbers

    /// The kind's readings, without a sensor this PC doesn't have (no coolant on an air-cooled PC), so no slot is
    /// left showing a dash. All of them while nothing is known.
    private var statMetrics: [OrbitWidgetMetric] {
        let all = kind.metrics(entry.metric)
        let known = all.filter { entry.snapshot?.value($0) != nil }
        return entry.hasReadings && !known.isEmpty ? known : all
    }

    @ViewBuilder
    private var stats: some View {
        let metrics = statMetrics
        if isSmall, kind == .power, let total = powerTogether {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                OrbitWidgetStat(label: String(localized: "CPU + GPU"), value: total, unit: "W", size: 40)
                Spacer(minLength: 6)
                inlineStats(metrics.map { ($0.statLabel, $0) })
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if isSmall, let hero = metrics.first {
            // One big number, the others as one line under it.
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                stat(hero, size: 40)
                Spacer(minLength: 6)
                if metrics.count > 1 {
                    inlineStats(metrics.dropFirst().map { ($0.statLabel, $0) })
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .top, spacing: 16) {
                ForEach(metrics, id: \.self) { metric in
                    stat(metric, size: metrics.count > 2 ? 32 : 40)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// CPU package and GPU board power added up, when both are known.
    private var powerTogether: String? {
        guard entry.hasReadings, let cpu = entry.snapshot?.value(.cpuPower), let gpu = entry.snapshot?.value(.gpuPower) else { return nil }
        return "\(Int((cpu + gpu).rounded()))"
    }

    private func stat(_ metric: OrbitWidgetMetric, size: CGFloat) -> some View {
        let parts = entry.parts(metric)
        return OrbitWidgetStat(label: metric.statLabel, value: parts.value, unit: parts.unit, size: size, color: valueColor(metric))
    }

    // MARK: Pieces

    private func ring(_ metric: OrbitWidgetMetric, label: String?, maxDiameter: CGFloat) -> some View {
        let parts = entry.parts(metric)
        return OrbitWidgetRing(progress: progress(metric), value: parts.value, unit: parts.unit, label: label, tint: ringTint(metric))
            .frame(maxWidth: maxDiameter, maxHeight: maxDiameter)
            .accessibilityLabel("\(metric.title) \(entry.formatted(metric))")
    }

    /// Rings side by side in equal columns, as large as the height allows (at most `maxDiameter`), "CPU 62°" under each.
    private func ringRow(_ metrics: [OrbitWidgetMetric], maxDiameter: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(metrics, id: \.self) { metric in
                VStack(spacing: 6) {
                    ring(metric, label: nil, maxDiameter: maxDiameter)
                    ringCaption(metric)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// "CPU 62°" under a ring: the label in `text1`, its temperature (or the video memory in use) in `text2`, or in
    /// the heat colour when hot.
    private func ringCaption(_ metric: OrbitWidgetMetric) -> some View {
        var extra = ""
        var extraColor = palette.text2
        if entry.hasReadings, let temperature = metric.temperature, entry.snapshot?.value(temperature) != nil {
            extra = " " + entry.formatted(temperature)
            extraColor = heat(temperature) ?? palette.text2
        } else if entry.hasReadings, metric == .vramUsage, entry.snapshot?.vramUsed != nil {
            extra = " " + entry.formatted(.vramUsed)
        }
        return Text("\(Text(metric.ringLabel).foregroundStyle(palette.text1))\(Text(verbatim: extra).foregroundStyle(extraColor))")
            .font(.caption.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .allowsTightening(true)
    }

    /// "GPU 71%  ·  RAM 58%": labels in `text2`, numbers in `text1` (or the heat colour).
    private func inlineStats(_ items: [(label: String?, metric: OrbitWidgetMetric)]) -> some View {
        var line = Text(verbatim: "")
        for (index, item) in items.enumerated() {
            if index > 0 {
                line = Text("\(line)\(Text(verbatim: "  ·  ").foregroundStyle(palette.text3))")
            }
            if let label = item.label {
                line = Text("\(line)\(Text(verbatim: label + " ").foregroundStyle(palette.text2))")
            }
            line = Text("\(line)\(Text(verbatim: entry.formatted(item.metric)).foregroundStyle(valueColor(item.metric)))")
        }
        return line
            .font(.caption.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .allowsTightening(true)
    }

    /// "● Cyberpunk 2077 ……… 144 fps" while a game runs; nothing otherwise, so the rings get the room.
    @ViewBuilder
    private var gameLine: some View {
        if let game {
            HStack(spacing: 6) {
                Circle()
                    .fill(palette.positive)
                    .frame(width: 6, height: 6)
                Text(game)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if hasFPS {
                    Text(verbatim: entry.formatted(.fps))
                        .font(.system(.caption, design: .rounded).weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Large: readings rows and power buttons

    private typealias Reading = (title: String, value: String)

    private func labelled(_ items: [(String, OrbitWidgetMetric)]) -> String {
        items.map { "\($0.0) \(entry.formatted($0.1))" }.joined(separator: " · ")
    }

    private var videoMemory: String {
        guard entry.hasReadings, let used = entry.snapshot?.vramUsed, let total = entry.snapshot?.vramTotal, total > 0 else {
            return entry.formatted(.vramUsed)
        }
        return String(format: "%.1f of %.0f GB", used, total)
    }

    private var network: String { "↓ \(entry.formatted(.networkDownload))  ↑ \(entry.formatted(.networkUpload))" }

    private var disk: String { "↓ \(entry.formatted(.diskRead))  ↑ \(entry.formatted(.diskWrite))" }

    /// Overview: what the rings and their "CPU 62°" captions don't show.
    private var overviewReadings: [Reading] {
        withValues([
            (String(localized: "Power draw"), labelled([("CPU", .cpuPower), ("GPU", .gpuPower)])),
            (String(localized: "Video memory"), videoMemory),
            (String(localized: "Disk"), disk),
            (String(localized: "Network"), network),
        ])
    }

    /// Gaming: the GPU and video memory are in the rings, the FPS is the hero.
    private var gamingReadings: [Reading] {
        withValues([
            (String(localized: "Processor"), "\(entry.formatted(.cpuUsage)) · \(entry.formatted(.cpuTemperature))"),
            (String(localized: "Power draw"), labelled([("CPU", .cpuPower), ("GPU", .gpuPower)])),
            (String(localized: "Memory"), entry.formatted(.ramUsage)),
            (String(localized: "Network"), network),
        ])
    }

    /// Single PC Metric: four rows that don't repeat the chosen reading or its companion.
    private var metricReadings: [Reading] {
        let metric = entry.metric
        let rows: [(Reading, Set<OrbitWidgetMetric>)] = [
            ((String(localized: "Processor"), "\(entry.formatted(.cpuUsage)) · \(entry.formatted(.cpuTemperature))"), [.cpuUsage, .cpuTemperature, .cpuClock, .cpuFan]),
            ((String(localized: "Graphics"), "\(entry.formatted(.gpuUsage)) · \(entry.formatted(.gpuTemperature))"), [.gpuUsage, .gpuTemperature, .gpuFan]),
            ((String(localized: "Memory"), entry.formatted(.ramUsage)), [.ramUsage]),
            ((String(localized: "Power draw"), labelled([("CPU", .cpuPower), ("GPU", .gpuPower)])), [.cpuPower, .gpuPower]),
            ((String(localized: "Video memory"), videoMemory), [.vramUsage, .vramUsed]),
            ((String(localized: "Network"), network), [.networkDownload, .networkUpload]),
            ((String(localized: "Disk"), disk), [.diskRead, .diskWrite]),
        ]
        return Array(withValues(rows.filter { !$0.1.contains(metric) }.map(\.0)).prefix(4))
    }

    private func withValues(_ rows: [Reading]) -> [Reading] {
        guard entry.hasReadings else { return rows }
        let known = rows.filter { $0.value.contains(where: \.isNumber) }
        return known.isEmpty ? rows : known
    }

    private func readings(_ rows: [Reading]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 {
                    Rectangle()
                        .fill(palette.separator)
                        .frame(height: 0.5)
                }
                HStack(spacing: 8) {
                    Text(row.title)
                        .font(.footnote)
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(verbatim: row.value)
                        .font(.system(.footnote, design: .rounded).weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.text1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(minHeight: 28)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Lock and Sleep; Wake first when the reading isn't live (the PC may be off).
    private var actions: some View {
        HStack(spacing: 8) {
            if !isLive {
                OrbitPowerPill(action: .wake, pcID: entry.pc?.id, fullWidth: true)
            }
            OrbitPowerPill(action: .lock, pcID: entry.pc?.id, fullWidth: true)
            OrbitPowerPill(action: .sleep, pcID: entry.pc?.id, fullWidth: true)
        }
    }

    // MARK: No readings

    @ViewBuilder
    private func unavailable(_ message: String) -> some View {
        if entry.isUnreachable {
            OrbitWidgetEmptyState(systemImage: "moon.zzz", title: String(localized: "Offline"),
                                  message: isSmall ? nil : String(localized: "Wake it from here, or open Orbit to reconnect.")) {
                OrbitPowerPill(action: .wake, compact: isSmall, pcID: entry.pc?.id, fullWidth: isSmall)
            }
        } else {
            OrbitWidgetEmptyState(systemImage: message == "Waiting for the PC's sensors" ? "gauge.with.dots.needle.33percent" : "desktopcomputer",
                                  title: message, message: nil)
        }
    }

    // MARK: Lock Screen

    /// The reading for a gauge's centre: the number, with ° for temperatures (the gauge itself shows the share).
    private func compactValue(_ metric: OrbitWidgetMetric) -> String {
        let parts = entry.parts(metric)
        return parts.unit.hasPrefix("°") ? parts.value + "°" : parts.value
    }

    /// A gauge with the reading in the centre and its name in the gap ("CPU"); throughput (no scale) and missing
    /// readings sit on the accessory background instead.
    @ViewBuilder
    private var circular: some View {
        let metric = entry.metric
        if entry.hasReadings, let progress = entry.normalizedProgress(metric) {
            Gauge(value: progress) {
                Text(metric.ringLabel)
            } currentValueLabel: {
                Text(verbatim: compactValue(metric))
                    .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                    .minimumScaleFactor(0.6)
            }
            .gaugeStyle(.accessoryCircular)
            .widgetAccentable()
            .accessibilityLabel("\(metric.title) \(entry.formatted(metric))")
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    if !entry.hasReadings && entry.isUnreachable {
                        Image(systemName: "moon.zzz.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .widgetAccentable()
                    } else {
                        Text(metric.ringLabel)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(verbatim: entry.hasReadings ? compactValue(metric) : "—")
                            .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .widgetAccentable()
                    }
                }
                .padding(6)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(entry.hasReadings ? "\(metric.title) \(entry.formatted(metric))" : String(localized: "PC offline"))
        }
    }

    /// "CPU 26% · 47°" or another reading with its companion, as one line.
    private var readingLine: String {
        let metric = entry.metric
        var parts = ["\(metric.statLabel) \(entry.formatted(metric))"]
        if let temperature = metric.temperature, entry.snapshot?.value(temperature) != nil {
            parts.append(entry.formatted(temperature))
        } else if metric == .fps, let game {
            parts.insert(game, at: 0)
            parts[1] = entry.formatted(.fps)
        }
        return parts.joined(separator: " · ")
    }

    /// The PC name, the reading, and a bar for a load (or the time of an old reading).
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.name)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .widgetAccentable()
            if entry.hasReadings {
                Text(verbatim: readingLine)
                    .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if entry.isStale, let measured = entry.measuredAt {
                    Text("Last reading \(Text(measured, style: .time))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if let progress = progress(entry.metric) {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(palette.accent)
                        .widgetAccentable()
                        .accessibilityHidden(true)
                }
            } else {
                Text(entry.isUnreachable ? String(localized: "Offline · tap to open Orbit") : (entry.message ?? ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inline: some View {
        Group {
            if entry.hasReadings {
                Text(verbatim: readingLine)
            } else {
                Text(entry.isUnreachable ? String(localized: "PC offline") : String(localized: "Open Orbit"))
            }
        }
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Overview · small", as: .systemSmall) {
    OrbitOverviewWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .hotSample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample, isStale: true)
    OrbitPCWidgetEntry(date: Date(), message: "PC offline · open Orbit", isUnreachable: true)
    OrbitPCWidgetEntry(date: Date(), message: "Pair your PC in Orbit")
}

#Preview("Overview · medium", as: .systemMedium) {
    OrbitOverviewWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .idleSample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .hotSample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample, isStale: true)
    OrbitPCWidgetEntry(date: Date(), message: "PC offline · open Orbit", isUnreachable: true)
}

#Preview("Overview · large", as: .systemLarge) {
    OrbitOverviewWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .idleSample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample, isStale: true)
    OrbitPCWidgetEntry(date: Date(), message: "PC offline · open Orbit", isUnreachable: true)
}

#Preview("Gaming · small", as: .systemSmall) {
    OrbitGamingWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .idleSample)
}

#Preview("Gaming · medium", as: .systemMedium) {
    OrbitGamingWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .hotSample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .idleSample)
}

#Preview("Gaming · large", as: .systemLarge) {
    OrbitGamingWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .idleSample)
}

#Preview("Power · small", as: .systemSmall) {
    OrbitPowerWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}

#Preview("Power · medium", as: .systemMedium) {
    OrbitPowerWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}

#Preview("Temperatures · small", as: .systemSmall) {
    OrbitThermalWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .hotSample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .airCooledSample)
}

#Preview("Temperatures · medium", as: .systemMedium) {
    OrbitThermalWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .hotSample)
    OrbitPCWidgetEntry(date: Date(), monochrome: true, snapshot: .hotSample)
}

#Preview("Cooling · small", as: .systemSmall) {
    OrbitCoolingWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}

#Preview("Cooling · medium", as: .systemMedium) {
    OrbitCoolingWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .airCooledSample)
}

#Preview("Storage · small", as: .systemSmall) {
    OrbitStorageWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}

#Preview("Storage · medium", as: .systemMedium) {
    OrbitStorageWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}

#Preview("Network · small", as: .systemSmall) {
    OrbitNetworkWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), snapshot: .idleSample)
}

#Preview("Network · medium", as: .systemMedium) {
    OrbitNetworkWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), snapshot: .sample)
}

#Preview("Metric · small", as: .systemSmall) {
    OrbitMetricWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), metric: .cpuUsage, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), metric: .gpuUsage, snapshot: .hotSample)
    OrbitPCWidgetEntry(date: Date(), metric: .cpuTemperature, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), metric: .fps, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), metric: .vramUsed, snapshot: .sample)
}

#Preview("Metric · medium", as: .systemMedium) {
    OrbitMetricWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), metric: .vramUsage, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), metric: .gpuPower, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), metric: .networkDownload, snapshot: .sample)
}

#Preview("Metric · large", as: .systemLarge) {
    OrbitMetricWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), metric: .gpuUsage, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), metric: .fps, snapshot: .sample)
}

#Preview("Metric · circular", as: .accessoryCircular) {
    OrbitMetricWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), metric: .cpuUsage, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), metric: .gpuTemperature, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), metric: .networkDownload, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), message: "PC offline · open Orbit", isUnreachable: true)
}

#Preview("Metric · rectangular", as: .accessoryRectangular) {
    OrbitMetricWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), metric: .cpuUsage, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), metric: .fps, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), metric: .cpuUsage, snapshot: .sample, isStale: true)
    OrbitPCWidgetEntry(date: Date(), message: "PC offline · open Orbit", isUnreachable: true)
}

#Preview("Metric · inline", as: .accessoryInline) {
    OrbitMetricWidget()
} timeline: {
    OrbitPCWidgetEntry(date: Date(), metric: .cpuUsage, snapshot: .sample)
    OrbitPCWidgetEntry(date: Date(), message: "PC offline · open Orbit", isUnreachable: true)
}
#endif
