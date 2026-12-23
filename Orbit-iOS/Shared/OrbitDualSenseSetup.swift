import Combine
import Foundation

// The DualSense driver on the PC (`/api/dualsense`, Orbit-Windows-Agent/orbit_dualsense.py): what the PC has, and
// installing or removing it from here. With the driver, a stream's DualSense is a wired one for the PC's games, so
// they send it adaptive triggers and haptics (`OrbitDualSenseLink`). Foundation only, so Tests/ can drive it.

/// `GET /api/dualsense`.
struct OrbitDualSensePCStatus: Decodable, Equatable, Sendable {
    /// This Windows can run the driver.
    var supported = true
    var installed = false
    var version: String?
    /// A stream can use it now.
    var ready = false
    var needsRestart = false
    /// An older driver than Orbit needs: installing again updates it.
    var needsUpdate = false
    /// Somebody plays with it right now.
    var active = false
    /// Controllers Sunshine keeps on the PC for a device that may come back, although nobody streams. A game may
    /// listen to one of them instead of the DualSense; ending Sunshine's session removes them.
    var leftoverControllers = 0
    /// Why it cannot be used, in the PC's own words.
    var reason: String?
    /// Anti-cheat software on the PC that may object to the driver.
    var warning: String?
    var installing = false
    var uninstalling = false
    /// preparing | downloading | waitingForApproval | installing | verifying
    var installStage: String?
    var installError: String?
    var driverName: String?
    var driverVersion: String?
    var driverPage: String?

    init() {}

    private enum CodingKeys: String, CodingKey {
        case supported, installed, version, ready, needsRestart, needsUpdate, active, leftoverControllers, reason, warning, installing, uninstalling
        case installStage, installError, driverName, driverVersion, driverPage
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func flag(_ key: CodingKeys, _ missing: Bool = false) -> Bool { (try? values.decodeIfPresent(Bool.self, forKey: key)) ?? missing }
        func text(_ key: CodingKeys) -> String? { (try? values.decodeIfPresent(String.self, forKey: key)).flatMap { $0.isEmpty ? nil : $0 } }
        supported = flag(.supported, true)
        installed = flag(.installed)
        version = text(.version)
        ready = flag(.ready)
        needsRestart = flag(.needsRestart)
        needsUpdate = flag(.needsUpdate)
        active = flag(.active)
        leftoverControllers = max(0, (try? values.decodeIfPresent(Int.self, forKey: .leftoverControllers)) ?? 0)
        reason = text(.reason)
        warning = text(.warning)
        installing = flag(.installing)
        uninstalling = flag(.uninstalling)
        installStage = text(.installStage)
        installError = text(.installError)
        driverName = text(.driverName)
        driverVersion = text(.driverVersion)
        driverPage = text(.driverPage)
    }

    var isWorking: Bool { installing || uninstalling }

    static func demo(installed: Bool = false) -> OrbitDualSensePCStatus {
        var status = OrbitDualSensePCStatus()
        status.installed = installed
        status.ready = installed
        status.version = installed ? "0.9.8.1" : nil
        status.reason = installed ? nil : "The DualSense driver is not installed on this PC."
        return status
    }
}

protocol OrbitDualSenseService: Sendable {
    func status() async throws -> OrbitDualSensePCStatus
    /// Both wait for the person at the PC to approve Windows' prompt, up to 90 seconds; then the PC answers with
    /// `installing` or `uninstalling` still true.
    func install() async throws -> OrbitDualSensePCStatus
    func uninstall() async throws -> OrbitDualSensePCStatus
}

final class OrbitDualSenseHTTPService: OrbitDualSenseService, @unchecked Sendable {
    static let path = "/api/dualsense"
    private let client: OrbitAPIClient

    init(client: OrbitAPIClient) { self.client = client }

    private struct Empty: Encodable {}

    func status() async throws -> OrbitDualSensePCStatus {
        try JSONDecoder().decode(OrbitDualSensePCStatus.self, from: await client.data(Self.path, timeout: 6))
    }
    func install() async throws -> OrbitDualSensePCStatus { try await client.withTimeout(120).send("\(Self.path)/install", body: Empty()) }
    func uninstall() async throws -> OrbitDualSensePCStatus { try await client.withTimeout(120).send("\(Self.path)/uninstall", body: Empty()) }
}

