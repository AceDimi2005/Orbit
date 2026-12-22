import BackgroundTasks
import Foundation
import Network
import QuartzCore
import SwiftUI
import Darwin
import Combine
import Security

extension OrbitError: OrbitRequestError {}

// Missing sensors stay optional. An unavailable temperature is never estimated from load.
struct PCMetrics: Codable {
    var hostname: String = "Your PC"
    var agentVersion: String? = nil
    /// Agent 4.5.2+: "stable" or "beta", the PC's "Beta updates" tray setting (OrbitCompanionVersion).
    var updateChannel: String? = nil
    var sensorSource: String? = nil
    var sensorStatus: String? = nil
    var gpuSource: String? = nil
    var networkInterface: String? = nil
    var cpuName: String = "Processor"
    var motherboard: String = "Unavailable"
    var coolerName: String = "Unavailable"
    var isOnline: Bool = false
    var cpuTemp: Double? = nil
    var cpuUsage: Double = 0
    var liquidTemp: Double? = nil
    var gpuName: String = "Graphics"
    var gpuTemp: Double? = nil
    var gpuUsage: Double? = nil
    var gpuPowerWatts: Double? = nil
    var cpuPowerWatts: Double? = nil
    var cpuClockMHz: Double? = nil
    var cpuClockSource: String? = nil
    var cpuFanRPM: Double? = nil
    var gpuFanPercent: Double? = nil
    var diskReadMBps: Double? = nil
    var diskWriteMBps: Double? = nil
    var networkUploadMBps: Double? = nil
    var networkDownloadMBps: Double? = nil
    var vramUsedGB: Double? = nil
    var vramTotalGB: Double? = nil
    var ramUsedGB: Double = 0
    var ramTotalGB: Double = 0
    var ssdUsedTB: Double = 0
    var ssdTotalTB: Double = 0
    var uptimeSeconds: Int = 0
    var activeGame: String? = nil
    var volume: Double = 0
    var isMuted: Bool = false
    var hdrEnabled: Bool? = nil
    /// Agent 4.3+: true while Windows shows the sign-in or lock screen.
    var sessionLocked: Bool? = nil
    var fps: Double? = nil
    var fpsSource: String? = nil
    var fpsUnavailableReason: String? = nil
    var activeGameProcess: String? = nil
    var lastUpdated: String? = nil
    var volumeAvailable: Bool? = nil
    var telemetryAvailable: Bool? = nil
    /// Windows' 30-second warning after Shut Down or Restart from Orbit; nil from older PCs.
    var powerCountdown: OrbitPowerCountdownReport? = nil

    var formattedUptime: String { "\(uptimeSeconds / 3600)h \((uptimeSeconds % 3600) / 60)m" }
    static var demo: PCMetrics {
        var m = PCMetrics()
        m.hostname = "Preview PC"
        // The same parts as the demo's Hardware page (`fetchSpecs`) and the Apple TV demo.
        m.cpuName = "AMD Ryzen 7 7800X3D"
        m.gpuName = "NVIDIA GeForce RTX 4080 SUPER"
        m.isOnline = true
        m.agentVersion = "4.0.0 · preview"; m.sensorSource = "Simulated preview"
        m.sensorStatus = "Simulated temperature readings"; m.gpuSource = "Simulated preview"; m.networkInterface = "Example Ethernet"
        m.cpuTemp = 48; m.cpuUsage = 24; m.gpuTemp = 56; m.gpuUsage = 36
        m.cpuPowerWatts = 58; m.cpuClockMHz = 4250; m.cpuClockSource = "Simulated preview"
        m.cpuFanRPM = 980; m.gpuFanPercent = 42
        m.diskReadMBps = 42.6; m.diskWriteMBps = 12.8
        m.networkUploadMBps = 0.84; m.networkDownloadMBps = 8.6
        m.gpuPowerWatts = 110; m.ramUsedGB = 12.4; m.ramTotalGB = 32
        m.vramUsedGB = 4; m.vramTotalGB = 16; m.ssdUsedTB = 0.68; m.ssdTotalTB = 1.82
        m.uptimeSeconds = 10200; m.volume = 40
        m.activeGame = "Neon Drift"; m.fps = 118; m.fpsSource = "Simulated preview"
        return m
    }
}

/// Short rolling buffers that feed the dashboard sparklines. Only readings the
/// agent actually reported are stored; a missing sensor leaves a gap instead of
/// a fabricated value.
struct MetricHistory: Equatable {
    static let capacity = 40
    var cpuUsage: [Double] = []
    var gpuUsage: [Double] = []
    var fps: [Double] = []
    var cpuPower: [Double] = []
    var gpuPower: [Double] = []
    var ramUsed: [Double] = []
    var vramUsed: [Double] = []
    var cpuTemp: [Double] = []
    var gpuTemp: [Double] = []
    var download: [Double] = []
    var diskRead: [Double] = []
    var cpuClock: [Double] = []

    mutating func append(_ m: PCMetrics) {
        guard m.isOnline, m.telemetryAvailable != false else { return }
        Self.push(&cpuUsage, m.cpuUsage)
        Self.push(&gpuUsage, m.gpuUsage)
        Self.push(&fps, m.fps)
        Self.push(&cpuPower, m.cpuPowerWatts)
        Self.push(&gpuPower, m.gpuPowerWatts)
        Self.push(&ramUsed, m.ramTotalGB > 0 ? m.ramUsedGB : nil)
        Self.push(&vramUsed, m.vramUsedGB)
        Self.push(&cpuTemp, m.cpuTemp)
        Self.push(&gpuTemp, m.gpuTemp)
        Self.push(&download, m.networkDownloadMBps)
        Self.push(&diskRead, m.diskReadMBps)
        Self.push(&cpuClock, m.cpuClockMHz)
    }

    private static func push(_ buffer: inout [Double], _ value: Double?) {
        guard let value, value.isFinite else { buffer.removeAll(); return }
        buffer.append(value)
        if buffer.count > capacity { buffer.removeFirst(buffer.count - capacity) }
    }

    func series(for metric: DashboardMetric) -> [Double] {
        switch metric {
        case .cpuLoad: return cpuUsage
        case .gpuLoad: return gpuUsage
        case .fps: return fps
        case .cpuPower: return cpuPower
        case .gpuPower: return gpuPower
        case .memory: return ramUsed
        case .vram: return vramUsed
        case .cpuTemperature: return cpuTemp
        case .gpuTemperature: return gpuTemp
        case .network: return download
        case .diskActivity: return diskRead
        case .cpuClock: return cpuClock
        default: return []
        }
    }
}

struct PCSpecs: Codable {
    struct CPU: Codable { var name: String?; var manufacturer: String?; var physicalCores: Int?; var logicalCores: Int?; var maxClockMHz: Double? }
    struct Motherboard: Codable { var manufacturer: String?; var model: String?; var biosVersion: String? }
    struct MemoryModule: Codable { var manufacturer: String?; var partNumber: String?; var capacityGB: Double?; var speedMHz: Double?; var slot: String? }
    struct Memory: Codable { var totalGB: Double?; var modules: [MemoryModule] }
    struct GPU: Codable { var name: String?; var driverVersion: String?; var vramGB: Double? }
    struct Disk: Codable { var name: String?; var sizeGB: Double?; var interfaceType: String?; var mediaType: String? }
    struct Volume: Codable { var mountpoint: String?; var fileSystem: String?; var totalGB: Double?; var usedGB: Double? }
    struct NetworkAdapter: Codable { var name: String?; var macAddress: String?; var ipv4Addresses: [String] }
    var hostname: String
    var osName: String?; var osVersion: String?; var architecture: String?
    var cpu: CPU; var motherboard: Motherboard; var memory: Memory
    var gpus: [GPU]; var disks: [Disk]; var volumes: [Volume]; var networkAdapters: [NetworkAdapter]
    var coolerName: String?; var detectedAt: String?; var source: String?
}

struct PCProcess: Codable, Identifiable {
    var pid: Int
    var name: String
    var createTime: Double
    var memoryMB: Double?
    var cpuPercent: Double?
    var gpuPercent: Double? = nil
    var vramMB: Double? = nil
    var sharedGpuMemoryMB: Double? = nil
    var gpuEngine: String? = nil
    var status: String
    var canTerminate: Bool
    /// Agent 4.4+: opaque ID for `GET /api/icons`; nil when the executable has no icon.
    var iconID: String? = nil
    // Local origin is never sent by the agent or reused after switching PCs.
    var originGeneration: Int? = nil
    var id: String { "\(originGeneration ?? -1):\(pid):\(createTime)" }
    private enum CodingKeys: String, CodingKey {
        case pid, name, createTime, memoryMB, cpuPercent, gpuPercent, vramMB, sharedGpuMemoryMB, gpuEngine, status, canTerminate, iconID
    }
}
struct PCProcessList: Decodable {
    var processes: [PCProcess]
    var capturedAt: Double
    var totalCount: Int
    var gpuMetricsAvailable: Bool?
    var gpuMetricsStatus: String?
    var gpuMetricsSource: String?
}

struct PCNetworkConfigResponse: Codable {
    var hostname: String; var ipAddress: String; var subnetMask: String
    var broadcastAddress: String; var macAddress: String; var agentPort: Int
    /// The PC's Tailscale IPv4 addresses (newer agents), offered as its secondary address.
    var tailscaleAddresses: [String]? = nil
}
struct SunshineGame: Identifiable, Codable, Hashable {
    let id: String; let title: String; let genre: String; let iconSymbol: String; let accentHex: String
    var cmd: String? = nil
    var isFavorite: Bool = false
}
/// `/api/sunshine/info`: where Sunshine listens on the PC (agent 4.2+).
struct SunshineInfo: Codable, Equatable {
    var installed: Bool
    var running: Bool
    var httpPort: Int
    var httpsPort: Int
    var webUIPort: Int
    var name: String
    var appCount: Int
    /// Agent 4.3+: it can type pairing PINs into Sunshine (saved web UI login) and start Sunshine.
    var canSubmitPin: Bool? = nil
    var canStart: Bool? = nil
}
enum SmartLaunchStep: String {
    case idle = ""
    case checkingPC = "Checking your PC…"
    case sendingWoL = "Sending Wake-on-LAN…"
    case waitingBoot = "Waiting for the PC agent…"
    case handshaking = "Connecting to the agent…"
    case launchingGame = "Requesting game launch…"
    case streaming = "Opening desktop preview…"
}

// `OrbitError` lives in `Shared/OrbitError.swift` (shared with the app extensions).

