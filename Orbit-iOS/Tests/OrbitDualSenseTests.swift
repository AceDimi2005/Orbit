import Foundation
@testable import MoonlightCore

// The DualSense driver's page and the stream's way to it: `--unit` runs the model against a scripted PC, `--live` runs
// the app's requests and one whole connection (engine relay and `OrbitDualSenseLink`) against the agent that
// Tests/check_dualsense_contract.py serves.

func expect(_ condition: Bool, _ what: String, _ detail: @autoclosure () -> String = "") {
    guard !condition else { return }
    print("FAIL: \(what) \(detail())")
    exit(1)
}

/// Answers in order; the last one repeats.
final class ScriptedPC: OrbitDualSenseService, @unchecked Sendable {
    typealias Answer = Result<OrbitDualSensePCStatus, Error>
    private let lock = NSLock()
    private var reads: [Answer]
    private let change: Answer
    private(set) var changes: [String] = []

    init(_ reads: [Answer], change: Answer = .success(OrbitDualSensePCStatus())) { self.reads = reads; self.change = change }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    func status() async throws -> OrbitDualSensePCStatus {
        try locked { reads.count > 1 ? reads.removeFirst() : reads[0] }.get()
    }
    func install() async throws -> OrbitDualSensePCStatus { locked { changes.append("install") }; return try change.get() }
    func uninstall() async throws -> OrbitDualSensePCStatus { locked { changes.append("uninstall") }; return try change.get() }
}

func pc(_ change: (inout OrbitDualSensePCStatus) -> Void = { _ in }) -> OrbitDualSensePCStatus {
    var status = OrbitDualSensePCStatus()
    change(&status)
    return status
}

let ready = pc { $0.installed = true; $0.ready = true; $0.version = "0.9.8.1" }
let missing = pc { $0.reason = "The DualSense driver is not installed on this PC." }

@MainActor
func model(_ service: ScriptedPC, online: Bool = true, demo: Bool = false) -> OrbitDualSenseSetupModel {
    let model = OrbitDualSenseSetupModel()
    model.pollInterval = 5_000_000
    model.silenceLimit = 0.1
    model.makeService = { service }
    model.configure(OrbitStreamDisplayContext(pcID: "pc", pcName: "Test-PC", isDemo: demo, isOnline: online, hasPC: true,
                                              makeClient: { throw OrbitError(message: "no client in this test") }))
    return model
}

