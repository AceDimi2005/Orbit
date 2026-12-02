import CryptoKit
import Foundation
import Network

// Sending saved PCs (with their tokens) from the iPhone to an Apple TV or Mac on the same network.
//
// Security review, Dec 2026: the iPhone used to advertise `_orbit-iphone._tcp` all the time and hand the raw
// JSON, tokens included, to anyone who connected. Now:
// - the iPhone advertises only while its "Send PCs to Apple TV" screen is open (`OrbitPCTransferSender`);
// - both sides agree on keys with X25519. The iPhone first commits to its key (a SHA-256 hash it sends before
//   seeing the receiver's key), so a man in the middle cannot try keys until the codes collide;
// - the receiver shows a 6-digit code derived from the shared secret and the whole exchange; the user types it
//   on the iPhone, which sends nothing unless it matches the iPhone's own code;
// - the PCs travel in one AES-GCM box whose key comes from HKDF(shared secret + code), bound to the exchange.
//
// Frames are a 4-byte big-endian length and a JSON `OrbitPCTransferMessage`:
//   iPhone → receiver  {"type":"commit","v":2,"commitment":b64}
//   receiver → iPhone  {"type":"hello","v":2,"name":"Living Room","publicKey":b64}
//   iPhone → receiver  {"type":"key","publicKey":b64}           (receiver checks the commitment, shows the code)
//   iPhone → receiver  {"type":"payload","box":b64}             (only after the user typed the matching code)
//   receiver → iPhone  {"type":"done","count":n}

enum OrbitPCTransfer {
    static let serviceType = "_orbit-iphone._tcp"
    static let version = 2
    static let maxFrameBytes = 512 * 1024
    /// The iPhone keeps at most this many receivers waiting for a code; more connections are closed.
    static let maxWaitingReceivers = 4
    /// A receiver must say hello this soon after connecting, or its slot is freed.
    static let helloTimeout: TimeInterval = 5
    /// A receiver showing a code is dropped after this long without the code being typed.
    static let waitingLifetime: TimeInterval = 120
    /// Connections one `start()` accepts. Each one is a fresh guess at the 6-digit code for an attacker in the middle,
    /// so the count is capped; past half of it each new connection also waits a little longer.
    static let maxAttempts = 16

    /// The receiver's name as both sides put it in the transcript: one line, trimmed, at most 60 characters.
    /// The sender and the receiver must use the same name, or the code and the key won't match.
    static func cleanName(_ name: String?) -> String {
        let trimmed = (name ?? "").filter { !$0.isNewline }.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "Apple TV" : String(trimmed.prefix(60))
    }
    static let codeLength = 6

    private static let label = Data("Orbit PC transfer v2".utf8)

    static func commitment(phoneKey: Data) -> Data {
        Data(SHA256.hash(data: label + Data("commit".utf8) + phoneKey))
    }

    /// Everything both sides saw, so the code and the box key change if any of it was swapped.
    static func transcript(commitment: Data, receiverKey: Data, receiverName: String, phoneKey: Data) -> Data {
        var hasher = SHA256()
        for part in [label, commitment, receiverKey, Data(receiverName.utf8), phoneKey] {
            withUnsafeBytes(of: UInt32(part.count).bigEndian) { hasher.update(bufferPointer: $0) }
            hasher.update(data: part)
        }
        return Data(hasher.finalize())
    }