/// What the "DualSense" page and its row in Stream quality show.
@MainActor
final class OrbitDualSenseSetupModel: ObservableObject {
    enum Availability: Equatable {
        case unknown, checking, available, demo, offline
        /// This PC Companion has no DualSense support yet.
        case olderAgent
        case failed(OrbitStreamDisplayProblem)
    }

    enum Work: Equatable {
        case installing(stage: String?)
        case removing(stage: String?)

        /// Somebody has to press Yes on the PC.
        var waitsForPrompt: Bool {
            switch self {
            case .installing(let stage), .removing(let stage): return stage == "waitingForApproval"
            }
        }

        var title: String {
            switch self {
            case .installing("downloading"): return "Downloading the driver on the PC…"
            case .installing("waitingForApproval"), .removing("waitingForApproval"): return "Waiting for Yes on the PC…"
            case .installing("installing"): return "Installing the driver…"
            case .installing("verifying"): return "Checking the driver…"
            case .installing: return "Getting the PC ready…"
            case .removing: return "Removing the driver…"
            }
        }
    }

    struct Outcome: Equatable {
        var title: String
        var message: String
        var isError: Bool
        /// A failed read ("Couldn't check again"): the next read that works clears it.
        var fromRead = false
    }

    @Published private(set) var availability: Availability = .unknown
    @Published private(set) var status: OrbitDualSensePCStatus?
    @Published private(set) var work: Work?
    @Published var outcome: Outcome?
    @Published private var reads = OrbitStatusReads()
    private(set) var context: OrbitStreamDisplayContext?
    private var loadedAt: Date?
    /// Changes started for an earlier PC never land on this one.
    private var generation = 0
    /// Replaces the companion's HTTP API in Tests/.
    var makeService: (@MainActor () throws -> any OrbitDualSenseService)?
    /// How often the PC is asked how far it is, and how long it may stay silent meanwhile: installing restarts its
    /// USB devices, and a network adapter can be one of them.
    var pollInterval: UInt64 = 1_500_000_000
    var silenceLimit: TimeInterval = 90

    var isRefreshing: Bool { reads.isReading }
    var pcName: String { context?.pcName ?? "your PC" }
    var canChange: Bool { work == nil && status != nil && (availability == .available || availability == .demo) }

    func configure(_ context: OrbitStreamDisplayContext?) {
        guard context?.identity != self.context?.identity else {
            self.context = context
            return
        }
        generation += 1
        _ = reads.select(context?.identity ?? "")
        self.context = context
        status = nil
        outcome = nil
        work = nil
        loadedAt = nil
        guard let context else { availability = .unknown; return }
        availability = context.isDemo ? .demo : (context.isOnline ? .unknown : .offline)
        if context.isDemo { status = .demo() }
    }

    private func service() throws -> any OrbitDualSenseService {
        if let makeService { return try makeService() }
        guard let context else { throw OrbitError(message: "Pair your PC first in My PCs.") }
        return OrbitDualSenseHTTPService(client: try context.makeClient())
    }

    /// Asks the PC (at most every 20 s unless `force`). An installation started elsewhere is followed to its end.
    func load(force: Bool = false) async {
        guard let context, work == nil else { return }
        if context.isDemo { availability = .demo; if status == nil { status = .demo() }; return }
        guard context.isOnline else { availability = .offline; return }
        if !force, availability == .available, let loadedAt, Date().timeIntervalSince(loadedAt) < 20 { return }
        guard let token = reads.begin(force: force) else { return }
        if status == nil { availability = .checking }
        do {
            let service = try service()
            let fetched = try await service.status()
            guard reads.isNewest(token) else { reads.end(token); return }
            reads.applied(token)
            reads.end(token)
            apply(fetched)
            if outcome?.fromRead == true { outcome = nil }
            if fetched.isWorking, work == nil {
                let version = generation
                await follow(service, installs: fetched.installing, version: version)
            }
        } catch {
            defer { reads.end(token) }
            guard reads.isCurrent(token) else { return }
            if OrbitStreamDisplayErrors.isCancellation(error) {
                if status == nil, availability == .checking { availability = .unknown }
                return
            }
            if (error as? OrbitError)?.statusCode == 404 {
                status = nil
                availability = .olderAgent
                return
            }
            let problem = OrbitStreamDisplayErrors.describe(error)
            if status == nil {
                availability = .failed(problem)
            } else {
                outcome = Outcome(title: "Couldn't check again", message: problem.message, isError: true, fromRead: true)
            }
        }
    }

    private func apply(_ fetched: OrbitDualSensePCStatus) {
        status = fetched
        availability = .available
        loadedAt = Date()
    }