@MainActor
func unitChecks() async throws {
    // Decoding: the whole answer, and one with nothing in it.
    let full = """
    {"status": "waitingForApproval", "supported": true, "installed": true, "version": "0.9.7", "ready": false, "needsRestart": true,
     "needsUpdate": true, "active": true, "leftoverControllers": 2, "reason": "Why", "warning": "Anti-cheat", "installing": true, "uninstalling": false,
     "installStage": "downloading", "installError": null, "driverName": "usbip-win2", "driverVersion": "0.9.8.1", "driverPage": "https://x"}
    """
    let decoded = try JSONDecoder().decode(OrbitDualSensePCStatus.self, from: Data(full.utf8))
    expect(decoded.installed && !decoded.ready && decoded.needsRestart && decoded.needsUpdate && decoded.active && decoded.leftoverControllers == 2 && decoded.isWorking
           && decoded.version == "0.9.7" && decoded.reason == "Why" && decoded.warning == "Anti-cheat" && decoded.installStage == "downloading"
           && decoded.installError == nil && decoded.driverVersion == "0.9.8.1", "the PC's whole answer", "\(decoded)")
    let empty = try JSONDecoder().decode(OrbitDualSensePCStatus.self, from: Data("{}".utf8))
    expect(empty == OrbitDualSensePCStatus() && !empty.ready && empty.leftoverControllers == 0, "an empty answer is not ready")

    // Reading: ready, offline, an older agent, no answer.
    var service = ScriptedPC([.success(ready)])
    var page = model(service)
    await page.load()
    expect(page.availability == .available && page.status?.ready == true && page.canChange, "a ready PC", "\(page.availability)")
    page = model(service, online: false)
    await page.load()
    expect(page.availability == .offline && !page.canChange, "an offline PC")
    page = model(ScriptedPC([.failure(OrbitError(message: "Not Found", statusCode: 404))]))
    await page.load()
    expect(page.availability == .olderAgent, "an agent without the route")
    page = model(ScriptedPC([.failure(URLError(.cannotConnectToHost))]))
    await page.load()
    if case .failed = page.availability {} else { expect(false, "a PC that does not answer", "\(page.availability)") }

    // Installing: the answer itself, and an answer that comes before the PC is done.
    service = ScriptedPC([.success(missing)], change: .success(ready))
    page = model(service)
    await page.load()
    await page.install()
    expect(service.changes == ["install"] && page.work == nil && page.status?.ready == true && page.outcome?.isError == false
           && page.outcome?.title == "Test-PC is ready", "installed", "\(String(describing: page.outcome))")
    let waiting = pc { $0.installing = true; $0.installStage = "waitingForApproval" }
    var stages: [OrbitDualSenseSetupModel.Work] = []
    service = ScriptedPC([.success(missing), .success(waiting), .success(pc { $0.installing = true; $0.installStage = "installing" }), .success(ready)],
                         change: .success(waiting))
    page = model(service)
    await page.load()
    let watch = page.$work.sink { if let work = $0, stages.last != work { stages.append(work) } }
    await page.install()
    watch.cancel()
    expect(stages.contains(.installing(stage: "waitingForApproval")) && stages.contains(.installing(stage: "installing")) && page.status?.ready == true
           && page.outcome?.isError == false, "followed until it is done", "\(stages) \(String(describing: page.outcome))")

    // The connection drops while USB restarts: not a failure.
    service = ScriptedPC([.success(missing), .failure(URLError(.networkConnectionLost)), .success(ready)], change: .failure(URLError(.networkConnectionLost)))
    page = model(service)
    await page.load()
    await page.install()
    expect(page.outcome?.isError == false && page.status?.ready == true && page.work == nil, "a dropped connection", "\(String(describing: page.outcome))")
    service = ScriptedPC([.success(missing), .failure(URLError(.timedOut))], change: .failure(URLError(.timedOut)))
    page = model(service)
    await page.load()
    await page.install()
    expect(page.outcome?.isError == true && page.work == nil, "a PC that never comes back", "\(String(describing: page.outcome))")

    // Declined, a failure in the PC's words, a restart, and removing.
    page = model(ScriptedPC([.success(missing)], change: .failure(OrbitError(message: "Declined.", statusCode: 403))))
    await page.load()
    await page.install()
    expect(page.outcome?.title == "Not approved on the PC" && page.outcome?.isError == true && page.canChange, "declined", "\(String(describing: page.outcome))")
    page = model(ScriptedPC([.success(missing)], change: .success(pc { $0.installError = "The download failed." })))
    await page.load()
    await page.install()
    expect(page.outcome?.message == "The download failed.", "the PC's own words", "\(String(describing: page.outcome))")
    page = model(ScriptedPC([.success(missing)], change: .success(pc { $0.installed = true; $0.needsRestart = true })))
    await page.load()
    await page.install()
    expect(page.outcome?.title == "Restart Test-PC" && page.outcome?.isError == false, "a restart", "\(String(describing: page.outcome))")
    service = ScriptedPC([.success(ready)], change: .success(missing))
    page = model(service)
    await page.load()
    await page.remove()
    expect(service.changes == ["uninstall"] && page.outcome?.title == "Driver removed" && page.status?.installed == false, "removed")

    // Started from another device: followed to its end.
    page = model(ScriptedPC([.success(waiting), .success(waiting), .success(ready)]))
    await page.load()
    expect(page.status?.ready == true && page.work == nil && page.outcome?.title == "Test-PC is ready", "an installation started elsewhere")

    // Demo mode never asks a PC.
    service = ScriptedPC([.failure(URLError(.badURL))], change: .failure(URLError(.badURL)))
    page = model(service, demo: true)
    await page.load()
    await page.install()
    expect(service.changes.isEmpty && page.status?.ready == true && page.outcome?.title == "Demo mode", "demo mode")

    // How a connection ended.
    func ending(_ code: String? = nil, close: Int = 0, handshake: Int? = 101, ready: Bool = true, pin: Bool = false) -> MoonlightDualSenseLinkEvent {
        OrbitDualSenseLink.ending(notice: code.map { OrbitDualSenseLink.Notice(ready: nil, error: "Why", code: $0) },
                                  closeCode: URLSessionWebSocketTask.CloseCode(rawValue: close) ?? .invalid, handshakeStatus: handshake, wasReady: ready, pinRefused: pin)
    }
    for code in ["driverMissing", "replaced", "unsupported", "badHello", "badInput"] {
        expect(ending(code) == .closed(reason: "Why", retry: false), "\(code) is final")
    }
    for code in ["unplugged", "internal"] { expect(ending(code) == .closed(reason: "Why", retry: true), "\(code) can pass") }
    expect(ending() == .closed(reason: nil, retry: true), "a dropout can pass")
    expect(ending(handshake: nil, ready: false) == .closed(reason: nil, retry: true), "a PC that did not answer yet")
    expect(ending(handshake: 403, ready: false) == .closed(reason: nil, retry: false), "an agent without the route")
    expect(ending(handshake: nil, ready: false, pin: true) == .closed(reason: nil, retry: false), "another certificate")

    // Whether a stream tries it at all, after asking the PC.
    var ready = OrbitDualSensePCStatus()
    let missing = ready
    ready.ready = true
    let silent = OrbitError(message: "No answer."), older = OrbitError(message: "Not found.", statusCode: 404)
    for only in [false, true] {
        expect(OrbitDualSenseLink.isWorthIt(.success(ready), dualSenseOnly: only), "the driver is there")
        expect(!OrbitDualSenseLink.isWorthIt(.success(missing), dualSenseOnly: only), "no driver: Sunshine has the controller, whatever the switch says")
        expect(!OrbitDualSenseLink.isWorthIt(.failure(older), dualSenseOnly: only), "an older PC Companion")
        expect(OrbitDualSenseLink.isWorthIt(.failure(silent), dualSenseOnly: only) == only, "a PC that did not answer in time")
    }
    print("PASS: the DualSense page's model, when a stream uses it and the reasons a connection ends")
}

