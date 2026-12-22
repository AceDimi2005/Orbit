import Foundation
import MoonlightCore

// The stream engine's way to PC Companion's `WS /ws/dualsense` (`Orbit-Windows-Agent/orbit_dualsense.py`): the
// DualSense in the player's hands becomes a wired one on the PC. The messages are the engine's
// (`MoonlightDualSenseLink` in MoonlightCore); this only carries them and says why a connection ended.

final class OrbitDualSenseLink: MoonlightDualSenseLink {
    private let client: OrbitAPIClient
    /// Main queue only.
    private var connection: Connection?

    init(client: OrbitAPIClient) throws {
        self.client = try client.forLongSessions()
    }

    func connect(haptics: Bool, speaker: Bool, events: @escaping @Sendable (MoonlightDualSenseLinkEvent) -> Void) {
        connection?.close()
        connection = nil
        do {
            let new = Connection(client: client, task: try client.dualSenseWebSocket(), events: events)
            connection = new
            new.open(haptics: haptics, speaker: speaker)
        } catch {
            events(.closed(reason: nil, retry: false))
        }
    }

    func send(_ message: Data) { connection?.send(message) }

    func close() {
        connection?.close()
        connection = nil
    }

    deinit { connection?.close() }

    /// Whether a stream uses the link, after asking the PC. Without it a DualSense goes through Sunshine like every other
    /// controller. With "DualSense only", a PC that didn't answer in time gets the benefit of the doubt.
    static func isWorthIt(_ answer: Result<OrbitDualSensePCStatus, Error>, dualSenseOnly: Bool) -> Bool {
        switch answer {
        case .success(let status): return status.ready
        case .failure(let error): return dualSenseOnly && (error as? OrbitError)?.statusCode == nil
        }
    }

    /// The text messages: `ready` once Windows accepted the controller, or why it did not, right before the PC closes.
    struct Notice: Decodable, Equatable {
        var ready: Bool?
        var error: String?
        var code: String?
    }

    /// How a connection ended, for the engine: it tries again after a dropout, not when the PC said no.
    static func ending(notice: Notice?, closeCode: URLSessionWebSocketTask.CloseCode, handshakeStatus: Int?,
                       wasReady: Bool, pinRefused: Bool) -> MoonlightDualSenseLinkEvent {
        if let notice, let error = notice.error {
            // "unplugged" and "internal" can pass: Windows lost the device for a moment.
            return .closed(reason: error, retry: ["unplugged", "internal"].contains(notice.code ?? ""))
        }
        // A certificate that does not match, or a PC Companion without this route (it refuses the handshake).
        if pinRefused { return .closed(reason: nil, retry: false) }
        if !wasReady, let handshakeStatus, handshakeStatus != 101 { return .closed(reason: nil, retry: false) }
        return .closed(reason: nil, retry: ![1002, 1003, 1008, 4001, 4002, 4004].contains(closeCode.rawValue))
    }

    /// One WebSocket. Its callbacks come on the session's queue; `events` hears of its end once, and never after `close`.
    private final class Connection: @unchecked Sendable {
        private let client: OrbitAPIClient
        private let task: URLSessionWebSocketTask
        private let events: @Sendable (MoonlightDualSenseLinkEvent) -> Void
        private let lock = NSLock()
        private var isOver = false
        private var isReady = false
        private var notice: Notice?

        init(client: OrbitAPIClient, task: URLSessionWebSocketTask, events: @escaping @Sendable (MoonlightDualSenseLinkEvent) -> Void) {
            self.client = client
            self.task = task
            self.events = events
            task.maximumMessageSize = 256 * 1024
        }

        private struct Hello: Encodable { var version = 1; var haptics: Bool; var speaker: Bool }

        func open(haptics: Bool, speaker: Bool) {
            task.resume()
            let hello = (try? JSONEncoder().encode(Hello(haptics: haptics, speaker: speaker))) ?? Data()
            task.send(.string(String(decoding: hello, as: UTF8.self))) { [weak self] error in if error != nil { self?.ended() } }
            receive()
        }

        /// A message that cannot be sent needs no answer here: `receive` fails too, and says why.
        func send(_ message: Data) { task.send(.data(message)) { _ in } }

        /// Code 1000 unplugs the controller on the PC at once (a lost connection keeps it for ten seconds).
        func close() {
            lock.lock()
            let wasOver = isOver
            isOver = true
            lock.unlock()
            if !wasOver { task.cancel(with: .normalClosure, reason: nil) }
        }

        private func receive() {
            task.receive { [weak self] result in
                guard let self else { return }
                switch result {
                case .failure: self.ended()
                case .success(let message):
                    self.handle(message)
                    self.receive()
                }
            }
        }

        private func handle(_ message: URLSessionWebSocketTask.Message) {
            switch message {
            case .data(let data):
                if !over { events(.message(data)) }
            case .string(let text):
                guard let notice = try? JSONDecoder().decode(Notice.self, from: Data(text.utf8)) else { return }
                lock.lock()
                self.notice = notice
                let becameReady = notice.ready == true && !isReady && !isOver
                if becameReady { isReady = true }
                lock.unlock()
                if becameReady { events(.ready) }
            @unknown default: break
            }
        }

        private var over: Bool { lock.lock(); defer { lock.unlock() }; return isOver }

        private func ended() {
            lock.lock()
            let wasOver = isOver, notice = notice, wasReady = isReady
            isOver = true
            lock.unlock()
            guard !wasOver else { return }
            let ending = OrbitDualSenseLink.ending(notice: notice, closeCode: task.closeCode,
                                                   handshakeStatus: (task.response as? HTTPURLResponse)?.statusCode,
                                                   wasReady: wasReady, pinRefused: client.pinFailureMessage != nil)
            task.cancel()
            events(ending)
        }
    }
}