    func install() async { await change(installs: true) }
    func remove() async { await change(installs: false) }

    private func change(installs: Bool) async {
        guard canChange, let context else { return }
        outcome = nil
        let version = generation
        if context.isDemo { await pretend(installs: installs, version: version); return }
        let service: any OrbitDualSenseService
        do { service = try self.service() } catch { report(error); return }
        let keepAwake = OrbitLongRequestGuard(reason: installs ? "Installing the DualSense driver on the PC" : "Removing the DualSense driver from the PC")
        defer { keepAwake.end() }
        work = Self.work(installs: installs, stage: nil)
        // The answer comes when it is done; until then the PC is asked how far it is.
        let progress = Task { [weak self, pollInterval] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: pollInterval)
                guard !Task.isCancelled, let now = try? await service.status() else { continue }
                guard let self, !Task.isCancelled, self.generation == version, self.work != nil else { return }
                if now.isWorking { self.work = Self.work(installs: installs, stage: now.installStage) }
            }
        }
        do {
            let answer = installs ? try await service.install() : try await service.uninstall()
            progress.cancel()
            guard version == generation else { return }
            if answer.isWorking {
                apply(answer)
                await follow(service, installs: installs, version: version)
            } else {
                finish(answer, installs: installs)
            }
        } catch {
            progress.cancel()
            guard version == generation else { return }
            if error is URLError {
                // The connection dropped (USB devices restart while it installs): the PC goes on without us.
                await follow(service, installs: installs, version: version)
                return
            }
            work = nil
            report(error)
            if let now = try? await service.status(), version == generation { apply(now) }
        }
    }

    /// Asks the PC until it is done, whoever started it.
    private func follow(_ service: any OrbitDualSenseService, installs: Bool, version: Int) async {
        work = Self.work(installs: installs, stage: status?.installStage)
        var heardAt = Date()
        while version == generation {
            do {
                let now = try await service.status()
                guard version == generation else { return }
                heardAt = Date()
                if !now.isWorking { finish(now, installs: installs); return }
                apply(now)
                work = Self.work(installs: installs, stage: now.installStage)
            } catch {
                guard version == generation else { return }
                if Task.isCancelled || Date().timeIntervalSince(heardAt) > silenceLimit {
                    work = nil
                    loadedAt = nil
                    if !Task.isCancelled { report(error) }
                    return
                }
            }
            try? await Task.sleep(nanoseconds: pollInterval)
        }
    }

    private static func work(installs: Bool, stage: String?) -> Work { installs ? .installing(stage: stage) : .removing(stage: stage) }

    private func finish(_ now: OrbitDualSensePCStatus, installs: Bool) {
        apply(now)
        work = nil
        if let error = now.installError {
            outcome = Outcome(title: installs ? "The driver was not installed" : "The driver was not removed", message: error, isError: true)
        } else if installs, now.needsRestart {
            outcome = Outcome(title: "Restart \(pcName)", message: "The driver is installed. Windows starts it after a restart.", isError: false)
        } else if installs, now.ready {
            outcome = Outcome(title: "\(pcName) is ready", message: "Connect your DualSense to this device and start a stream. Games on the PC then see a wired DualSense.", isError: false)
        } else if installs {
            outcome = Outcome(title: "The driver isn't running yet", message: now.reason ?? "Restart \(pcName), then check again.", isError: true)
        } else if now.installed {
            outcome = Outcome(title: "The driver is still there", message: now.reason ?? "Restart \(pcName), then check again.", isError: true)
        } else {
            outcome = Outcome(title: "Driver removed", message: "Controllers go through Sunshine again.", isError: false)
        }
    }

    private func pretend(installs: Bool, version: Int) async {
        for stage in installs ? ["downloading", "waitingForApproval", "installing"] : ["waitingForApproval"] {
            work = Self.work(installs: installs, stage: stage)
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard version == generation else { return }
        }
        status = .demo(installed: installs)
        work = nil
        outcome = Outcome(title: "Demo mode", message: "Nothing was sent to a PC.", isError: false)
    }

    private func report(_ error: Error) {
        if (error as? OrbitError)?.statusCode == 403 {
            outcome = Outcome(title: "Not approved on the PC", message: "Windows needs a Yes on \(pcName). Nothing was changed.", isError: true)
            return
        }
        let problem = OrbitStreamDisplayErrors.describe(error)
        outcome = Outcome(title: problem.title, message: problem.message, isError: true)
    }
}