    static func code(shared: SharedSecret, transcript: Data) -> String {
        let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: transcript,
                                                 sharedInfo: Data("Orbit PC transfer code v2".utf8), outputByteCount: 8)
        let value = key.withUnsafeBytes { raw in raw.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) } }
        let digits = String(value % 1_000_000)
        return String(repeating: "0", count: codeLength - digits.count) + digits
    }

    static func boxKey(shared: SharedSecret, code: String, transcript: Data) -> SymmetricKey {
        let material = shared.withUnsafeBytes { Data($0) } + Data(code.utf8)
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: material), salt: transcript,
                                      info: Data("Orbit PC transfer key v2".utf8), outputByteCount: 32)
    }

    static func seal(_ items: [OrbitSyncedPCItem], key: SymmetricKey, transcript: Data) throws -> Data {
        let box = try AES.GCM.seal(try JSONEncoder().encode(items), using: key, authenticating: transcript)
        guard let combined = box.combined else { throw CryptoKitError.incorrectParameterSize }
        return combined
    }

    static func open(_ box: Data, key: SymmetricKey, transcript: Data) throws -> [OrbitSyncedPCItem] {
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: box), using: key, authenticating: transcript)
        return try JSONDecoder().decode([OrbitSyncedPCItem].self, from: plain)
    }

    /// The digits of what the user typed ("123 456" → "123456").
    static func normalizedCode(_ typed: String) -> String {
        String(typed.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) && $0.isASCII }.map(Character.init))
    }

    /// Constant-time comparison of two 6-digit codes.
    static func codesMatch(_ typed: String, _ expected: String) -> Bool {
        let a = Array(normalizedCode(typed).utf8), b = Array(expected.utf8)
        guard a.count == codeLength, b.count == codeLength else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

struct OrbitPCTransferMessage: Codable, Sendable {
    var type: String
    var v: Int? = nil
    var commitment: String? = nil
    var name: String? = nil
    var publicKey: String? = nil
    var box: String? = nil
    var count: Int? = nil
}

/// A TCP connection that sends and receives length-prefixed JSON messages.
final class OrbitPCTransferLink: @unchecked Sendable {
    let connection: NWConnection

    init(_ connection: NWConnection) { self.connection = connection }

    func send(_ message: OrbitPCTransferMessage, completion: (@Sendable (Bool) -> Void)? = nil) {
        guard let body = try? JSONEncoder().encode(message), body.count <= OrbitPCTransfer.maxFrameBytes else {
            completion?(false)
            return
        }
        var frame = Data()
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { frame.append(contentsOf: $0) }
        frame.append(body)
        connection.send(content: frame, completion: .contentProcessed { error in completion?(error == nil) })
    }

    /// The next message, or nil when the connection closed or sent something that is not a message.
    func receive(_ handler: @escaping @Sendable (OrbitPCTransferMessage?) -> Void) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [connection] header, _, _, error in
            guard error == nil, let header, header.count == 4 else { return handler(nil) }
            let length = header.reduce(0) { ($0 << 8) | Int($1) }
            guard length > 0, length <= OrbitPCTransfer.maxFrameBytes else { return handler(nil) }
            connection.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, error in
                guard error == nil, let body, body.count == length,
                      let message = try? JSONDecoder().decode(OrbitPCTransferMessage.self, from: body) else { return handler(nil) }
                handler(message)
            }
        }
    }

    func cancel() { connection.cancel() }
}

/// iPhone side. Advertises `_orbit-iphone._tcp` only between `start()` and `stop()`, which the
/// "Send PCs to Apple TV" screen calls when it appears and disappears.
final class OrbitPCTransferSender: @unchecked Sendable {
    struct Receiver: Identifiable, Equatable, Sendable {
        let id: UUID
        let name: String
    }

    enum Event: Sendable {
        /// Listening; the port is for tests that connect without Bonjour.
        case listening(port: UInt16?)
        /// Receivers that show a code right now.
        case waiting([Receiver])
        case sent(to: String, count: Int)
        case codeDidNotMatch
        case failed(String)
    }

    private final class Session: @unchecked Sendable {
        let id = UUID()
        let link: OrbitPCTransferLink
        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        var name = ""
        var code: String?
        var boxKey: SymmetricKey?
        var transcript = Data()
        var isSending = false
        init(link: OrbitPCTransferLink) { self.link = link }
    }

    private let queue = DispatchQueue(label: "com.dimitrie.orbit.pc-transfer.send")
    private let serviceName: String
    private let advertises: Bool
    private let onEvent: @Sendable (Event) -> Void
    private var listener: NWListener?
    private var sessions: [UUID: Session] = [:]
    private var attempts = 0

