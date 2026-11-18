import Combine
import CryptoKit
import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Cover art for the game library: the PC's local cover (`GET /api/library/cover/{coverID}`, authenticated), else the
/// public cover URL (Steam's CDN). Kept in memory and in Caches, keyed by PC and game (cover IDs change whenever the
/// PC Companion restarts, game IDs don't). The view falls back to Sunshine's box art, the exe icon and a monogram.
@MainActor
final class OrbitGameCoverStore: ObservableObject {
    @Published private(set) var images: [String: OrbitAppIconImage] = [:]
    private var order: [String] = []
    private var inFlight = Set<String>()
    private var failedUntil: [String: Date] = [:]
    private var scope = ""
    private var makeClient: (() throws -> OrbitAPIClient)?
    private var epoch = 0
    private static let memoryLimit = 300
    nonisolated private static let maxBytes = 8 * 1024 * 1024

    /// `scope` is the PC; `makeClient` is nil when there is no encrypted connection (public covers still load).
    func configure(scope: String, makeClient: (() throws -> OrbitAPIClient)?) {
        if scope != self.scope {
            epoch += 1
            self.scope = scope
            images = [:]; order = []; inFlight = []; failedUntil = [:]
        }
        self.makeClient = makeClient
    }

    private func key(_ game: OrbitLibraryGame) -> String { "\(scope)|\(game.id)" }

    func image(for game: OrbitLibraryGame) -> OrbitAppIconImage? { images[key(game)] }

    /// Demo mode's library (scope "demo"): its fictional games have no art, so the views draw generated covers.
    var showsGeneratedArt: Bool { scope == "demo" }

    /// Whether this game has a cover to try at all (so the card knows to wait rather than show its fallback art).
    static func hasCoverSource(_ game: OrbitLibraryGame) -> Bool {
        game.coverID.map(OrbitGameLibraryAPI.isValidCoverID) == true || game.publicCoverURL != nil
    }

    func load(_ game: OrbitLibraryGame) async {
        let key = key(game)
        guard images[key] == nil, !inFlight.contains(key), !scope.isEmpty else { return }
        if let until = failedUntil[key], until > Date() { return }
        inFlight.insert(key)
        let current = epoch
        defer { if current == epoch { inFlight.remove(key) } }

        let file = Self.file(for: key)
        if let file, let data = await Self.read(file), let image = OrbitAppIconImage(data: data) {
            guard current == epoch else { return }
            store(image, for: key)
            return
        }
        guard Self.hasCoverSource(game) else { return }
        var data: Data?
        if let coverID = game.coverID, OrbitGameLibraryAPI.isValidCoverID(coverID), let makeClient, let client = try? makeClient() {
            data = try? await OrbitGameLibraryAPI.cover(client, coverID: coverID)
        }
        if data.flatMap(OrbitAppIconImage.init(data:)) == nil, let url = game.publicCoverURL {
            data = await Self.download(url)
        }
        guard current == epoch else { return }
        guard let data, data.count <= Self.maxBytes, let image = OrbitAppIconImage(data: data) else {
            failedUntil[key] = Date().addingTimeInterval(120)
            return
        }
        store(image, for: key)
        if let file { Task.detached(priority: .utility) { Self.write(data, to: file) } }
    }

    private func store(_ image: OrbitAppIconImage, for key: String) {
        images[key] = image
        order.append(key)
        if order.count > Self.memoryLimit {
            let drop = order.prefix(order.count - Self.memoryLimit)
            drop.forEach { images[$0] = nil }
            order.removeFirst(drop.count)
        }
    }

    // MARK: Disk

    nonisolated private static var folder: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("OrbitGameCovers", isDirectory: true)
    }

    nonisolated private static func file(for key: String) -> URL? {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder?.appendingPathComponent("\(digest.prefix(40)).img")
    }

    nonisolated private static func read(_ url: URL) async -> Data? {
        await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
    }

    nonisolated private static func write(_ data: Data, to url: URL) {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    nonisolated private static func download(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        guard let result = try? await URLSession.shared.data(for: request),
              let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode), result.0.count <= maxBytes else { return nil }
        return result.0
    }
}
