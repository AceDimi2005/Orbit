import Foundation
import Security
import CryptoKit

/// One immutable connection. An operation never changes destination when the user switches PCs.
final class OrbitAPIClient: @unchecked Sendable {
    private let host: String
    private let port: Int
    private let token: String
    private let fingerprint: String
    private let session: URLSession
    private let authentication: OrbitPinnedDelegate
    private let pairingOnly: Bool

    static func normalizedFingerprint(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ":", with: "").replacingOccurrences(of: " ", with: "").lowercased()
    }
    static func validFingerprint(_ value: String) -> Bool {
        let normalized = normalizedFingerprint(value)
        return normalized.count == 64 && normalized.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    /// `requestTimeout`: how long a request may wait for the PC's answer (20 s; see `withTimeout`).
    /// `resourceTimeout`: how long one request or socket may last in all (an hour; see `forLongSessions`).
    init(host: String, port: Int, token: String, fingerprint: String, pairingOnly: Bool = false, requestTimeout: TimeInterval = 20,
         resourceTimeout: TimeInterval = 60 * 60) throws {
        guard !host.isEmpty, !host.contains("/"), !host.contains(":"), (1...65535).contains(port), (!token.isEmpty || pairingOnly) else {
            throw OrbitError(message: "Enter the PC address, secure port and pairing token in My PCs.")
        }
        guard Self.validFingerprint(fingerprint) else {
            throw OrbitError(message: "Set up the encrypted connection in My PCs. Copy the certificate fingerprint printed by Orbit Agent 4.0.0 on your PC.")
        }
        self.host = host; self.port = port; self.token = token
        self.pairingOnly = pairingOnly
        self.fingerprint = Self.normalizedFingerprint(fingerprint)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = max(1, requestTimeout)
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        authentication = OrbitPinnedDelegate(fingerprint: self.fingerprint)
        session = URLSession(configuration: configuration, delegate: authentication, delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    /// Why the last connection was refused by the certificate pin, in plain words (nil when it wasn't).
    /// WebSocket tasks report a refused pin only as a cancelled task, so their callers read this.
    var pinFailureMessage: String? { authentication.failureMessage }

    /// The same PC with a longer wait per request, for calls the PC answers only after slow work
    /// (an administrator prompt someone has to approve, a Sunshine restart).
    func withTimeout(_ seconds: TimeInterval) throws -> OrbitAPIClient {
        try OrbitAPIClient(host: host, port: port, token: token, fingerprint: fingerprint, pairingOnly: pairingOnly, requestTimeout: seconds)
    }

    /// The same PC for a socket that stays open as long as somebody plays: the usual limit would cut it after an hour.
    func forLongSessions() throws -> OrbitAPIClient {
        try OrbitAPIClient(host: host, port: port, token: token, fingerprint: fingerprint, pairingOnly: pairingOnly,
                           resourceTimeout: 7 * 24 * 60 * 60)
    }

    private func request(_ path: String, method: String = "GET", query: [URLQueryItem] = []) throws -> URLRequest {
        // Exact WebSocket paths only: the desktop preview, the cursor, the phone's camera and its DualSense (wss,
        // token in the header).
        let isWebSocket = (path == "/ws/stream" || path == "/ws/input" || path == "/ws/camera" || path == "/ws/dualsense")
        guard path.hasPrefix("/api/") || isWebSocket else { throw OrbitError(message: "Invalid PC request.") }
        guard !pairingOnly || path.hasPrefix("/api/pair/") else { throw OrbitError(message: "Complete pairing before accessing this PC.") }
        var components = URLComponents()
        components.scheme = isWebSocket ? "wss" : "https"
        components.host = host; components.port = port; components.path = path
        components.queryItems = query.isEmpty ? nil : query
        // URLComponents leaves "+" as it is, but the agent reads "+" in a query as a space, so
        // "C++ notes.txt" would arrive as "C   notes.txt". Send it as %2B.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw OrbitError(message: "Invalid PC address.") }
        var request = URLRequest(url: url); request.httpMethod = method
        if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        return request
    }
    private func validate(_ response: URLResponse, data: Data? = nil) throws {
        guard let response = response as? HTTPURLResponse else { throw OrbitError(message: "The PC did not return a valid response.") }
        guard (200..<300).contains(response.statusCode) else {
            let detail = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["detail"] as? String
            throw OrbitError(message: detail ?? (response.statusCode == 401 ? "Pairing token rejected. Update this PC in My PCs." : "PC returned error \(response.statusCode)."),
                             statusCode: response.statusCode)
        }
    }
    private func transportError(_ error: Error, transfer: OrbitPinnedDelegate? = nil) -> Error {
        if !Task.isCancelled, let message = transfer?.failureMessage ?? authentication.failureMessage { return OrbitError(message: message) }
        return error
    }
    /// `timeout` shortens how long the PC may stay silent (for example when probing which of its addresses answers).
    func data(_ path: String, method: String = "GET", query: [URLQueryItem] = [], timeout: TimeInterval? = nil) async throws -> Data {
        var urlRequest = try request(path, method: method, query: query)
        if let timeout { urlRequest.timeoutInterval = timeout }
        let result: (Data, URLResponse)
        do { result = try await session.data(for: urlRequest) }
        catch { throw transportError(error) }
        let (data, response) = result
        try validate(response, data: data)
        guard data.count <= 8 * 1024 * 1024 else { throw OrbitError(message: "The PC response is too large.") }
        return data
    }
    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try JSONDecoder().decode(T.self, from: await data(path, query: query))
    }
    func get<T: Decodable>(path: String, query: [String: String] = [:]) async throws -> T {
        try await get(path, query: query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
    }
    func send<T: Decodable, Body: Encodable>(_ path: String, method: String = "POST", body: Body) async throws -> T {
        var request = try request(path, method: method)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let result: (Data, URLResponse)
        do { result = try await session.data(for: request) } catch { throw transportError(error) }
        let (data, response) = result
        try validate(response, data: data)
        return try JSONDecoder().decode(T.self, from: data)
    }
    func send<T: Decodable, Body: Encodable>(path: String, method: String = "POST", body: Body) async throws -> T {
        try await send(path, method: method, body: body)
    }
    func download(path: String, query: [String: String], progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        let delegate = OrbitTransferDelegate(fingerprint: fingerprint, progress: progress)
        let result: (URL, URLResponse)
        do { result = try await session.download(for: request(path, query: items), delegate: delegate) }
        catch { throw transportError(error, transfer: delegate) }
        let (temporary, response) = result
        do { try validate(response) } catch { try? FileManager.default.removeItem(at: temporary); throw error }
        try Task.checkCancellation()
        let rawName = response.suggestedFilename ?? "download"
        let name = String(rawName.filter { !$0.isNewline && !$0.unicodeScalars.contains(where: { $0.value < 32 }) && !"/\\:".contains($0) }.prefix(180))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OrbitTransfers", isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(name.isEmpty ? "download" : name)
        try FileManager.default.moveItem(at: temporary, to: destination)
        progress(1)
        return destination
    }
    func upload(path: String, query: [String: String], file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Data {
        let items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = try request(path, method: "POST", query: items)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let size = (try file.resourceValues(forKeys: [.fileSizeKey])).fileSize
        if let size { request.setValue(String(size), forHTTPHeaderField: "Content-Length") }
        let delegate = OrbitTransferDelegate(fingerprint: fingerprint, progress: progress)
        let result: (Data, URLResponse)
        do { result = try await session.upload(for: request, fromFile: file, delegate: delegate) }
        catch { throw transportError(error, transfer: delegate) }
        let (data, response) = result
        try validate(response, data: data)
        progress(1)
        return data
    }
    func webSocket() throws -> URLSessionWebSocketTask { session.webSocketTask(with: try request("/ws/stream")) }
    func inputWebSocket() throws -> URLSessionWebSocketTask { session.webSocketTask(with: try request("/ws/input")) }
    /// `WS /ws/camera` on the encrypted port: the token travels only in the Authorization header.
    func cameraWebSocket() throws -> URLSessionWebSocketTask { session.webSocketTask(with: try request("/ws/camera")) }
    /// `WS /ws/dualsense`: the DualSense in the player's hands as a wired one on the PC (`OrbitDualSenseLink`).
    func dualSenseWebSocket() throws -> URLSessionWebSocketTask { session.webSocketTask(with: try request("/ws/dualsense")) }
}

private class OrbitPinnedDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    let fingerprint: String
    private let lock = NSLock()
    private var rejection: String?
    var failureMessage: String? { lock.lock(); defer { lock.unlock() }; return rejection }
    private func reject(_ message: String) { lock.lock(); rejection = message; lock.unlock() }
    private func clearRejection() { lock.lock(); rejection = nil; lock.unlock() }
    init(fingerprint: String) { self.fingerprint = fingerprint }

    private func authenticate(_ challenge: URLAuthenticationChallenge, completion: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            completion(.performDefaultHandling, nil); return
        }
        // A server-trust challenge without a trust or a leaf certificate can't be pinned: fail closed.
        guard let trust = challenge.protectionSpace.serverTrust,
              let certificates = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let certificate = certificates.first else {
            reject("The PC didn't present its certificate. Check that this is your PC, then pair it again in My PCs.")
            completion(.cancelAuthenticationChallenge, nil); return
        }
        let der = SecCertificateCopyData(certificate) as Data
        let received = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        guard received == fingerprint else {
            reject("The PC certificate fingerprint does not match. Check Certificate SHA-256 in the agent window and update this PC in My PCs.")
            completion(.cancelAuthenticationChallenge, nil); return
        }
        // The exact certificate identifies the PC, verified out of band. Basic
        // X.509 validation keeps signature/validity checks without binding that
        // identity to a DHCP address that can change after the certificate was issued.
        guard SecTrustSetPolicies(trust, SecPolicyCreateBasicX509()) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [certificate] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            reject("The PC certificate is invalid or expired. Check the PC and iPhone clocks, then verify the certificate in My PCs.")
            completion(.cancelAuthenticationChallenge, nil); return
        }
        // A good handshake clears an older rejection, so a later unrelated error isn't reported as a bad certificate.
        clearRejection()
        completion(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        authenticate(challenge, completion: completionHandler)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        authenticate(challenge, completion: completionHandler)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil) // Never forward the token or a file to another endpoint.
    }
}