/// BGAppRefreshTask plumbing. Registration must happen before the app finishes launching
/// (`OrbitApp.init`); the handler is installed by the view model. iOS schedules the task at
/// its discretion, typically minutes apart, so this is a best-effort refresh, not a timer.
enum OrbitBackgroundRefresh {
    static let identifier = "com.dimitrie.orbit.refresh"
    nonisolated(unsafe) static var handler: (@MainActor () async -> Bool)?

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
            schedule()
            let work = Task { @MainActor in
                // Without a view model (a background launch with no scene yet) only the alerts poll runs.
                let ok: Bool
                if let handler { ok = await handler() } else { ok = await OrbitEventPoller.shared.backgroundCheck() }
                refresh.setTaskCompleted(success: ok)
            }
            refresh.expirationHandler = { work.cancel(); refresh.setTaskCompleted(success: false) }
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// Launch work the first frame doesn't need (iCloud PC sync, Siri's PC names) runs right after the
/// first frame instead of before it. ContentView reports when it appears, which happens while the
/// first frame is prepared; queued work runs on the second display refresh after that, once the frame
/// is on screen, and work queued later on the next refresh. Whatever still waits five seconds after
/// launch runs then anyway: a background launch has no frame to wait for.
@MainActor
enum OrbitAfterFirstFrame {
    private static var pending: [@MainActor () -> Void] = []
    private static var rootViewAppeared = false
    private static var fallbackScheduled = false
    private static var displayLink: CADisplayLink?
    private static var refreshesLeft = 0

    static func run(_ work: @escaping @MainActor () -> Void) {
        pending.append(work)
        if rootViewAppeared { runAfterRefreshes(1) }
        guard !fallbackScheduled else { return }
        fallbackScheduled = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            runPending()
        }
    }

    /// Called from ContentView's `onAppear`.
    static func rootViewDidAppear() {
        guard !rootViewAppeared else { return }
        rootViewAppeared = true
        runAfterRefreshes(2)
    }