// MARK: - Against the agent

func printed(_ value: [String: Any]) {
    let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data()
    print(String(decoding: data, as: UTF8.self))
}

/// One whole connection: `seconds` of a stick that moves with every tick, with Cross held.
@MainActor
func play(_ link: OrbitDualSenseLink, seconds: Double) async {
    final class Heard: @unchecked Sendable {
        let lock = NSLock()
        var haptics = 0, speaker = 0, restarts = 0, first: [Int16] = []
        func add(_ message: MoonlightDualSenseMessage) {
            lock.lock(); defer { lock.unlock() }
            switch message {
            case .haptics(let samples): haptics += samples.count / 2; if first.isEmpty { first = Array(samples.prefix(4)) }
            case .speaker(let samples, let restart): speaker += samples.count / 2; restarts += restart ? 1 : 0
            case .state: break
            }
        }
    }
    let heard = Heard()
    var step = 0, statuses: [String] = [], effects: [String] = [], reason: String?
    let started = Date()
    var wiredAfter: Double?
    let relay = MoonlightDualSenseRelay(link: link, haptics: true, speaker: true, input: {
        step += 1
        var input = MoonlightDualSenseInput()
        input.buttons = .cross
        input.sticks[0] = UInt8(truncatingIfNeeded: step)
        return input
    }, sound: { heard.add($0) }, apply: { state in
        if case .weapon(let start, let end, let strength) = state.rightTrigger { effects.append(String(format: "weapon %.0f-%.0f %.2f", start * 9, end * 9, strength)) }
    }, changed: { status in
        switch status {
        case .unused: statuses.append("unused")
        case .connecting: statuses.append("connecting")
        case .wired: statuses.append("wired"); wiredAfter = Date().timeIntervalSince(started)
        case .fallback(let why): statuses.append("fallback"); reason = why
        case .unavailable(let why, _): statuses.append("unavailable"); reason = why
        }
    })
    relay.start()
    let deadline = Date().addingTimeInterval(8)
    while !statuses.contains("wired"), !statuses.contains("fallback"), Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
    let decided = Date().timeIntervalSince(started)
    if statuses.contains("wired") { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
    relay.stop()
    try? await Task.sleep(nanoseconds: 300_000_000)
    printed(["statuses": statuses, "reason": reason ?? NSNull(), "wiredAfter": wiredAfter ?? NSNull(), "decidedAfter": decided, "effects": effects,
             "haptics": heard.haptics, "speaker": heard.speaker, "restarts": heard.restarts, "first": heard.first.map(Int.init), "sent": step])
}

@main
struct Checks {
    static func main() async throws {
        let arguments = CommandLine.arguments
        if arguments.contains("--unit") { try await unitChecks(); return }
        guard arguments.count >= 6, arguments[1] == "--live", let port = Int(arguments[2]) else { print("usage: --unit | --live port token fingerprint command"); exit(2) }
        let client = try OrbitAPIClient(host: "127.0.0.1", port: port, token: arguments[3], fingerprint: arguments[4])
        let service = OrbitDualSenseHTTPService(client: client)
        func shown(_ status: OrbitDualSensePCStatus) -> [String: Any] {
            ["ready": status.ready, "installed": status.installed, "active": status.active, "version": status.version ?? NSNull(), "reason": status.reason ?? NSNull(),
             "warning": status.warning ?? NSNull(), "installing": status.installing, "stage": status.installStage ?? NSNull(), "driver": status.driverName ?? NSNull()]
        }
        do {
            switch arguments[5] {
            case "status": printed(shown(try await service.status()))
            case "install": printed(shown(try await service.install()))
            case "uninstall": printed(shown(try await service.uninstall()))
            case "play": await play(try OrbitDualSenseLink(client: client), seconds: arguments.count > 6 ? Double(arguments[6]) ?? 2 : 2)
            default: print("unknown command"); exit(2)
            }
        } catch let error as OrbitError {
            printed(["error": error.message, "status": error.statusCode ?? NSNull()])
        }
    }
}