private final class OrbitTransferDelegate: OrbitPinnedDelegate, URLSessionDownloadDelegate, @unchecked Sendable {
    let progress: @Sendable (Double) -> Void
    init(fingerprint: String, progress: @escaping @Sendable (Double) -> Void) { self.progress = progress; super.init(fingerprint: fingerprint) }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { progress(min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if totalBytesExpectedToSend > 0 { progress(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend))) }
    }
}

extension OrbitAPIClient {
    /// Uploads `file` into `directory` on the PC. When the name is already taken (HTTP 409) the
    /// next free "name (2).ext", "name (3).ext"… is used, so a batch never stops halfway on a
    /// duplicate and nothing on the PC is overwritten. Returns the name the file was saved under
    /// (as the PC reports it).
    func uploadAvoidingConflicts(directory: String, name: String, file: URL,
                                 progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        var attempt = 1
        while true {
            let candidate = OrbitFileNames.numbered(name, attempt: attempt)
            do {
                let receipt = try await upload(path: "/api/files/upload", query: ["directory": directory, "name": candidate], file: file, progress: progress)
                let saved = (try? JSONSerialization.jsonObject(with: receipt) as? [String: Any])?["name"] as? String
                return saved.flatMap { $0.isEmpty ? nil : $0 } ?? candidate
            } catch let error as OrbitError where error.statusCode == 409 && attempt < 200 {
                attempt += 1
            }
        }
    }
}