    /// `advertises: false` (tests) listens on a port without announcing it.
    init(serviceName: String = "Orbit", advertises: Bool = true, onEvent: @escaping @Sendable (Event) -> Void) {
        self.serviceName = serviceName
        self.advertises = advertises
        self.onEvent = onEvent
    }

    func start() {
        queue.async { [self] in
            guard self.listener == nil else { return }
            self.attempts = 0
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = false
            guard let listener = try? NWListener(using: parameters) else {
                self.onEvent(.failed(String(localized: "Orbit couldn't listen on the local network.")))
                return
            }
            if self.advertises {
                listener.service = NWListener.Service(name: self.serviceName, type: OrbitPCTransfer.serviceType)
            }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self else { return }
                switch state {
                case .ready: self.onEvent(.listening(port: listener?.port?.rawValue))
                case .failed:
                    self.onEvent(.failed(String(localized: "Orbit couldn't use the local network. Check Local Network access for Orbit in Settings.")))
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.start(queue: self.queue)
            self.listener = listener
        }
    }

    /// Stops advertising and drops every receiver, which then shows that the iPhone stopped sending.
    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            for session in self.sessions.values { session.link.cancel() }
            self.sessions = [:]
        }
    }

    /// Sends `items` to the receiver whose code is `typedCode`. Nothing is sent when no code matches.
    func send(code typedCode: String, items: [OrbitSyncedPCItem]) {
        queue.async {
            guard let session = self.sessions.values.first(where: { session in
                guard let code = session.code, !session.isSending else { return false }
                return OrbitPCTransfer.codesMatch(typedCode, code)
            }), let key = session.boxKey, let box = try? OrbitPCTransfer.seal(items, key: key, transcript: session.transcript) else {
                self.onEvent(.codeDidNotMatch)
                return
            }
            session.isSending = true
            session.link.send(OrbitPCTransferMessage(type: "payload", box: box.base64EncodedString()))
        }
    }

    private func accept(_ connection: NWConnection) {
        guard listener != nil, sessions.count < OrbitPCTransfer.maxWaitingReceivers,
              attempts < OrbitPCTransfer.maxAttempts else {
            connection.cancel()
            return
        }
        attempts += 1
        if attempts == OrbitPCTransfer.maxAttempts {
            onEvent(.failed(String(localized: "Too many devices tried to connect. Leave this screen and open it again to send your PCs.")))
        }
        let session = Session(link: OrbitPCTransferLink(connection))
        sessions[session.id] = session
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.begin(session)
            case .failed, .cancelled: self.queue.async { self.end(session) }
            default: break
            }
        }
        // Past half the attempts, each new connection starts a little later (0.5 s more each time).
        let delay = max(0, Double(attempts - OrbitPCTransfer.maxAttempts / 2)) * 0.5
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.sessions[session.id] != nil else { return connection.cancel() }
            connection.start(queue: self.queue)
        }
        // An idle socket that never says hello doesn't keep its slot.
        queue.asyncAfter(deadline: .now() + delay + OrbitPCTransfer.helloTimeout) { [weak self] in
            guard let self, self.sessions[session.id] != nil, session.code == nil else { return }
            session.link.cancel()
            self.end(session)
        }
    }

    private func begin(_ session: Session) {
        let phoneKey = session.privateKey.publicKey.rawRepresentation
        let commitment = OrbitPCTransfer.commitment(phoneKey: phoneKey)
        session.link.send(OrbitPCTransferMessage(type: "commit", v: OrbitPCTransfer.version, commitment: commitment.base64EncodedString()))
        session.link.receive { [weak self] hello in
            guard let self else { return }
            self.queue.async {
                guard let hello, hello.type == "hello", hello.v == OrbitPCTransfer.version,
                      let keyData = hello.publicKey.flatMap({ Data(base64Encoded: $0) }),
                      let receiverKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: keyData),
                      let shared = try? session.privateKey.sharedSecretFromKeyAgreement(with: receiverKey) else {
                    session.link.cancel()
                    return
                }
                let name = OrbitPCTransfer.cleanName(hello.name)
                let transcript = OrbitPCTransfer.transcript(commitment: commitment, receiverKey: keyData, receiverName: name, phoneKey: phoneKey)
                let code = OrbitPCTransfer.code(shared: shared, transcript: transcript)
                session.name = name
                session.transcript = transcript
                session.code = code
                session.boxKey = OrbitPCTransfer.boxKey(shared: shared, code: code, transcript: transcript)
                session.link.send(OrbitPCTransferMessage(type: "key", publicKey: phoneKey.base64EncodedString()))
                self.publishWaiting()
                self.awaitDone(session)
                // A code nobody types expires, so it can't be guessed at forever.
                self.queue.asyncAfter(deadline: .now() + OrbitPCTransfer.waitingLifetime) { [weak owner = self] in
                    guard let owner, owner.sessions[session.id] != nil, !session.isSending else { return }
                    session.link.cancel()
                    owner.end(session)
                }
            }
        }
    }

    private func awaitDone(_ session: Session) {
        session.link.receive { [weak self] message in
            guard let self else { return }
            self.queue.async {
                if let message, message.type == "done", session.isSending {
                    self.onEvent(.sent(to: session.name, count: message.count ?? 0))
                }
                session.link.cancel()
                self.end(session)
            }
        }
    }

    private func end(_ session: Session) {
        guard sessions.removeValue(forKey: session.id) != nil else { return }
        publishWaiting()
    }

    private func publishWaiting() {
        let waiting = sessions.values.filter { $0.code != nil && !$0.isSending }
            .map { Receiver(id: $0.id, name: $0.name) }.sorted { $0.name < $1.name }
        onEvent(.waiting(waiting))
    }
}