    private static func runAfterRefreshes(_ count: Int) {
        guard displayLink == nil, !pending.isEmpty else { return }
        refreshesLeft = count
        let link = CADisplayLink(target: DisplayRefresh.shared, selector: #selector(DisplayRefresh.tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    fileprivate static func displayRefreshed() {
        refreshesLeft -= 1
        if refreshesLeft <= 0 { runPending() }
    }

    private static func runPending() {
        guard !pending.isEmpty else { return }
        displayLink?.invalidate()
        displayLink = nil
        let work = pending
        pending = []
        work.forEach { $0() }
    }

    private final class DisplayRefresh: NSObject {
        static let shared = DisplayRefresh()
        @objc func tick() { MainActor.assumeIsolated { OrbitAfterFirstFrame.displayRefreshed() } }
    }
}

final class WakeOnLANService {
    static func ipv4ForWake(host: String, knownAddress: String) -> String {
        // Bonjour names can disappear when the PC sleeps. Keep the last
        // authenticated adapter address for unicast and broadcast calculation.
        var address = in_addr()
        if inet_pton(AF_INET, host, &address) == 1 { return host }
        return inet_pton(AF_INET, knownAddress, &address) == 1 ? knownAddress : ""
    }
    static func calculateBroadcastAddress(ip: String, subnetMask: String) -> String {
        var addr = in_addr(), mask = in_addr()
        guard inet_pton(AF_INET, ip, &addr) == 1, inet_pton(AF_INET, subnetMask, &mask) == 1 else { return "" }
        var broadcast = in_addr(s_addr: addr.s_addr | ~mask.s_addr)
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &broadcast, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return "" }
        return String(cString: buffer)
    }
    /// Resolves `host` or `host:port` (IPv4 or a DNS / Tailscale MagicDNS name) to socket addresses.
    static func resolve(_ target: String, defaultPort: UInt16) -> [sockaddr_in] {
        var host = target.trimmingCharacters(in: .whitespacesAndNewlines)
        var port = defaultPort
        if let colon = host.lastIndex(of: ":"), host.filter({ $0 == ":" }).count == 1, let parsed = UInt16(host[host.index(after: colon)...]) {
            port = parsed
            host = String(host[..<colon])
        }
        guard !host.isEmpty else { return [] }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        if inet_pton(AF_INET, host, &address.sin_addr) == 1 { return [address] }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return [] }
        defer { freeaddrinfo(first) }
        var results: [sockaddr_in] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor {
            if entry.pointee.ai_family == AF_INET, let raw = entry.pointee.ai_addr {
                raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { resolved in
                    address.sin_addr = resolved.pointee.sin_addr
                    results.append(address)
                }
            }
            cursor = entry.pointee.ai_next
        }
        return results
    }

    /// Sends the magic packet to every address that can plausibly reach the PC: the configured
    /// or calculated subnet broadcast, the PC's own IPv4 (works through a Tailscale subnet router
    /// while the router still knows the PC), the limited broadcast, and an optional relay such
    /// as a router reachable over the VPN.
    static func sendMagicPacket(macAddress: String, pcIP: String, targetBroadcastIP: String, subnetMask: String, port: UInt16, relay: String = "") async throws {
        let cleaned = macAddress.filter { !":-. ".contains($0) }
        guard cleaned.count == 12, port > 0 else { throw OrbitError(message: "Enter a valid MAC address and UDP port (1–65535).") }
        let chars = Array(cleaned)
        var mac: [UInt8] = []
        for i in stride(from: 0, to: 12, by: 2) {
            guard let byte = UInt8(String(chars[i...i + 1]), radix: 16) else { throw OrbitError(message: "The MAC address must contain six hexadecimal pairs.") }
            mac.append(byte)
        }
        guard mac.contains(where: { $0 != 0 }), mac != Array(repeating: 255, count: 6) else { throw OrbitError(message: "Enter your PC network adapter’s MAC address.") }
        let packet = Array(repeating: UInt8(255), count: 6) + Array(repeating: mac, count: 16).flatMap { $0 }
        let socket = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socket >= 0 else { throw OrbitError(message: "Could not open a Wake-on-LAN socket.") }
        defer { Darwin.close(socket) }
        var enabled: Int32 = 1
        guard setsockopt(socket, SOL_SOCKET, SO_BROADCAST, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else { throw OrbitError(message: "Could not enable network broadcast.") }
        let calculated = calculateBroadcastAddress(ip: pcIP, subnetMask: subnetMask)
        let primary = targetBroadcastIP.isEmpty ? calculated : targetBroadcastIP
        guard !primary.isEmpty || !relay.isEmpty else { throw OrbitError(message: "Check the PC IPv4 address and subnet mask.") }
        var targets: [sockaddr_in] = []
        for target in [primary, calculated, pcIP, "255.255.255.255"] where !target.isEmpty { targets += resolve(target, defaultPort: port) }
        if !relay.isEmpty { targets += resolve(relay, defaultPort: port) }
        var sent = false
        var seen = Set<String>()
        for var addr in targets {
            let key = "\(addr.sin_addr.s_addr):\(addr.sin_port)"
            guard seen.insert(key).inserted else { continue }
            for _ in 0..<3 {
                let count = packet.withUnsafeBytes { bytes in
                    withUnsafePointer(to: &addr) { pointer in
                        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.sendto(socket, bytes.baseAddress, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
                sent = sent || count == packet.count
            }
        }
        guard sent else { throw OrbitError(message: "Wake packet could not be sent. Check local network permission and Wi-Fi.") }
    }
}

private enum TokenStore {
    static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "OrbitAgent", kSecAttrAccount as String: "apiToken"]
    static func read() -> String {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data { return String(data: data, encoding: .utf8) ?? "" }
        // Migrate an existing installation without retaining the old shared secret default.
        let old = UserDefaults.standard.string(forKey: "apiToken") ?? ""
        let token = old == "endspec-secret-token" ? "" : old
        save(token); UserDefaults.standard.removeObject(forKey: "apiToken")
        return token
    }
    static func save(_ value: String) {
        let data = Data(value.utf8)
        if SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecItemNotFound {
            var q = query; q[kSecValueData as String] = data; q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }
}

@MainActor
final class OrbitViewModel: ObservableObject {
    @Published var savedPCs = PCProfileStore.load()
    @Published var selectedPCID = UserDefaults.standard.string(forKey: "selectedPCID") ?? ""
    @Published var securePort = (UserDefaults.standard.object(forKey: "securePort") as? Int) ?? 8766 {
        didSet { UserDefaults.standard.set(securePort, forKey: "securePort"); if oldValue != securePort { resetConnection() } }
    }
    @Published var certificateFingerprint = UserDefaults.standard.string(forKey: "certificateFingerprint") ?? "" {
        didSet { UserDefaults.standard.set(certificateFingerprint, forKey: "certificateFingerprint"); if oldValue != certificateFingerprint { resetConnection() } }
    }
    @Published var pcIP = UserDefaults.standard.string(forKey: "pcIP") ?? "" { didSet { UserDefaults.standard.set(pcIP, forKey: "pcIP"); if oldValue != pcIP { pcMAC = ""; wolTargetIP = ""; lastKnownPCIPv4 = "" }; resetConnection() } }
    @Published var agentPort = (UserDefaults.standard.object(forKey: "agentPort") as? Int) ?? 8765 { didSet { UserDefaults.standard.set(agentPort, forKey: "agentPort"); resetConnection() } }
    @Published var apiToken = TokenStore.read() { didSet { TokenStore.save(apiToken); resetConnection() } }
    @AppStorage("wolTargetIP") var wolTargetIP = ""
    @AppStorage("subnetMask") var subnetMask = "255.255.255.0"
    @AppStorage("pcMAC") var pcMAC = ""
    @AppStorage("lastKnownPCIPv4") var lastKnownPCIPv4 = ""
    @AppStorage("wolPort") var wolPort = 9
    @AppStorage("autoCalcBroadcast") var autoCalcBroadcast = true
    @AppStorage("demoMode") var isDemoMode = false
    @AppStorage("autoOpenMoonlight") var autoOpenMoonlight = false
    @AppStorage("hasCompletedOnboarding") var hasCompletedOnboarding = false
    @Published var showOnboarding = false
    @Published var metrics = PCMetrics()
    @Published var history = MetricHistory()
    @Published var specs: PCSpecs?
    @Published var specsError: String?
    @Published var isLoadingSpecs = false
    @Published var componentOverrides: [String: String] = [:]
    @Published var dashboardConfiguration = DashboardConfiguration.balanced {
        didSet { saveDashboardConfiguration() }
    }
    /// The highest watts, frame rate, clock and CPU fan speed this PC has reported: the full mark of the rings
    /// for readings without a natural 100 %. Per PC, on this device only.
    @Published private(set) var readingPeaks = PCReadingPeaks()
    /// The latest values of the HWiNFO sensors on the PC tab, by sensor ID.
    @Published private(set) var sensorReadings: [String: OrbitSensorReading] = [:]
    /// Their last `MetricHistory.capacity` values, for sparklines and the detail chart.
    @Published private(set) var sensorHistory: [String: [Double]] = [:]
    /// Why sensors on the PC tab have no value ("HWiNFO isn't sharing"); nil while they do.
    @Published private(set) var sensorNote: String?
    /// The PC Companion has no small readings route: its full sensor list is read instead.
    private var usesFullSensorList = false
    @Published var widgetToken: String?
    @Published var isLoadingWidgetToken = false
    @Published var widgetSetupError: String?
    @Published var processes: [PCProcess] = []
    /// Windows app icons for process and audio rows, loaded on demand.
    let appIcons = OrbitAppIconStore()
    @Published var isLoadingProcesses = false
    @Published var processesError: String?
    @Published var processActionStatus: String?
    @Published var endingProcessID: Int?
    @Published var lastProcessesUpdated: Date?
    @Published var processGpuStatus: String?
    var connectionID: Int { generation }
    @Published var isWakingUp = false
    @Published var isScanningLAN = false
    @Published var smartLaunchStep: SmartLaunchStep = .idle
    @Published var activeStreamingGame: SunshineGame?
    @Published var isShowingStreamView = false
    @Published var isShowingIPConfigSheet = false
    @Published var statusLog = "Connect your PC to get started"
    @Published var pingMs = 0
    @Published var isDynamicIslandActive = false
    @Published var liveFrameImage: UIImage?
    @Published var isDraggingVolume = false
    @Published var games: [SunshineGame] = []
    @Published var sunshineInfo: SunshineInfo?
    @Published var lastUpdated: Date?
    @Published var streamError: String?
    @Published var liveActivityError: String?
    @Published var isCheckingAgentUpdate = false
    @Published var agentUpdateAvailable = false
    @Published var agentLatestVersion: String?
    /// "stable" or "beta" from the last update check (agent 4.5.2+).
    @Published var agentUpdateChannel: String?
    @Published var agentUpdateMessage: String?
    /// Requests go to the selected PC's secondary address (for example its Tailscale address) because its
    /// LAN address does not answer, or only by a detour. Shown as "Remote"; Wake-on-LAN never follows it.
    @Published private(set) var usingSecondaryAddress = false
    /// Tailscale addresses the agent reported for the selected PC; the first becomes its secondary address (`adoptTailscaleAddress`).
    @Published private(set) var reportedTailscaleAddresses: [String] = []
    /// LAN address or secondary address for the selected PC; `connectionHost()` reads it, `fetchStatus` moves it.
    private var addressRoute = OrbitAddressRoute()
    private var addressProbeRunning = false
    private let pathMonitor = NWPathMonitor()
    /// Windows' 30-second warning after Shut Down or Restart, with Cancel (OrbitPowerCountdown.swift).
    @Published private(set) var powerCountdown = OrbitPowerCountdownTracker()
    @Published private(set) var isCancellingPower = false
    @Published var powerCancelError: String?
    /// The Power sheet (Orbit/Power/PowerSheet.swift), the one place Sleep, Restart and Shut down start from.
    @Published var powerSheet: OrbitPowerSheetRequest?
    private let activity = OrbitLiveActivityCoordinator()
    private var activitySubscription: AnyCancellable?
    private var countdownSubscription: AnyCancellable?
    private var monitoringTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var streamWebSocket: URLSessionWebSocketTask?
    private var secureStreamClient: OrbitAPIClient?
    private lazy var volumeCommands = VolumeCommandQueue { [weak self] value in
        guard let self else { return }
        await self.sendInput("/api/volume", values: ["level": String(Int(value))])
    }
    private var lastVolumeChangeTime: Date = .distantPast
    private var lastSpecsAttempt: Date = .distantPast
    private var lastBonjourRediscovery: Date = .distantPast
    private var cloudObserver: NSObjectProtocol?
    private var settingsSyncObserver: NSObjectProtocol?
    private var hasSynced = false
    private var isRefreshing = false
    private var appActive = true
    private var generation = 0
    private var currentIdentity = ""
    var isConfigured: Bool { !cleanHost().isEmpty && !apiToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (1...65535).contains(agentPort) }
    init() {
        Self.liveModels.add(self)
        showOnboarding = !hasCompletedOnboarding
        // No profile is made from loose connection settings here any more: they may be an untested draft (older
        // versions saved the manual setup fields on every keystroke). A connection that really answers is saved by
        // `refreshMetrics` (`saveCurrentConnection`) the first time it does.
        loadOverrides()
        loadDashboardConfiguration()
        activitySubscription = activity.$isActive.sink { [weak self] value in
            self?.isDynamicIslandActive = value
            OrbitWatchBridge.shared.pushStateToWatch(force: true)
        }
        // Windows' countdown started, ended or was cancelled: the Live Activity shows it right away.
        countdownSubscription = $powerCountdown.map(\.countdown).removeDuplicates().dropFirst().sink { [weak self] _ in
            Task { @MainActor in await self?.updateLiveActivity(force: true) }
        }
        if isDemoMode { metrics = .demo; games = Self.demoGames }
        OrbitWatchBridge.shared.attach(to: self)
        // A duplicate profile may have been folded into another one while loading; follow it.
        if !selectedPCID.isEmpty, !savedPCs.contains(where: { $0.id == selectedPCID }) {
            let host = cleanHost()
            if let match = savedPCs.first(where: { $0.address == host || $0.lastKnownIPv4 == host || $0.bonjourHost == host }) ?? savedPCs.first {
                selectedPCID = match.id; UserDefaults.standard.set(match.id, forKey: "selectedPCID")
            }
        }
        // iCloud and the relay to the Apple TV and Mac wait for the first frame: opening iCloud's
        // key-value store and reading the PC tokens from the Keychain are round trips to the system.
        OrbitAfterFirstFrame.run { [weak self] in self?.startProfileSync() }
        OrbitBackgroundRefresh.handler = { [weak self] in await self?.backgroundRefresh() ?? false }
        syncAddressRoute()
        // Wi-Fi, cellular or a VPN came or went: try the preferred address again right away.
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.addressRoute.networkChanged() }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.dimitrie.orbit.network-path"))
        startMonitoringLoop()
        #if DEBUG
        runLiveActivitySelfTestIfAsked()
        #endif
    }
    /// Every live view model (one per window). Weak: a closed window's model goes away on its own.
    private static let liveModels = NSHashTable<OrbitViewModel>.weakObjects()
    private var isStopped = false

    /// Stops this model's own work for good: the status loop, the desktop preview, the network path monitor and
    /// queued volume changes. App-wide services (the event poller, settings sync) keep running for the next root.
    /// Called when the Classic design toggle rebuilds the root, so the old and new roots never both poll the PC.
    func stop() {
        guard !isStopped else { return }
        isStopped = true
        monitoringTask?.cancel(); monitoringTask = nil
        stopScreenFeed()
        pathMonitor.cancel()
        volumeCommands.cancel()
    }

    /// Stops every window's model, before the root views (and their models) are rebuilt.
    static func stopAll() {
        for model in liveModels.allObjects { model.stop() }
    }

    deinit {
        monitoringTask?.cancel()
        streamTask?.cancel()
        streamWebSocket?.cancel(with: .goingAway, reason: nil)
        pathMonitor.cancel()
        if let cloudObserver { NotificationCenter.default.removeObserver(cloudObserver) }
        if let settingsSyncObserver { NotificationCenter.default.removeObserver(settingsSyncObserver) }
    }
    /// Imports the PCs the Mac and Apple TV published to iCloud, keeps listening for their changes, and
    /// publishes this iPhone's PCs to iCloud, the App Group and the local network. Settings sync starts here too.
    private func startProfileSync() {
        NSUbiquitousKeyValueStore.default.synchronize()
        cloudObserver = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                               object: NSUbiquitousKeyValueStore.default, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.importCloudProfiles() }
        }
        settingsSyncObserver = NotificationCenter.default.addObserver(forName: OrbitSettingsSync.appliedNotification, object: nil,
                                                                      queue: .main) { [weak self] note in
            let keys = note.userInfo?["keys"] as? [String] ?? []
            Task { @MainActor in self?.settingsArrivedFromCloud(keys) }
        }
        // The Watch may already have this iPhone's list from before the import.
        if importCloudProfiles() > 0 { OrbitWatchBridge.shared.pushStateToWatch(force: true) }
        OrbitAppleTVSyncBroadcaster.shared.publishCurrentProfiles()
        OrbitSettingsSync.shared.startOnIPhoneOrIPad()
    }
    /// The overview cards and component names are copied into the model; read them again when iCloud changed them.
    private func settingsArrivedFromCloud(_ keys: [String]) {
        if keys.contains(where: { $0.hasPrefix("hardwareOverrides.") }) { loadOverrides() }
        if keys.contains(where: { $0.hasPrefix("dashboardLayout.v1.") }) { loadDashboardConfiguration() }
    }
    /// The "Sync with iCloud" switch. Turning it back on sends what changed here meanwhile (PCs removed while it
    /// was off included) and takes iCloud's settings and PCs.
    func setCloudSync(_ on: Bool) {
        OrbitCloudSyncSwitch.set(on)
        guard on else { statusLog = "iCloud sync is off on this device"; return }
        NSUbiquitousKeyValueStore.default.synchronize()
        OrbitAppleTVSyncBroadcaster.shared.publishCurrentProfiles()
        if importCloudProfiles() > 0 { OrbitWatchBridge.shared.pushStateToWatch(force: true) }
    }
    private static var demoGames: [SunshineGame] {
        [SunshineGame(id: "demo", title: "Neon Drift", genre: "Simulated preview", iconSymbol: "gamecontroller.fill", accentHex: "5EDBD5")]
    }
    func resetConnection() {
        generation += 1
        appIcons.reset()
        volumeCommands.cancel()
        lastVolumeChangeTime = .distantPast; isDraggingVolume = false
        sensorReadings = [:]; sensorHistory = [:]; sensorNote = nil; usesFullSensorList = false
        metrics = PCMetrics(); history = MetricHistory(); specs = nil; games = []; sunshineInfo = nil; lastUpdated = nil; pingMs = 0
        widgetToken = nil; widgetSetupError = nil
        processes = []; processesError = nil; processActionStatus = nil; lastProcessesUpdated = nil; processGpuStatus = nil
        powerCountdown = OrbitPowerCountdownTracker(); powerCancelError = nil
        hasSynced = false; currentIdentity = ""; lastSpecsAttempt = .distantPast
        statusLog = "Connection settings changed — ready to connect"
        stopScreenFeed(); isShowingStreamView = false; activeStreamingGame = nil; loadOverrides(); loadDashboardConfiguration()
        reportedTailscaleAddresses = []; addressProbeRunning = false
        syncAddressRoute()
        Task { await activity.stop() }
    }
    /// The selected PC's address as saved (its LAN address). It identifies the PC and is where Wake-on-LAN
    /// goes; requests use `connectionHost()`, which can be the secondary address instead.
    func cleanHost() -> String {
        pcIP.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "https://", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    // MARK: Secondary address

    /// The selected PC's secondary address (for example its Tailscale IPv4 or MagicDNS name), or "". Only used
    /// with the certificate-pinned connection: a plain-HTTP token must never cross another network.
    var secondaryHost: String {
        guard hasSecureConnection, !isDemoMode, let profile = savedPCs.first(where: { $0.id == selectedPCID }) else { return "" }
        return OrbitAddressRoute.cleanedSecondary(profile.secondaryAddress ?? "", primary: cleanHost())
    }

    /// Where requests to the selected PC go: its LAN address, or its secondary address while the LAN address does not answer.
    func connectionHost() -> String {
        let primary = cleanHost()
        guard addressRoute.usesSecondary, addressRoute.primary == primary, addressRoute.secondary == secondaryHost else { return primary }
        return addressRoute.secondary
    }

    nonisolated private static func secondaryPathKey(_ pcID: String) -> String { "orbit.secondaryPath.\(pcID)" }

    /// The address `profile` answered on last, for work without the live connection (alerts, also in the background).
    nonisolated static func lastHost(for profile: SavedPC) -> String {
        let secondary = profile.secondaryHost
        guard !secondary.isEmpty, UserDefaults.standard.string(forKey: secondaryPathKey(profile.id)) == secondary else { return profile.address }
        // With Tailscale off since then, only the LAN address can answer.
        if OrbitTailscaleAddress.isTailscale(secondary), OrbitNetworkPath(to: secondary)?.isTailscale != true { return profile.address }
        return secondary
    }

    /// Points the route at the selected PC's addresses. A PC whose addresses changed starts on the path it used
    /// last (remembered per PC), so opening Orbit away from home does not wait for the LAN address first.
    private func syncAddressRoute() {
        let primary = cleanHost(), secondary = secondaryHost
        if addressRoute.primary != primary || addressRoute.secondary != secondary {
            let lastSecondary = UserDefaults.standard.string(forKey: Self.secondaryPathKey(selectedPCID)) ?? ""
            addressRoute = OrbitAddressRoute(primary: primary, secondary: secondary, usesSecondary: !secondary.isEmpty && lastSecondary == secondary)
        }
        if addressRoute.hasSecondary { addressRoute.follow(OrbitNetworkPath(to: primary)) }
        if usingSecondaryAddress != addressRoute.usesSecondary { usingSecondaryAddress = addressRoute.usesSecondary }
    }

    /// `/api/status` over the route in use. Without a secondary address this is the plain request. With one, an
    /// address that does not answer hands over to the other, which is then kept; meanwhile the preferred one (the LAN
    /// address, see `OrbitAddressRoute`) is retried in the background and wins as soon as it answers.
    private func fetchStatus(version: Int) async throws -> Data {
        syncAddressRoute()
        retryPreferredAddressIfDue(version: version)
        guard let second = addressRoute.second else { return try await request("/api/status") }
        let first = addressRoute.first, current = addressRoute.current
        do {
            let data = try await statusData(from: first, timeout: addressRoute.timeout(for: first))
            if first != current, generation == version { useAddress(first) }
            return data
        } catch where OrbitAddressRoute.mayAnswerElsewhere(error) {
            guard generation == version, let data = try? await statusData(from: second, timeout: 6), generation == version else { throw error }
            useAddress(second)
            return data
        }
    }

    private func statusData(from host: String, timeout: TimeInterval) async throws -> Data {
        try await OrbitAPIClient(host: host, port: securePort, token: apiToken, fingerprint: certificateFingerprint)
            .data("/api/status", timeout: timeout)
    }

    private func retryPreferredAddressIfDue(version: Int) {
        guard !addressProbeRunning, let preferred = addressRoute.addressToRetry() else { return }
        addressProbeRunning = true
        let timeout = addressRoute.timeout(for: preferred)
        Task { [weak self] in
            let answered = (try? await self?.statusData(from: preferred, timeout: timeout)) != nil
            guard let self, self.generation == version else { return }
            self.addressProbeRunning = false
            if answered, self.addressRoute.preferred == preferred { self.useAddress(preferred) }
        }
    }

    /// `host` answered: send requests there from now on.
    private func useAddress(_ host: String) {
        guard addressRoute.answered(host) else { return }
        usingSecondaryAddress = addressRoute.usesSecondary
        UserDefaults.standard.set(addressRoute.usesSecondary ? addressRoute.secondary : "", forKey: Self.secondaryPathKey(selectedPCID))
        // The desktop preview socket was opened on the other address.
        if isShowingStreamView { startLiveScreenFeed() }
        OrbitWatchBridge.shared.pushStateToWatch(force: true)
    }
    /// Why a PC without a pinned certificate gets no requests: its token would cross the network in plain HTTP,
    /// and PC Companion 4.7+ refuses plain HTTP anyway. Pairing again (or entering the fingerprint) fixes it.
    static let unpinnedConnectionError = OrbitError(message: "This PC has no verified encrypted connection, so Orbit won't send its token. Pair it again with Find my PC, or add the Certificate SHA-256 from Connection details in the PC Companion's tray menu.", statusCode: 426)
    private func request(_ path: String, method: String = "GET", query: [URLQueryItem] = []) async throws -> Data {
        guard isConfigured else { throw OrbitError(message: "Enter the PC IPv4 address or hostname, agent port and pairing token.") }
        guard hasSecureConnection else { throw Self.unpinnedConnectionError }
        return try await companionClient().data(path, method: method, query: query)
    }

    /// Points the shared icon store at this connection (Task Manager and audio mixer rows).
    func prepareAppIcons() {
        guard !isDemoMode else { appIcons.reset(); return }
        let version = generation
        appIcons.configure(scope: "\(version)") { [weak self] ids in
            guard let self, self.generation == version else { throw CancellationError() }
            let data = try await self.request("/api/icons", query: [URLQueryItem(name: "ids", value: ids.joined(separator: ","))])
            return try JSONDecoder().decode(OrbitAppIconBatch.self, from: data)
        }
    }
    func recalculateBroadcastIfNeeded() {
        let address = WakeOnLANService.ipv4ForWake(host: cleanHost(), knownAddress: lastKnownPCIPv4)
        let calculated = WakeOnLANService.calculateBroadcastAddress(ip: address, subnetMask: subnetMask)
        if autoCalcBroadcast && !calculated.isEmpty { wolTargetIP = calculated }
    }
    func setAppActive(_ active: Bool) {
        guard !isStopped else { return }
        appActive = active
        OrbitEventPoller.shared.setAppActive(active)
        if active { OrbitSettingsSync.shared.appBecameActive() }
        if active { startMonitoringLoop(); if isShowingStreamView { startLiveScreenFeed() } } else {
            monitoringTask?.cancel(); monitoringTask = nil; stopScreenFeed()
            activity.enterBackground()
            if activity.isActive || OrbitNotificationPreferences.needsBackgroundRefresh { OrbitBackgroundRefresh.schedule() }
        }
    }

    /// One poll while iOS runs Orbit in the background (BGAppRefreshTask): checks the selected PC for
    /// alerts the pushes didn't deliver, then refreshes the Live Activity and the widget snapshot cache.
    /// iOS decides when (and whether) this runs.
    func backgroundRefresh() async -> Bool {
        let polledAlerts = await OrbitEventPoller.shared.backgroundCheck()
        guard !isDemoMode, isConfigured, activity.isActive else { return polledAlerts }
        let version = generation
        let start = Date()
        do {
            let data = try await fetchStatus(version: version)
            let decoded = try JSONDecoder().decode(PCMetrics.self, from: data)
            guard generation == version else { return false }
            metrics = decoded
            powerCountdown.apply(OrbitPowerCountdown(decoded.powerCountdown), requestedAt: start)
            lastUpdated = Date()
            await updateLiveActivity(force: true)
            publishWidgetSnapshot(decoded)
            return true
        } catch {
            guard generation == version else { return false }
            metrics.isOnline = false
            powerCountdown.pcUnreachable()
            await updateLiveActivity(force: true)
            return false
        }
    }

    /// Mirrors the agent's `/api/widget/status` shape so widgets can render from the app's reading.
    private func publishWidgetSnapshot(_ m: PCMetrics) {
        guard hasSecureConnection, !selectedPCID.isEmpty, m.isOnline, m.telemetryAvailable != false else { return }
        func number(_ value: Double?) -> Any { value.flatMap { $0.isFinite ? $0 : nil } ?? NSNull() }
        let json: [String: Any] = [
            "pc_name": m.hostname, "timestamp": Date().timeIntervalSince1970, "telemetry_available": true,
            "cpu_usage": number(m.cpuUsage), "gpu_usage": number(m.gpuUsage),
            "ram_usage": m.ramTotalGB > 0 ? number(min(100, max(0, m.ramUsedGB / m.ramTotalGB * 100))) : NSNull(),
            "cpu_temp": number(m.cpuTemp), "gpu_temp": number(m.gpuTemp),
            "vram_used": number(m.vramUsedGB), "vram_total": number(m.vramTotalGB),
            "cpu_power": number(m.cpuPowerWatts), "gpu_power": number(m.gpuPowerWatts), "cpu_clock": number(m.cpuClockMHz),
            "cpu_fan": number(m.cpuFanRPM), "gpu_fan": number(m.gpuFanPercent), "coolant_temp": number(m.liquidTemp),
            "disk_read": number(m.diskReadMBps), "disk_write": number(m.diskWriteMBps),
            "network_download": number(m.networkDownloadMBps), "network_upload": number(m.networkUploadMBps),
            "fps": number(m.fps), "game_name": m.activeGame ?? NSNull()
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return }
        OrbitWidgetConnectionStore.cacheSnapshot(data, for: selectedPCID)
    }
    func startMonitoringLoop() {
        guard !isStopped else { return }
        monitoringTask?.cancel()
        monitoringTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshMetrics()
                do { try await Task.sleep(for: .seconds(2)) } catch { break }
            }
        }
    }
    func setDemoMode(_ enabled: Bool) {
        resetConnection(); isDemoMode = enabled; loadOverrides(); loadDashboardConfiguration()
        if enabled {
            metrics = .demo; games = Self.demoGames; statusLog = "Preview • simulated data"; lastUpdated = Date()
            history = MetricHistory(); for _ in 0..<12 { applyDemoJitter() }
            Task { await fetchSpecs() }
        } else { Task { await refreshMetrics() } }
    }
    func connect() async {
        // Demo mode stays on until a PC is paired (`selectPC`) or the user exits it: Retry on the sample PC wakes it.
        if isDemoMode {
            if metrics.isOnline { await refreshMetrics() } else { await wakePC() }
            return
        }
        hasSynced = false; lastSpecsAttempt = .distantPast
        let version = generation
        // Wait for an existing poll so “Test connection” reports its real result.
        while isRefreshing {
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard generation == version, appActive else { return }
        }
        await refreshMetrics()
        // "Test connection", pairing or switching PCs ended offline: the user just saw it fail.
        if generation == version, !isDemoMode, !metrics.isOnline { OrbitReviewPrompter.shared.noteError() }
    }
    func refreshMetrics() async {
        guard !isRefreshing, appActive else { return }
        if isDemoMode {
            statusLog = "Preview • simulated data"
            applyDemoJitter()
            return
        }
        guard hasCompletedOnboarding || hasSecureConnection else { statusLog = "Choose Find my PC to pair with the code shown on Windows."; return }
        guard isConfigured else { metrics.isOnline = false; statusLog = "Find and pair your PC in My PCs"; return }
        isRefreshing = true; defer { isRefreshing = false }
        let version = generation
        let start = Date()
        do {
            let data = try await fetchStatus(version: version)
            let decoded = try JSONDecoder().decode(PCMetrics.self, from: data)
            guard generation == version, !Task.isCancelled else { return }
            let sliderVolume = metrics.volume
            let wasOnline = metrics.isOnline
            metrics = decoded
            powerCountdown.apply(OrbitPowerCountdown(decoded.powerCountdown), requestedAt: start)
            history.append(decoded)
            recordReadingPeaks(decoded)
            if savedPCs.isEmpty || selectedPCID.isEmpty { saveCurrentConnection() }
            if isDraggingVolume || volumeCommands.isSending || start <= lastVolumeChangeTime || Date().timeIntervalSince(lastVolumeChangeTime) < 2 { metrics.volume = sliderVolume }
            pingMs = max(1, Int(Date().timeIntervalSince(start) * 1000)); lastUpdated = Date()
            statusLog = usingSecondaryAddress ? "Connected • \(connectionHost()) · remote (secondary IP)" : "Connected • \(cleanHost())"
            await updateLiveActivity()
            publishWidgetSnapshot(decoded)
            OrbitWatchBridge.shared.pushStateToWatch()
            await refreshPinnedSensors(version: version)
            guard generation == version, !Task.isCancelled else { return }
            // The real PC answers after being offline or not yet connected: a good moment for the rating prompt.
            if !wasOnline && decoded.isOnline { OrbitReviewPrompter.shared.noteGoodMoment(.connected) }
            if !hasSynced {
                await fetchNetworkConfigFromPC()
                guard generation == version, !Task.isCancelled else { return }
                await fetchSunshineApps()
                guard generation == version, !Task.isCancelled else { return }
                if hasSecureConnection { await prepareWidgetAccess() }
                guard generation == version, !Task.isCancelled else { return }
                hasSynced = true
                OrbitWatchBridge.shared.pushStateToWatch(force: true)
            }
            if specs == nil && Date().timeIntervalSince(lastSpecsAttempt) > 30 { await fetchSpecs() }
        } catch {
            guard generation == version, !Task.isCancelled else { return }
            // A PC that was online stopped answering. (One that is simply off is not an error.)
            if metrics.isOnline { OrbitReviewPrompter.shared.noteError() }
            metrics.isOnline = false; metrics.fps = nil; pingMs = 0
            powerCountdown.pcUnreachable()
            statusLog = (error as? OrbitError)?.message ?? "PC unreachable • check Wi-Fi and Orbit Agent"
            await updateLiveActivity()
            OrbitWatchBridge.shared.pushStateToWatch()
            await rediscoverThroughBonjourIfNeeded()
        }
    }
    /// Demo mode is explicitly simulated, so a gentle drift keeps the preview
    /// gauges and sparklines alive without pretending to be a sensor.
    private func applyDemoJitter() {
        guard isDemoMode, metrics.isOnline else { return }
        // The demo countdown ran out: a demo shutdown ends offline, a restart comes straight back.
        if let countdown = powerCountdown.countdown, !countdown.isRunning() {
            powerCountdown.set(nil)
            if !countdown.isRestart { metrics.isOnline = false; return }
        }
        func drift(_ value: Double, by amount: Double, in range: ClosedRange<Double>) -> Double {
            min(range.upperBound, max(range.lowerBound, value + Double.random(in: -amount...amount)))
        }
        metrics.cpuUsage = drift(metrics.cpuUsage, by: 3, in: 6...92).rounded()
        metrics.gpuUsage = metrics.gpuUsage.map { drift($0, by: 3, in: 10...96).rounded() }
        metrics.fps = metrics.fps.map { drift($0, by: 4, in: 90...144).rounded() }
        metrics.cpuPowerWatts = metrics.cpuPowerWatts.map { drift($0, by: 4, in: 35...110).rounded() }
        metrics.gpuPowerWatts = metrics.gpuPowerWatts.map { drift($0, by: 8, in: 60...280).rounded() }
        metrics.cpuTemp = metrics.cpuTemp.map { drift($0, by: 1, in: 40...70).rounded() }
        metrics.gpuTemp = metrics.gpuTemp.map { drift($0, by: 1, in: 45...75).rounded() }
        metrics.networkDownloadMBps = metrics.networkDownloadMBps.map { max(0.1, drift($0, by: 2.5, in: 0.1...60)) }
        metrics.diskReadMBps = metrics.diskReadMBps.map { max(0.1, drift($0, by: 6, in: 0.1...200)) }
        metrics.uptimeSeconds += 2
        applyDemoSensors()
        history.append(metrics)
        recordReadingPeaks(metrics)
        lastUpdated = Date()
    }
    /// Reads the HWiNFO sensors the PC tab shows (nothing at all without any). A failure only empties those tiles:
    /// the PC itself just answered.
    private func refreshPinnedSensors(version: Int) async {
        let ids = dashboardConfiguration.shownSensorIDs
        guard !ids.isEmpty else {
            if !sensorReadings.isEmpty || sensorNote != nil { sensorReadings = [:]; sensorHistory = [:]; sensorNote = nil }
            return
        }
        do {
            let client = try companionClient()
            var reply: OrbitSensorReadingsReply?
            if !usesFullSensorList { reply = try await OrbitSensorsAPI.readings(client, ids: ids) }
            guard generation == version, !Task.isCancelled else { return }
            if reply == nil {
                usesFullSensorList = true
                let all = try await OrbitSensorsAPI.sensors(client)
                guard generation == version, !Task.isCancelled else { return }
                reply = all.map { OrbitSensorReadingsReply(available: $0.source.hwinfo.available, readings: $0.groups.flatMap(\.readings)) }
            }
            guard let reply else {
                sensorReadings = [:]; sensorHistory = [:]; sensorNote = "Update the PC Companion"
                return
            }
            show(sensors: reply.readings, ids: ids)
            sensorNote = reply.available ? nil : "HWiNFO isn't sharing"
        } catch {
            guard generation == version, !Task.isCancelled else { return }
            sensorReadings = [:]
            sensorNote = "Not reported"
        }
    }

    private func show(sensors: [OrbitSensorReading], ids: [String]) {
        let wanted = Set(ids)
        sensorReadings = Dictionary(sensors.filter { wanted.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var history = sensorHistory.filter { wanted.contains($0.key) }, peaks = readingPeaks, raised = false
        for id in ids {
            // A gap starts the line again, as in `MetricHistory`: no made-up samples.
            guard let value = sensorReadings[id]?.value, value.isFinite else { history[id] = nil; continue }
            history[id] = Array(((history[id] ?? []) + [value]).suffix(MetricHistory.capacity))
            if dashboardConfiguration.pin(id)?.hasOwnScale == false, peaks.record(sensor: id, value) { raised = true }
        }
        sensorHistory = history
        if raised { saveReadingPeaks(peaks) }
    }

    /// What a full ring of this sensor stands for: the highest value seen here or since HWiNFO started.
    func fullScale(of pin: PCSensorPin) -> Double? {
        [readingPeaks.highest(sensor: pin.id), sensorReadings[pin.id]?.max].compactMap { $0 }.filter(\.isFinite).max()
    }

    private func applyDemoSensors() {
        let ids = dashboardConfiguration.shownSensorIDs
        guard !ids.isEmpty else { return }
        let sample = OrbitSensorsSnapshot.demo.groups.flatMap(\.readings).filter { ids.contains($0.id) }
        show(sensors: sample.map { reading in
            var moved = reading
            moved.value = reading.value.map { $0 * Double.random(in: 0.97...1.03) }
            return moved
        }, ids: ids)
    }

    func fetchNetworkConfigFromPC() async {
        guard !isDemoMode else { return }
        let version = generation
        do {
            let info = try JSONDecoder().decode(PCNetworkConfigResponse.self, from: await request("/api/network-info"))
            guard generation == version else { return }
            reportedTailscaleAddresses = (info.tailscaleAddresses ?? []).filter { OrbitAddressRoute.isBareHost($0) }
            adoptTailscaleAddress()
            // Through the secondary address the agent describes the adapter that request arrived on (Tailscale),
            // not the LAN adapter Wake-on-LAN needs: keep the saved LAN address, MAC, mask and broadcast.
            if !usingSecondaryAddress {
                if IPv4Address(info.ipAddress) != nil { lastKnownPCIPv4 = info.ipAddress }
                if !info.macAddress.isEmpty { pcMAC = info.macAddress }
                if !info.subnetMask.isEmpty { subnetMask = info.subnetMask }
                if autoCalcBroadcast && !info.broadcastAddress.isEmpty { wolTargetIP = info.broadcastAddress }
                persistSelectedPC()
                if migrateBonjourAddressIfNeeded(to: info.ipAddress) { return }
            }
            let previouslyEnteredNames = componentOverrides
            let macAddress = usingSecondaryAddress ? pcMAC : info.macAddress
            currentIdentity = macAddress.isEmpty ? info.hostname : macAddress
            let hasSavedNames = UserDefaults.standard.object(forKey: overrideKey) != nil
            loadOverrides()
            loadDashboardConfiguration()
            if !hasSavedNames, !previouslyEnteredNames.isEmpty {
                componentOverrides = previouslyEnteredNames
                UserDefaults.standard.set(previouslyEnteredNames, forKey: overrideKey)
            }
        } catch { if version == generation { statusLog = "Network details unavailable: \(error.localizedDescription)" } }
    }
    /// The PC's Tailscale address becomes its Secondary IP when it has none, so a stream started away from home
    /// finds the PC there. Saved like any edit, so it syncs to the Mac and Apple TV.
    private func adoptTailscaleAddress() {
        guard hasSecureConnection, let index = savedPCs.firstIndex(where: { $0.id == selectedPCID }),
              let address = OrbitTailscaleAddress.secondaryToSave(current: savedPCs[index].secondaryAddress, primary: savedPCs[index].address,
                                                                  reported: reportedTailscaleAddresses,
                                                                  declined: OrbitTailscaleAddress.isDeclined(selectedPCID)) else { return }
        savedPCs[index].secondaryAddress = address
        savedPCs[index].updatedAt = Date().timeIntervalSince1970
        PCProfileStore.save(savedPCs)
        // `persistSelectedPC` also hands the address to the widgets; the Watch gets it with the next state push.
        persistSelectedPC()
        syncAddressRoute()
    }
    /// Profiles paired before 4.2 stored the Bonjour `.local` name as the address. Once the
    /// agent reports the IPv4 address the phone connected through, switch the profile to it
    /// (keeping the name as a fallback) so Wake-on-LAN and VPN access use a real address.
    @discardableResult
    func migrateBonjourAddressIfNeeded(to ipAddress: String) -> Bool {
        let host = cleanHost()
        guard IPv4Address(host) == nil, IPv4Address(ipAddress) != nil,
              let index = savedPCs.firstIndex(where: { $0.id == selectedPCID && $0.address == host }) else { return false }
        savedPCs[index].bonjourHost = host
        savedPCs[index].address = ipAddress
        savedPCs[index].lastKnownIPv4 = ipAddress
        let profile = savedPCs[index]
        PCProfileStore.save(savedPCs)
        statusLog = "Switched \(profile.name) to its IPv4 address \(ipAddress)"
        selectPC(profile, persistCurrent: false)
        return true
    }
    /// When the stored IPv4 stops answering, ask the agent's Bonjour name for its current
    /// address (certificate-pinned, so only the same PC can answer) and move the profile.
    func rediscoverThroughBonjourIfNeeded() async {
        guard !isDemoMode, hasSecureConnection, Date().timeIntervalSince(lastBonjourRediscovery) > 60,
              let profile = savedPCs.first(where: { $0.id == selectedPCID }),
              let name = profile.bonjourHost, !name.isEmpty, name != cleanHost() else { return }
        lastBonjourRediscovery = Date()
        let version = generation
        guard let client = try? OrbitAPIClient(host: name, port: securePort, token: apiToken, fingerprint: certificateFingerprint),
              let info: PCNetworkConfigResponse = try? await client.get("/api/network-info"),
              generation == version, IPv4Address(info.ipAddress) != nil, info.ipAddress != cleanHost(),
              let index = savedPCs.firstIndex(where: { $0.id == profile.id }) else { return }
        savedPCs[index].address = info.ipAddress
        savedPCs[index].lastKnownIPv4 = info.ipAddress
        PCProfileStore.save(savedPCs)
        statusLog = "\(profile.name) moved to \(info.ipAddress) · reconnecting"
        selectPC(savedPCs[index], persistCurrent: false)
    }
    func fetchSpecs() async {
        guard !isLoadingSpecs else { return }
        if isDemoMode {
            specs = PCSpecs(
                hostname: "Preview PC",
                osName: "Windows 11 Pro",
                osVersion: "24H2 (26100)",
                architecture: "64-bit (AMD64)",
                cpu: PCSpecs.CPU(name: "AMD Ryzen 7 7800X3D", manufacturer: "AuthenticAMD", physicalCores: 8, logicalCores: 16, maxClockMHz: 5050),
                motherboard: PCSpecs.Motherboard(manufacturer: "ASUS ROG", model: "STRIX B650E-F GAMING WIFI", biosVersion: "2413"),
                memory: PCSpecs.Memory(totalGB: 32, modules: [
                    PCSpecs.MemoryModule(manufacturer: "G.Skill", partNumber: "F5-6000J3038F16G", capacityGB: 16, speedMHz: 6000, slot: "DIMM A2"),
                    PCSpecs.MemoryModule(manufacturer: "G.Skill", partNumber: "F5-6000J3038F16G", capacityGB: 16, speedMHz: 6000, slot: "DIMM B2")
                ]),
                gpus: [PCSpecs.GPU(name: "NVIDIA GeForce RTX 4080 SUPER", driverVersion: "566.14", vramGB: 16)],
                disks: [PCSpecs.Disk(name: "Samsung SSD 990 PRO 2TB", sizeGB: 1863, interfaceType: "NVMe", mediaType: "SSD")],
                volumes: [PCSpecs.Volume(mountpoint: "C:\\", fileSystem: "NTFS", totalGB: 1862, usedGB: 680)],
                networkAdapters: [PCSpecs.NetworkAdapter(name: "Ethernet 2.5GbE", macAddress: "AA:BB:CC:11:22:33", ipv4Addresses: ["192.168.1.50"])],
                coolerName: "Liquid AIO 360mm",
                detectedAt: ISO8601DateFormatter().string(from: Date()),
                source: "Simulated preview"
            )
            specsError = nil
            return
        }
        isLoadingSpecs = true; specsError = nil; lastSpecsAttempt = Date()
        defer { isLoadingSpecs = false }
        let version = generation
        do {
            let result = try JSONDecoder().decode(PCSpecs.self, from: await request("/api/specs"))
            guard version == generation else { return }; specs = result
        } catch { if version == generation { specsError = "Could not read specifications. Check that the updated Orbit Agent is running." } }
    }
    private var overrideKey: String { "hardwareOverrides.\(isDemoMode ? "preview" : (currentIdentity.isEmpty ? cleanHost() : currentIdentity))" }
    private func loadOverrides() { componentOverrides = UserDefaults.standard.dictionary(forKey: overrideKey) as? [String: String] ?? [:] }
    func setComponentOverride(_ key: String, value: String) {
        let clean = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        if clean.isEmpty { componentOverrides.removeValue(forKey: key) } else { componentOverrides[key] = clean }
        UserDefaults.standard.set(componentOverrides, forKey: overrideKey)
    }
    func componentName(_ key: String, detected: String) -> String { componentOverrides[key] ?? detected }

    private var dashboardHostKey: String {
        "dashboardLayout.v1.\(isDemoMode ? "preview" : "\(cleanHost()):\(agentPort)")"
    }
    private var dashboardKey: String {
        currentIdentity.isEmpty || isDemoMode ? dashboardHostKey : "dashboardLayout.v1.\(currentIdentity)"
    }
    private func saveDashboardConfiguration() {
        var normalized = dashboardConfiguration
        normalized.normalize()
        guard let data = try? JSONEncoder().encode(normalized) else { return }
        UserDefaults.standard.set(data, forKey: dashboardKey)
        // Keep an address alias so the layout is available before the first poll.
        if dashboardKey != dashboardHostKey { UserDefaults.standard.set(data, forKey: dashboardHostKey) }
    }
    private func loadDashboardConfiguration() {
        let data = UserDefaults.standard.data(forKey: dashboardKey) ?? UserDefaults.standard.data(forKey: dashboardHostKey)
        dashboardConfiguration = data.flatMap { try? JSONDecoder().decode(DashboardConfiguration.self, from: $0) } ?? .balanced
        loadReadingPeaks()
    }
    /// Beside the layout, under the same PC key, but never synced: peaks belong to one PC as this device saw it.
    private var readingPeaksKey: String {
        "readingPeaks.v1." + String(dashboardKey.dropFirst("dashboardLayout.v1.".count))
    }
    private func loadReadingPeaks() {
        let data = UserDefaults.standard.data(forKey: readingPeaksKey)
        readingPeaks = data.flatMap { try? JSONDecoder().decode(PCReadingPeaks.self, from: $0) } ?? PCReadingPeaks()
    }
    private func recordReadingPeaks(_ reading: PCMetrics) {
        guard reading.isOnline, reading.telemetryAvailable != false else { return }
        var peaks = readingPeaks
        guard peaks.record(PCRingReading.peakReadings(reading)) else { return }
        saveReadingPeaks(peaks)
    }
    private func saveReadingPeaks(_ peaks: PCReadingPeaks) {
        readingPeaks = peaks
        if let data = try? JSONEncoder().encode(peaks) { UserDefaults.standard.set(data, forKey: readingPeaksKey) }
    }
    func prepareWidgetAccess() async {
        guard !isLoadingWidgetToken else { return }
        guard metrics.isOnline, !isDemoMode else {
            widgetSetupError = "Connect to your PC to prepare read-only widget access."
            return
        }
        isLoadingWidgetToken = true; widgetSetupError = nil
        defer { isLoadingWidgetToken = false }
        let version = generation
        struct Pairing: Decodable { let token: String }
        do {
            let pairing = try JSONDecoder().decode(Pairing.self, from: await request("/api/widget/pairing", method: "POST"))
            guard version == generation else { return }
            guard !pairing.token.isEmpty else { throw OrbitError(message: "The agent did not return a widget access token.") }
            widgetToken = pairing.token
            guard hasSecureConnection, let profile = savedPCs.first(where: { $0.id == selectedPCID }) else {
                throw OrbitError(message: "Pair this PC securely in My PCs to configure widgets automatically.")
            }
            try OrbitWidgetConnectionStore.save(
                id: profile.id,
                name: profile.name,
                host: cleanHost(),
                port: securePort,
                readOnlyToken: pairing.token,
                certificateSHA256: certificateFingerprint,
                controlToken: apiToken,
                macAddress: pcMAC,
                broadcastAddress: wolTargetIP,
                subnetMask: subnetMask,
                wolPort: wolPort,
                lastKnownIPv4: lastKnownPCIPv4,
                secondaryHost: profile.secondaryHost
            )
            try OrbitWidgetConnectionStore.setDefault(id: profile.id)
        } catch {
            if version == generation { widgetSetupError = "Widget access unavailable. Update Orbit Agent and try again. \(error.localizedDescription)" }
        }
    }

    func fetchProcesses() async {
        guard !isLoadingProcesses, appActive else { return }
        guard metrics.isOnline else { processesError = "Connect to your PC to view running processes."; return }
        if isDemoMode {
            processes = [
                PCProcess(pid: 4100, name: "NeonDrift.exe", createTime: 1, memoryMB: 2840, cpuPercent: 14.2, status: "running", canTerminate: false),
                PCProcess(pid: 4200, name: "Example browser.exe", createTime: 2, memoryMB: 620, cpuPercent: 2.8, status: "running", canTerminate: false)
            ]
            processesError = nil; lastProcessesUpdated = Date(); processGpuStatus = "Preview processes · GPU readings unavailable"
            return
        }
        isLoadingProcesses = true
        defer { isLoadingProcesses = false }
        let version = generation
        do {
            let list = try JSONDecoder().decode(PCProcessList.self, from: await request("/api/processes"))
            guard version == generation, !Task.isCancelled else { return }
            processes = list.processes.map { item in
                var process = item; process.originGeneration = version; return process
            }
            lastProcessesUpdated = Date(timeIntervalSince1970: list.capturedAt)
            processGpuStatus = list.gpuMetricsStatus ?? "Update Orbit Agent for per-process GPU readings."
            processesError = nil
        } catch {
            if version == generation, !Task.isCancelled { processesError = "Could not refresh processes. \(error.localizedDescription)" }
        }
    }
    func endProcess(_ process: PCProcess) async {
        guard endingProcessID == nil, metrics.isOnline, !isDemoMode else { return }
        guard process.originGeneration == generation,
              process.canTerminate, processes.contains(where: { $0.id == process.id && $0.canTerminate }) else {
            processesError = "The process list changed. Refresh it and select the application again."
            return
        }
        let version = generation
        endingProcessID = process.pid; processActionStatus = nil; processesError = nil
        defer { endingProcessID = nil }
        do {
            let data = try await request("/api/processes/\(process.pid)/terminate", method: "POST",
                                         query: [URLQueryItem(name: "expectedCreateTime", value: String(process.createTime))])
            guard version == generation else { return }
            struct Result: Decodable { var status: String }
            let result = try JSONDecoder().decode(Result.self, from: data)
            processActionStatus = result.status != "terminated" ? "End task requested for \(process.name). Refresh to check its state." : "Ended \(process.name)."
            await fetchProcesses()
        } catch {
            if version == generation { processesError = "Could not end \(process.name). \(error.localizedDescription)" }
        }
    }

    func fetchSunshineApps() async {
        guard !isDemoMode else { return }
        let version = generation
        do {
            let fetched = try JSONDecoder().decode([SunshineGame].self, from: await request("/api/sunshine/apps"))
            guard version == generation else { return }; games = fetched
        } catch { if version == generation { statusLog = "Could not refresh the Sunshine library: \(error.localizedDescription)" } }
        // Optional on older agents: tells the Moonlight-protocol client which ports Sunshine uses.
        if let data = try? await request("/api/sunshine/info"), let info = try? JSONDecoder().decode(SunshineInfo.self, from: data), version == generation {
            sunshineInfo = info
        }
    }
    func scanLANForPC() async {
        guard !isScanningLAN else { return }
        guard (1...65535).contains(agentPort) else { statusLog = "Enter a valid agent discovery port first."; return }
        let parts = cleanHost().split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) else { statusLog = "Enter an IPv4 address on your PC’s network first (for example 192.168.1.10)."; return }
        let pinned = hasSecureConnection
        guard !pinned || !apiToken.isEmpty else { statusLog = "Enter this PC’s pairing token before finding its verified connection."; return }
        isScanningLAN = true; defer { isScanningLAN = false }
        let prefix = parts.prefix(3).joined(separator: "."), token = apiToken, port = agentPort, version = generation
        let fingerprint = certificateFingerprint, encryptedPort = securePort
        let originalProfileID = savedPCs.first(where: { $0.id == selectedPCID && $0.address == cleanHost() && $0.agentPort == agentPort })?.id
        statusLog = "Searching \(prefix).x…"
        struct Candidate { let address: String; let info: PCNetworkConfigResponse? }
        let candidates: [Candidate] = await withTaskGroup(of: Candidate?.self) { group in
            let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 0.6; c.timeoutIntervalForResource = 0.8
            c.httpCookieStorage = nil; c.urlCredentialStorage = nil
            let scanSession = URLSession(configuration: c); defer { scanSession.invalidateAndCancel() }
            func enqueue(_ i: Int) {
                group.addTask {
                    let address = "\(prefix).\(i)"
                    guard !Task.isCancelled, let discoveryURL = URL(string: "http://\(address):\(port)/api/discover"),
                          let (discoveryData, discoveryResponse) = try? await scanSession.data(from: discoveryURL),
                          (discoveryResponse as? HTTPURLResponse)?.statusCode == 200,
                          discoveryData.count <= 4096,
                          let discovery = try? JSONSerialization.jsonObject(with: discoveryData) as? [String: Any],
                          discovery["service"] as? String == "orbit-agent", !Task.isCancelled else { return nil }
                    // Public discovery is only a hint. Never disclose a pairing
                    // token to a host merely because it claims to be Orbit.
                    guard pinned else { return Candidate(address: address, info: nil) }
                    guard let client = try? OrbitAPIClient(host: address, port: encryptedPort, token: token, fingerprint: fingerprint),
                          var info: PCNetworkConfigResponse = try? await client.get("/api/network-info"),
                          !Task.isCancelled else { return nil }
                    info.ipAddress = address
                    return Candidate(address: address, info: info)
                }
            }
            for i in 1...16 { enqueue(i) }
            var next = 17
            var results: [Candidate] = []
            while let result = await group.next() {
                if let result {
                    if pinned { group.cancelAll(); return [result] }
                    results.append(result)
                }
                if next <= 254 { enqueue(next); next += 1 }
            }
            return results
        }
        guard version == generation, !Task.isCancelled else { return }
        if let found = candidates.first?.info {
            if let originalProfileID {
                persistSelectedPC()
                guard var profile = savedPCs.first(where: { $0.id == originalProfileID }) else { return }
                profile.address = found.ipAddress; profile.macAddress = found.macAddress
                profile.subnetMask = found.subnetMask
                if autoCalcBroadcast { profile.broadcastAddress = found.broadcastAddress }
                savePC(profile, token: token)
            } else {
                pcIP = found.ipAddress; pcMAC = found.macAddress; subnetMask = found.subnetMask
                recalculateBroadcastIfNeeded(); await connect()
            }
        } else if !candidates.isEmpty {
            let addresses = candidates.map(\.address).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let displayed = addresses.prefix(8).joined(separator: ", ")
            let remaining = addresses.count > 8 ? " and \(addresses.count - 8) more" : ""
            statusLog = "Found \(addresses.count) unverified Orbit agent(s): \(displayed)\(remaining). Add the PC in My PCs and copy its certificate fingerprint to connect securely."
        } else {
            statusLog = pinned ? "No agent matched this PC’s certificate on \(prefix).x. Check the PC, secure port and firewall." : "No Orbit agents found on \(prefix).x. Check the PC, discovery port and firewall."
        }
    }
    func wakePC() async {
        guard !isWakingUp else { return }
        if isDemoMode {
            metrics = .demo; powerCountdown.set(nil); statusLog = "Preview • simulated wake"
            history = MetricHistory(); for _ in 0..<12 { applyDemoJitter() }
            return
        }
        guard (1...65535).contains(wolPort) else { statusLog = "Wake port must be between 1 and 65535."; return }
        isWakingUp = true; defer { isWakingUp = false }
        let version = generation
        recalculateBroadcastIfNeeded()
        do {
            let address = WakeOnLANService.ipv4ForWake(host: cleanHost(), knownAddress: lastKnownPCIPv4)
            let relay = savedPCs.first(where: { $0.id == selectedPCID })?.wolRelay ?? ""
            try await WakeOnLANService.sendMagicPacket(macAddress: pcMAC, pcIP: address, targetBroadcastIP: wolTargetIP, subnetMask: subnetMask, port: UInt16(wolPort), relay: relay)
            statusLog = "Wake packet sent • waiting for PC"
            for _ in 0..<15 {
                try await Task.sleep(for: .seconds(2))
                guard generation == version else { return }
                await refreshMetrics()
                guard generation == version else { return }
                if metrics.isOnline { statusLog = "PC connected"; return }
            }
            statusLog = "Wake packet sent, but PC has not responded. Check BIOS, Ethernet settings, and iOS broadcast restrictions. See the setup guide."
            OrbitReviewPrompter.shared.noteError()
        } catch { if generation == version { statusLog = error.localizedDescription; OrbitReviewPrompter.shared.noteError() } }
    }
    /// True when the PC took the command (`statusLog` says why when it didn't).
    @discardableResult
    func sendPowerAction(_ action: String) async -> Bool {
        if isDemoMode {
            // Demo Shut Down and Restart count down like a PC with Windows' 30-second warning.
            if let countdown = OrbitPowerCountdown(action: action, seconds: 30) { powerCountdown.set(countdown); powerCancelError = nil }
            else if action == "sleep" { metrics.isOnline = false }
            if action == "mute" { metrics.isMuted.toggle() }
            if action == "kill_game" { metrics.activeGame = nil; metrics.fps = nil }
            statusLog = "Preview command • \(action)"; return true
        }
        guard metrics.isOnline else { statusLog = "Connect to your PC first."; return false }
        let version = generation
        do {
            let data = try await request("/api/action/\(action)", method: "POST")
            guard generation == version else { return false }
            statusLog = "Command sent • \(action.replacingOccurrences(of: "_", with: " "))"
            await noteActionSent(action, response: data)
            if OrbitReviewPrompter.powerActions.contains(action) { OrbitReviewPrompter.shared.noteGoodMoment(.powerAction) }
            return true
        } catch { if generation == version { statusLog = error.localizedDescription; OrbitReviewPrompter.shared.noteError() }; return false }
    }

    /// After a PC action went through, here or for the Watch. Shut Down and Restart on a PC with
    /// Windows' 30-second warning keep it online (it still answers, so Cancel reaches it) and
    /// count down; otherwise sleep, shutdown and restart take it offline right away.
    /// Returns the countdown, if one started.
    @discardableResult
    func noteActionSent(_ action: String, response: Data) async -> OrbitPowerCountdown? {
        if let countdown = OrbitPowerCountdown(action: action, response: response) {
            powerCountdown.set(countdown)
            powerCancelError = nil
            OrbitWatchBridge.shared.pushStateToWatch(force: true)
            return countdown
        }
        if ["sleep", "shutdown", "restart"].contains(action) {
            metrics.isOnline = false
            await activity.stop()
        }
        return nil
    }

    /// Stops Windows' countdown (`POST /api/power/cancel`). True when nothing is left counting down.
    @discardableResult
    func cancelPowerCountdown() async -> Bool {
        if isDemoMode, powerCountdown.running() != nil { noteCountdownCancelled(); return true }
        guard !isCancellingPower, !isDemoMode, let pending = powerCountdown.running() else { return false }
        isCancellingPower = true
        defer { isCancellingPower = false }
        let version = generation
        do {
            _ = try await request("/api/power/cancel", method: "POST")
            guard generation == version else { return false }
            noteCountdownCancelled()
            statusLog = "\(pending.cancelledMessage) on \(selectedPCName)"
            return true
        } catch let error as OrbitError where error.statusCode == 409 {
            // Nothing waits on the PC any more: cancelled from another device, or at the PC.
            guard generation == version else { return false }
            noteCountdownCancelled()
            return true
        } catch {
            guard generation == version else { return false }
            powerCancelError = "Couldn't cancel: \(error.localizedDescription)"
            return false
        }
    }

    /// The PC said its countdown is gone (Cancel here, or for the Watch).
    func noteCountdownCancelled() {
        powerCountdown.set(nil)
        powerCancelError = nil
        OrbitWatchBridge.shared.pushStateToWatch(force: true)
    }
    func setVolume(_ value: Double) {
        guard value.isFinite, metrics.isOnline, metrics.volumeAvailable != false else { return }
        let level = min(100, max(0, value)).rounded()
        metrics.volume = level
        lastVolumeChangeTime = Date()
        guard !isDemoMode else { return }
        volumeCommands.enqueue(level)
    }
    func updateVolume(_ value: Double) async {
        setVolume(value)
        await volumeCommands.flush()
    }
    private func sendInput(_ path: String, values: [String: String]) async {
        guard !isDemoMode, metrics.isOnline else { return }
        let version = generation
        do { _ = try await request(path, method: "POST", query: values.map { URLQueryItem(name: $0.key, value: $0.value) }) }
        catch { if generation == version { statusLog = "Command failed: \(error.localizedDescription)" } }
    }
    func sendMouseInput(dx: Int = 0, dy: Int = 0, click: String = "", scroll: Int = 0) async { await sendInput("/api/input/mouse", values: ["dx": "\(dx)", "dy": "\(dy)", "click": click, "scroll": "\(scroll)"]) }
    func sendCursorInput(dx: Int = 0, dy: Int = 0, click: String = "", scroll: Int = 0, hscroll: Int = 0, normX: Double? = nil, normY: Double? = nil, drag: String = "") async {
        guard !isDemoMode, metrics.isOnline else { return }
        var values: [String: String] = ["dx": "\(dx)", "dy": "\(dy)", "click": click, "scroll": "\(scroll)", "hscroll": "\(hscroll)", "drag": drag]
        if let normX, let normY {
            values["normX"] = String(format: "%.4f", normX)
            values["normY"] = String(format: "%.4f", normY)
        }
        let version = generation
        do {
            _ = try await request("/api/input/cursor", method: "POST", query: values.map { URLQueryItem(name: $0.key, value: $0.value) })
        } catch {
            // Backwards-compatible fallback for older 4.1.0 PC Companion agents
            if normX == nil && drag.isEmpty {
                await sendMouseInput(dx: dx, dy: dy, click: click, scroll: scroll)
            } else if generation == version {
                statusLog = "Cursor command failed: \(error.localizedDescription)"
            }
        }
    }
    func sendKeyboardInput(text: String = "", key: String = "") async { await sendInput("/api/input/keyboard", values: ["text": text, "key": key]) }
    func sendGamepadButton(_ key: String) async { await sendInput("/api/input/gamepad", values: ["button": key]) }
    func smartLaunch(game: SunshineGame) async {
        guard smartLaunchStep == .idle else { return }
        let version = generation
        activeStreamingGame = game; smartLaunchStep = .checkingPC
        defer { smartLaunchStep = .idle }
        if !metrics.isOnline { smartLaunchStep = .waitingBoot; await wakePC() }
        guard version == generation, !Task.isCancelled else { return }
        guard metrics.isOnline else { statusLog = "Launch stopped: PC is not connected."; return }
        smartLaunchStep = .launchingGame
        if !isDemoMode {
            do { _ = try await request("/api/sunshine/launch", method: "POST", query: [URLQueryItem(name: "app", value: game.title)]) }
            catch { if generation == version { statusLog = "Could not launch: \(error.localizedDescription)" }; return }
        }
        // Streaming is built into Orbit now: the old "Open Moonlight after Launch on PC" setting is gone from
        // Settings, so a value left on from an older version no longer sends people to the Moonlight app.
    }
    func openDesktopPreview() { isShowingStreamView = true }
    func openNativeMoonlight() {
        guard let u = URL(string: "moonlight://") else { return }
        UIApplication.shared.open(u, options: [:]) { [weak self] opened in
            if !opened { Task { @MainActor in self?.statusLog = "Install Moonlight and pair it with Sunshine to stream games." } }
        }
    }
    func startLiveScreenFeed() {
        stopScreenFeed(); streamError = nil
        // Demo: one sample frame of a Windows desktop, so the preview shows what it looks like.
        guard !isDemoMode else { liveFrameImage = OrbitDemoFrame.desktop(); return }
        do {
            guard hasSecureConnection else { throw Self.unpinnedConnectionError }
            let client = try companionClient(); secureStreamClient = client
            let ws = try client.webSocket()
            streamWebSocket = ws; ws.resume()
            streamTask = Task { [weak self] in
                do {
                    while !Task.isCancelled {
                        let message = try await ws.receive()
                        guard !Task.isCancelled else { break }
                        if case .data(let data) = message, let img = UIImage(data: data) { self?.liveFrameImage = img }
                    }
                } catch { if !Task.isCancelled { self?.streamError = "Desktop preview disconnected. Check the PC capture permission and agent." } }
            }
        } catch { streamError = error.localizedDescription }
    }
    private func stopScreenFeed() {
        streamTask?.cancel(); streamTask = nil; streamWebSocket?.cancel(with: .goingAway, reason: nil); streamWebSocket = nil; secureStreamClient = nil; liveFrameImage = nil
    }
    func stopStreaming(putPCToSleep: Bool = false) {
        stopScreenFeed(); isShowingStreamView = false
        if putPCToSleep { Task { await sendPowerAction("sleep") } }
    }
    func toggleDynamicIsland() {
        Task {
            if activity.isActive { await activity.stop() }
            else {
                guard metrics.isOnline else { liveActivityError = "Connect to your PC before starting a Live Activity."; return }
                guard metrics.telemetryAvailable != false else { liveActivityError = "Wait for the agent to collect hardware readings, then try again."; return }
                await activity.start(pcName: metrics.hostname, cpuUsage: metrics.telemetryAvailable == false ? nil : metrics.cpuUsage, gpuUsage: metrics.gpuUsage, ramUsage: metrics.ramTotalGB > 0 ? metrics.ramUsedGB / metrics.ramTotalGB * 100 : nil, fps: metrics.fps, gameName: metrics.activeGame,
                                     vramUsedGB: metrics.vramUsedGB, vramTotalGB: metrics.vramTotalGB,
                                     cpuPowerWatts: metrics.cpuPowerWatts, gpuPowerWatts: metrics.gpuPowerWatts,
                                     focus: dashboardConfiguration.activityFocus.rawValue,
                                     telemetryAvailable: metrics.telemetryAvailable != false,
                                     cpuTemp: metrics.cpuTemp, gpuTemp: metrics.gpuTemp,
                                     pcID: isDemoMode ? nil : selectedPCID, powerCountdown: powerCountdown.visible())
                liveActivityError = activity.lastError
            }
        }
    }
    func updateLiveActivity(force: Bool = false) async {
        guard activity.isActive else { return }
        await activity.update(cpuUsage: metrics.telemetryAvailable == false ? nil : metrics.cpuUsage, gpuUsage: metrics.gpuUsage, ramUsage: metrics.ramTotalGB > 0 ? metrics.ramUsedGB / metrics.ramTotalGB * 100 : nil, fps: metrics.fps, gameName: metrics.activeGame, isConnected: metrics.isOnline,
                              vramUsedGB: metrics.vramUsedGB, vramTotalGB: metrics.vramTotalGB,
                              cpuPowerWatts: metrics.cpuPowerWatts, gpuPowerWatts: metrics.gpuPowerWatts,
                              focus: dashboardConfiguration.activityFocus.rawValue,
                              telemetryAvailable: metrics.telemetryAvailable != false,
                              cpuTemp: metrics.cpuTemp, gpuTemp: metrics.gpuTemp,
                              pcID: isDemoMode ? nil : selectedPCID, powerCountdown: powerCountdown.visible(), force: force)
    }

    func checkPCCompanionUpdate() async {
        guard !isCheckingAgentUpdate else { return }
        isCheckingAgentUpdate = true
        agentUpdateMessage = nil
        defer { isCheckingAgentUpdate = false }
        struct UpdateCheckResponse: Decodable {
            let currentVersion: String?
            let latestVersion: String?
            let updateAvailable: Bool?
            let releaseTitle: String?
            /// Agent 4.5.2+: "stable" or "beta".
            let channel: String?
        }
        if isDemoMode {
            agentLatestVersion = metrics.agentVersion ?? "4.1.0"
            agentUpdateAvailable = false
            agentUpdateMessage = "Up to date (\(agentLatestVersion ?? "4.1.0"))"
            return
        }
        guard metrics.isOnline else {
            agentUpdateMessage = "Connect to your PC first, or check github.com/AceDimi2005/Orbit."
            return
        }
        do {
            let data = try await request("/api/update/check")
            let info = try JSONDecoder().decode(UpdateCheckResponse.self, from: data)
            agentLatestVersion = info.latestVersion
            agentUpdateChannel = info.channel
            agentUpdateAvailable = info.updateAvailable == true
            let installed = info.currentVersion ?? metrics.agentVersion ?? "4.1.0"
            if info.updateAvailable == true {
                let kind = OrbitCompanionVersion.isPrerelease(info.latestVersion) ? "Beta build" : "Update"
                agentUpdateMessage = "\(kind) \(OrbitCompanionVersion.display(info.latestVersion) ?? "") available on GitHub!"
            } else if OrbitCompanionVersion.isPrerelease(installed) && !OrbitCompanionVersion.isBetaChannel(info.channel) {
                // Beta updates were turned off on the PC: it keeps this build until a newer stable one.
                agentUpdateMessage = "PC Companion runs beta build \(OrbitCompanionVersion.display(installed) ?? installed). Beta updates are off, so it stays on it until a newer stable version is out."
            } else {
                agentUpdateMessage = "PC Companion is up to date (\(OrbitCompanionVersion.display(installed) ?? installed))."
            }
        } catch {
            agentUpdateMessage = "Could not check for updates: \(error.localizedDescription)"
        }
    }

    func applyPCCompanionUpdate() async {
        guard !isCheckingAgentUpdate, metrics.isOnline, !isDemoMode else { return }
        isCheckingAgentUpdate = true
        defer { isCheckingAgentUpdate = false }
        struct ApplyResponse: Decodable {
            let status: String?
            let latestVersion: String?
        }
        do {
            let data = try await request("/api/update/apply", method: "POST")
            let result = try JSONDecoder().decode(ApplyResponse.self, from: data)
            agentUpdateAvailable = false
            if result.status == "updated" {
                agentUpdateMessage = "Updated to \(OrbitCompanionVersion.display(result.latestVersion) ?? "latest"). Restart the PC Companion from the Windows tray."
            } else {
                agentUpdateMessage = "Already running the latest version."
            }
        } catch {
            agentUpdateMessage = "Update failed: \(error.localizedDescription)"
        }
    }
}