extension OrbitAPIClient {
    /// Creates the folder `name` inside `parent` on the PC (`POST /api/files/mkdir`). When the name is
    /// taken (HTTP 409) the next free "Name (2)", "Name (3)"… is used, like files. Returns the PC path of
    /// the new folder and the name it got.
    func createFolderAvoidingConflicts(parent: String, name: String) async throws -> (path: String, name: String) {
        struct Request: Encodable { let parent: String; let name: String }
        struct Reply: Decodable { let path: String? }
        var attempt = 1
        while true {
            let candidate = OrbitFileNames.numbered(name, attempt: attempt, isFolder: true)
            do {
                let reply: Reply = try await send(path: "/api/files/mkdir", body: Request(parent: parent, name: candidate))
                let separator = parent.hasSuffix("\\") || parent.hasSuffix("/") ? "" : (parent.contains("\\") ? "\\" : "/")
                return (reply.path.flatMap { $0.isEmpty ? nil : $0 } ?? parent + separator + candidate, candidate)
            } catch let error as OrbitError where error.statusCode == 409 && attempt < 200 {
                attempt += 1
            }
        }
    }
}

/// File names the Windows companion accepts.
enum OrbitFileNames {
    private static let reserved: Set<String> = Set(["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"]
        + (1...9).map { "COM\($0)" } + (1...9).map { "LPT\($0)" })

    /// "IMG_0001.jpg" → attempt 2: "IMG_0001 (2).jpg".
    /// Folders number the whole name: "My.Project" → "My.Project (2)".
    static func numbered(_ name: String, attempt: Int, isFolder: Bool = false) -> String {
        guard attempt > 1 else { return name }
        if isFolder { return "\(name) (\(attempt))" }
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        return ext.isEmpty ? "\(base) (\(attempt))" : "\(base) (\(attempt)).\(ext)"
    }

    /// Replaces characters Windows rejects (`<>:"/\|?*` and control characters), drops trailing dots
    /// and spaces, prefixes reserved device names and keeps the name under 180 characters with its
    /// extension. Returns nil when nothing usable is left.
    static func windowsSafe(_ name: String) -> String? {
        var cleaned = String(String.UnicodeScalarView(name.unicodeScalars.map { scalar in
            scalar.value < 32 || "<>:\"/\\|?*".unicodeScalars.contains(scalar) ? "_" : scalar
        }))
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        while let last = cleaned.last, last == "." || last == " " { cleaned.removeLast() }
        guard !cleaned.isEmpty, cleaned.contains(where: { $0 != "." && $0 != "_" }) else { return nil }
        let stem = String(cleaned.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            .trimmingCharacters(in: .whitespaces).uppercased()
        if reserved.contains(stem) { cleaned = "_" + cleaned }
        if cleaned.count > 180 {
            let ext = (cleaned as NSString).pathExtension
            let keep = ext.isEmpty || ext.count > 16 ? 180 : 179 - ext.count
            let base = String((ext.isEmpty || ext.count > 16 ? cleaned : (cleaned as NSString).deletingPathExtension).prefix(keep))
                .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            cleaned = ext.isEmpty || ext.count > 16 ? base : "\(base).\(ext)"
        }
        return cleaned
    }
}