/// Apple TV and Mac side: finds the iPhone's "Send PCs to Apple TV" screen, shows the code and
/// receives the PCs. One iPhone at a time; after a failure it looks again.
final class OrbitPCTransferReceiver: @unchecked Sendable {
    enum Event: Sendable {
        case searching
        case code(String)
        case received([OrbitSyncedPCItem])
        /// The iPhone went away before sending (the user left the screen, or the code was for another device).
        case interrupted
        case failed(String)
    }

    private final class Session: @unchecked Sendable {
        let link: OrbitPCTransferLink
        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        var finished = false
        init(link: OrbitPCTransferLink) { self.link = link }
    }

    private let queue = DispatchQueue(label: "com.dimitrie.orbit.pc-transfer.receive")
    private let deviceName: String
    private let onEvent: @Sendable (Event) -> Void
    private var browser: NWBrowser?
    private var results: [NWEndpoint] = []
    private var session: Session?
    private var running = false

    init(deviceName: String, onEvent: @escaping @Sendable (Event) -> Void) {
        // Normalized exactly as the iPhone does, since both put it in the transcript.
        self.deviceName = OrbitPCTransfer.cleanName(deviceName)
        self.onEvent = onEvent
    }

    /// Browses for the iPhone and connects to the first one it finds.
    func start() {
        queue.async { [self] in
            guard !self.running else { return }
            self.running = true
            let parameters = NWParameters()
            parameters.includePeerToPeer = false
            let browser = NWBrowser(for: .bonjour(type: OrbitPCTransfer.serviceType, domain: nil), using: parameters)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                guard let self else { return }
                self.results = results.map(\.endpoint)
                self.connectIfIdle()
            }
            browser.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    self?.onEvent(.failed(String(localized: "Orbit couldn't look for your iPhone. Check that Local Network access is allowed.")))
                }
            }
            browser.start(queue: self.queue)
            self.browser = browser
            self.onEvent(.searching)
        }
    }

    /// Connects straight to `endpoint` (tests, without Bonjour).
    func connect(to endpoint: NWEndpoint) {
        queue.async {
            self.running = true
            self.results = [endpoint]
            self.connectIfIdle()
        }
    }

    func stop() {
        queue.async {
            self.running = false
            self.browser?.cancel()
            self.browser = nil
            self.results = []
            self.session?.finished = true
            self.session?.link.cancel()
            self.session = nil
        }
    }

    private func connectIfIdle() {
        guard running, session == nil, let endpoint = results.first else { return }
        let session = Session(link: OrbitPCTransferLink(NWConnection(to: endpoint, using: .tcp)))
        self.session = session
        session.link.connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.begin(session)
            case .waiting: session.link.cancel()
            case .failed, .cancelled: self.queue.async { self.drop(session) }
            default: break
            }
        }
        session.link.connection.start(queue: queue)
    }

    private func begin(_ session: Session) {
        session.link.receive { [weak self] commit in
            guard let self else { return }
            self.queue.async { [self] in
                guard let commit, commit.type == "commit", commit.v == OrbitPCTransfer.version,
                      let commitment = commit.commitment.flatMap({ Data(base64Encoded: $0) }), commitment.count == 32 else {
                    return self.fail(session, String(localized: "That iPhone needs a newer Orbit. Update Orbit on your iPhone and try again."))
                }
                let receiverKey = session.privateKey.publicKey.rawRepresentation
                session.link.send(OrbitPCTransferMessage(type: "hello", v: OrbitPCTransfer.version, name: self.deviceName,
                                                         publicKey: receiverKey.base64EncodedString()))
                session.link.receive { [weak self] keyMessage in
                    guard let self else { return }
                    self.queue.async { self.finishKeys(session, keyMessage, commitment: commitment, receiverKey: receiverKey) }
                }
            }
        }
    }

    private func finishKeys(_ session: Session, _ message: OrbitPCTransferMessage?, commitment: Data, receiverKey: Data) {
        guard let message, message.type == "key", let phoneKey = message.publicKey.flatMap({ Data(base64Encoded: $0) }),
              OrbitPCTransfer.commitment(phoneKey: phoneKey) == commitment,
              let publicKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: phoneKey),
              let shared = try? session.privateKey.sharedSecretFromKeyAgreement(with: publicKey) else {
            return fail(session, String(localized: "The connection to your iPhone wasn't safe, so Orbit stopped. Try again."))
        }
        let transcript = OrbitPCTransfer.transcript(commitment: commitment, receiverKey: receiverKey, receiverName: deviceName, phoneKey: phoneKey)
        let code = OrbitPCTransfer.code(shared: shared, transcript: transcript)
        let key = OrbitPCTransfer.boxKey(shared: shared, code: code, transcript: transcript)
        onEvent(.code(code))
        session.link.receive { [weak self] payload in
            guard let self else { return }
            self.queue.async {
                guard let payload, payload.type == "payload", let box = payload.box.flatMap({ Data(base64Encoded: $0) }),
                      let items = try? OrbitPCTransfer.open(box, key: key, transcript: transcript) else {
                    return self.drop(session)
                }
                session.finished = true
                session.link.send(OrbitPCTransferMessage(type: "done", count: items.count)) { _ in session.link.cancel() }
                self.running = false
                self.browser?.cancel()
                self.browser = nil
                self.session = nil
                self.onEvent(.received(items))
            }
        }
    }

    private func fail(_ session: Session, _ message: String) {
        session.finished = true
        session.link.cancel()
        if self.session === session { self.session = nil }
        running = false
        browser?.cancel()
        browser = nil
        onEvent(.failed(message))
    }

    /// The iPhone closed the connection before sending: look again after a pause.
    private func drop(_ session: Session) {
        guard self.session === session, !session.finished else { return }
        session.finished = true
        session.link.cancel()
        self.session = nil
        guard running else { return }
        onEvent(.interrupted)
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.connectIfIdle() }
    }
}
