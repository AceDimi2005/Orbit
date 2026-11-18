import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A short message shown at the top of a Files screen: what went wrong, or what an upload changed on the way
/// ("2 renamed because the name was already taken").
/// A folder whose contents changed (an upload, a new folder, a move): its screen reloads.
struct PCFilesChange: Equatable {
    let path: String
    let id = UUID()
}

enum PCFileDelivery { case preview, save, share }

struct PCFilesMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

/// Everything the Files screens share: the root locations, favorites, and the one transfer or file operation
/// that may run at a time. Transfers keep going when you leave the Files tab and show in the app-wide activity
/// accessory (`OrbitActivityCenter`: "Uploading Projects · 34 of 120", a determinate ring and Cancel), which a
/// power countdown always outranks. A change of PC (connection generation) cancels them and discards old results.
@MainActor
final class PCFilesStore: ObservableObject {
    static let previewLimit: Int64 = 64 * 1024 * 1024

    let vm: OrbitViewModel

    @Published private(set) var roots: PCFileRoots?
    @Published private(set) var rootsLoading = false
    @Published private(set) var favorites: [PCFileFavorite] = []
    @Published var message: PCFilesMessage?
    /// A transfer or operation is running (one at a time); actions that would start another are disabled.
    @Published private(set) var isBusy = false
    /// The folder whose contents a finished upload or operation changed, so its screen reloads.
    @Published private(set) var change: PCFilesChange?
    /// The screen on top of the Files stack; it is the one that presents Quick Look and the share sheet.
    @Published var activeScreen = ""
    @Published var previewURL: URL?
    @Published var shareURLs: [URL] = []
    /// Downloads waiting for the "Save to Files" picker.
    @Published var saveURLs: [URL] = []

    private let center = OrbitActivityCenter.shared
    private var task: Task<Void, Never>?
    private var transferID = UUID()
    private var shown: OrbitActivityCenter.Transfer?
    private var lastPublish = Date.distantPast
    private var flushScheduled = false
    private var temporaryFiles: [URL] = []
    // Speed of a single-file transfer, for the accessory's detail line.
    private var speedBytes: Double = 0
    private var speedTime = Date()
    private var speed: Double = 0
    /// The upload ring's highest point: byte reports of a finished file can arrive late, and it never moves back.
    private var uploadHigh: Double = 0

    init(vm: OrbitViewModel) {
        self.vm = vm
    }

    var isDemo: Bool { vm.isDemoMode }
    /// Network actions are possible: a real PC is online.
    var isLive: Bool { vm.metrics.isOnline && !vm.isDemoMode }
    /// Browsing is possible: a real PC is online, or the demo tree is shown.
    var canBrowse: Bool { vm.isDemoMode || vm.metrics.isOnline }
    var pcName: String { vm.isDemoMode ? vm.metrics.hostname : vm.selectedPCName }
    var isShowingShare: Bool { !shareURLs.isEmpty }
    var isSaving: Bool { !saveURLs.isEmpty }

    // MARK: Locations and favorites

    private var favoritesKey: String { "Orbit.Files.Favorites.\(vm.selectedPCStorageKey)" }

    func loadRoots() async {
        if isDemo {
            roots = PCFilesDemo.roots
            favorites = PCFilesDemo.favorites
            return
        }
        loadFavorites()
        guard isLive else { return }
        let generation = vm.connectionID
        rootsLoading = true
        defer { if vm.connectionID == generation { rootsLoading = false } }
        do {
            let locations: PCFileRoots = try await vm.companionClient().get(path: "/api/files/roots")
            guard vm.connectionID == generation else { return }
            roots = locations
        } catch is CancellationError {
        } catch {
            if vm.connectionID == generation && !(error is CancellationError) { show(error) }
        }
    }

    func isFavorite(_ path: String) -> Bool { favorites.contains { $0.path == path } }

    func toggleFavorite(_ path: String, name: String? = nil) {
        OrbitHaptics.selection()
        if isFavorite(path) {
            favorites.removeAll { $0.path == path }
        } else {
            favorites.append(PCFileFavorite(name: name ?? PCFilePaths.name(of: path), path: path))
        }
        saveFavorites()
    }

    func removeFavorite(_ favorite: PCFileFavorite) {
        favorites.removeAll { $0.id == favorite.id }
        saveFavorites()
    }

    private func loadFavorites() {
        favorites = UserDefaults.standard.data(forKey: favoritesKey).flatMap { try? JSONDecoder().decode([PCFileFavorite].self, from: $0) } ?? []
    }

    private func saveFavorites() {
        guard !isDemo, let data = try? JSONEncoder().encode(favorites) else { return }
        UserDefaults.standard.set(data, forKey: favoritesKey)
    }

    /// Another PC (or Demo Mode switched): stop what runs, forget its locations and results.
    func resetConnection() {
        cancel()
        roots = nil; message = nil; previewURL = nil; shareURLs = []; saveURLs = []; change = nil
        loadFavorites()
    }

    // MARK: Messages

    func show(_ error: Error) {
        message = PCFilesMessage(text: error.localizedDescription, isError: true)
    }

    func show(_ text: String, isError: Bool = false) {
        message = PCFilesMessage(text: text, isError: isError)
    }

    // MARK: Transfer bookkeeping

    /// Starts the one transfer. `delayed` (quick operations) shows the accessory only if it is still running
    /// after a moment, so a rename does not flash a bar.
    private func begin(_ title: String, detail: String? = nil, progress: Double? = 0, delayed: Bool = false,
                       work: @escaping @MainActor (_ client: OrbitAPIClient, _ id: UUID, _ generation: Int) async -> Void) {
        guard isLive, !isBusy else { return }
        let client: OrbitAPIClient
        do { client = try vm.companionClient() } catch { show(error); return }
        let identifier = UUID()
        let generation = vm.connectionID
        transferID = identifier
        isBusy = true
        message = nil
        speed = 0; speedBytes = 0; speedTime = Date()
        let transfer = OrbitActivityCenter.Transfer(id: identifier, title: title, detail: detail, progress: progress)
        shown = transfer
        if delayed {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                guard let self, self.transferID == identifier, self.isBusy, let current = self.shown else { return }
                self.center.beginTransfer(current) { [weak self] in self?.cancel() }
            }
        } else {
            center.beginTransfer(transfer) { [weak self] in self?.cancel() }
        }
        task = Task { @MainActor [weak self] in
            await work(client, identifier, generation)
            guard let self, self.transferID == identifier else { return }
            self.finish(identifier)
        }
    }

    private func finish(_ identifier: UUID) {
        guard transferID == identifier else { return }
        center.endTransfer(identifier)
        shown = nil; task = nil; isBusy = false
        cleanTemporaryFiles()
    }

    /// Cancel from the accessory (or a change of PC): stops after the request in flight is cancelled.
    func cancel() {
        guard isBusy else { return }
        task?.cancel()
        let identifier = transferID
        transferID = UUID()
        center.endTransfer(identifier)
        shown = nil; task = nil; isBusy = false
        cleanTemporaryFiles()
    }

    private func isCurrent(_ identifier: UUID, _ generation: Int) -> Bool {
        transferID == identifier && vm.connectionID == generation
    }

    /// Updates the accessory about 8 times a second at most (a new title goes out at once). What is held back is
    /// sent shortly after, so the bar never stays on stale text when reports stop.
    private func publish(_ identifier: UUID, title: String? = nil, detail: String?? = nil, progress: Double?? = nil) {
        guard transferID == identifier, var transfer = shown else { return }
        if let title { transfer.title = title }
        if let detail { transfer.detail = detail }
        if let progress { transfer.progress = progress.map { min(1, max(0, $0)) } }
        let titleChanged = transfer.title != shown?.title
        shown = transfer
        let now = Date()
        if titleChanged || now.timeIntervalSince(lastPublish) >= 0.12 {
            lastPublish = now
            center.updateTransfer(transfer)
        } else if !flushScheduled {
            flushScheduled = true
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard let self else { return }
                self.flushScheduled = false
                guard self.transferID == identifier, let latest = self.shown else { return }
                self.lastPublish = Date()
                self.center.updateTransfer(latest)
            }
        }
    }

    private func changed(_ path: String) { change = PCFilesChange(path: path) }

    private func done(_ note: String) {
        OrbitHaptics.success()
        center.noteFinished(note)
    }

    // MARK: Downloads

    /// Files are downloaded as they are; folders are zipped on the PC first. `.preview` opens one file in Quick
    /// Look (64 MB at most), `.save` offers "Save to Files", `.share` the share sheet (AirDrop, Messages…).
    func download(_ items: [PCFileEntry], as delivery: PCFileDelivery) {
        guard !items.isEmpty else { return }
        let preview = delivery == .preview
        if preview && items.contains(where: { ($0.sizeBytes ?? .max) > Self.previewLimit }) {
            show("Preview is limited to 64 MB per file. Choose Download for larger files.", isError: true)
            return
        }
        let first = items[0]
        begin(first.isDirectory ? "Preparing \(first.name).zip" : "Downloading \(first.name)",
              detail: items.count > 1 ? "1 of \(items.count)" : nil, progress: first.isDirectory ? nil : 0) { [weak self] client, id, generation in
            guard let self else { return }
            var downloads: [URL] = []
            do {
                for (index, item) in items.enumerated() {
                    try Task.checkCancellation()
                    guard self.isCurrent(id, generation) else { throw CancellationError() }
                    let position = items.count > 1 ? "\(index + 1) of \(items.count)" : nil
                    let url: URL
                    if item.isDirectory {
                        url = try await self.downloadArchive(item, position: position, client: client, id: id, generation: generation)
                    } else {
                        let size = item.sizeBytes ?? 0
                        self.resetSpeed()
                        self.publish(id, title: "Downloading \(item.name)", detail: .some(position), progress: .some(0))
                        url = try await client.download(path: "/api/files/download", query: ["path": item.path],
                                                        progress: self.byteProgress(id, generation: generation, total: size, position: position))
                    }
                    downloads.append(url)
                    self.temporaryFiles.append(url)
                }
                try Task.checkCancellation()
                guard self.isCurrent(id, generation) else { return }
                if preview, let file = downloads.first {
                    // The PC file may have grown since its listing; check what arrived before Quick Look.
                    let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize
                    if let size, Int64(size) <= Self.previewLimit {
                        self.previewURL = file
                    } else {
                        self.show("This file is over the 64 MB preview limit. Save or share it instead.")
                        self.shareURLs = downloads
                    }
                } else if delivery == .save {
                    self.saveURLs = downloads
                } else {
                    self.shareURLs = downloads
                }
            } catch {
                for url in downloads { try? FileManager.default.removeItem(at: url) }
                if !Self.isCancellation(error), self.isCurrent(id, generation) { self.show(error) }
            }
        }
    }

    private func downloadArchive(_ folder: PCFileEntry, position: String?, client: OrbitAPIClient, id: UUID, generation: Int) async throws -> URL {
        publish(id, title: "Preparing \(folder.name).zip", detail: .some("Checking folder contents…"), progress: .some(nil))
        // An unstructured request can finish returning its job ID after a cancellation, so the job is removed.
        let preparation = Task { () throws -> PCFileArchiveJob in
            try await client.send(path: "/api/files/archive", body: PCFilePathRequest(path: folder.path))
        }
        var job = try await preparation.value
        let jobID = job.id
        guard jobID.count == 32 && jobID.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw OrbitError(message: "The PC returned an invalid folder transfer. Update the PC Companion and try again.")
        }
        defer {
            let path = "/api/files/archive/\(jobID)"
            Task { _ = try? await client.data(path, method: "DELETE") }
        }
        let deadline = Date().addingTimeInterval(150)
        while true {
            try Task.checkCancellation()
            guard isCurrent(id, generation) else { throw CancellationError() }
            guard job.id == jobID else { throw OrbitError(message: "The folder transfer changed unexpectedly. Start the download again.") }
            if job.status == "ready" { break }
            guard Date() < deadline else { throw OrbitError(message: "This folder is taking too long to prepare. Choose a smaller folder and try again.") }
            if job.status == "failed" || job.status == "cancelling" {
                throw OrbitError(message: job.error ?? "The folder download was cancelled. Start it again when ready.")
            }
            let scanning = job.status == "scanning"
            publish(id, detail: .some(scanning ? "Checking folder contents…" : "Zipping \(job.totalEntries.formatted()) items"),
                    progress: .some(scanning ? nil : job.progress))
            try await Task.sleep(for: .milliseconds(400))
            job = try await client.get(path: "/api/files/archive/\(jobID)")
        }
        resetSpeed()
        publish(id, title: "Downloading \(job.name)", detail: .some(position), progress: .some(0))
        return try await client.download(path: "/api/files/archive/\(jobID)/download", query: [:],
                                         progress: byteProgress(id, generation: generation, total: job.archiveBytes ?? 0, position: position))
    }

    private func resetSpeed() { speed = 0; speedBytes = 0; speedTime = Date() }

    /// Progress of one file: the ring, and "1 of 3 · 42 MB of 84 MB · 12 MB/s".
    private func byteProgress(_ id: UUID, generation: Int, total: Int64, position: String?) -> @Sendable (Double) -> Void {
        { [weak self] fraction in Task { @MainActor in
            guard let self, self.isCurrent(id, generation) else { return }
            let bytes = Double(total) * min(1, max(0, fraction))
            let elapsed = Date().timeIntervalSince(self.speedTime)
            if elapsed >= 0.5 {
                self.speed = max(0, (bytes - self.speedBytes) / elapsed)
                self.speedBytes = bytes; self.speedTime = Date()
            }
            var parts = [position].compactMap { $0 }
            if total > 0 { parts.append("\(OrbitFileFormat.size(Int64(bytes))) of \(OrbitFileFormat.size(total))") }
            if self.speed > 0 { parts.append("\(OrbitFileFormat.size(Int64(self.speed)))/s") }
            self.publish(id, detail: .some(parts.isEmpty ? nil : parts.joined(separator: " · ")), progress: .some(fraction))
        } }
    }

    /// Quick Look or the share sheet closed: drop the downloaded copies.
    func presentationEnded() {
        cleanTemporaryFiles()
    }

    private func cleanTemporaryFiles() {
        guard previewURL == nil, shareURLs.isEmpty, saveURLs.isEmpty, !isBusy else { return }
        for url in temporaryFiles { try? FileManager.default.removeItem(at: url) }
        temporaryFiles = []
    }

    // MARK: Uploads

    /// Files and folders picked in the Files app. Folders are recreated on the PC with everything inside them;
    /// a name that is already taken is kept next to the existing one ("Projects (2)", "notes (2).txt") because
    /// the PC Companion never overwrites. Access to the picked items is held until the upload ends.
    func upload(_ urls: [URL], into directory: String) {
        guard !urls.isEmpty else { return }
        begin("Preparing upload", detail: "Reading the selected items…", progress: nil) { [weak self] client, id, generation in
            let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { for url in scoped { url.stopAccessingSecurityScopedResource() } }
            await self?.runUpload(urls, into: directory, client: client, id: id, generation: generation, note: nil)
        }
    }

    /// Items picked in Photos: exported (JPEG / H.264 unless originals are kept), given a Windows-safe name and
    /// uploaded like files.
    func uploadPhotos(_ items: [PhotosPickerItem], into directory: String, keepOriginals: Bool) {
        guard !items.isEmpty else { return }
        let count = items.count
        let stamp = Self.photoStampFormatter.string(from: Date())
        begin("Preparing \(count) item\(count == 1 ? "" : "s") from Photos",
              detail: keepOriginals ? "Reading originals…" : "Converting to JPEG / H.264…", progress: nil) { [weak self] client, id, generation in
            guard let self else { return }
            var prepared: [URL] = []
            var unreadable = 0
            defer { for url in prepared { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
            for (index, item) in items.enumerated() {
                guard !Task.isCancelled, self.isCurrent(id, generation) else { return }
                self.publish(id, detail: .some("Exporting \(index + 1) of \(count)"), progress: .some(Double(index) / Double(count)))
                guard let exported = try? await item.loadTransferable(type: PCPhotoTransfer.self) else { unreadable += 1; continue }
                let name = PCPhotoTransfer.uploadName(for: exported.url, index: index, count: count, stamp: stamp)
                let destination = exported.url.deletingLastPathComponent().appendingPathComponent(name)
                if destination != exported.url { try? FileManager.default.moveItem(at: exported.url, to: destination) }
                prepared.append(FileManager.default.fileExists(atPath: destination.path) ? destination : exported.url)
            }
            guard !Task.isCancelled, self.isCurrent(id, generation) else { return }
            guard !prepared.isEmpty else {
                self.show("Photos could not export the selected item\(count == 1 ? "" : "s"). If they are kept in iCloud, check the internet connection and try again.", isError: true)
                return
            }
            let note = unreadable > 0 ? "\(unreadable) item\(unreadable == 1 ? "" : "s") could not be exported from Photos." : nil
            await self.runUpload(prepared, into: directory, client: client, id: id, generation: generation, note: note)
        }
    }

    /// Files and folders dropped from another app (drag and drop, mostly on iPad). Each item is copied out of its
    /// provider into a temporary folder first, because the provider's copy is gone once its callback returns, then
    /// uploaded like items picked in the Files app (folders keep their structure).
    func uploadDropped(_ providers: [NSItemProvider], into directory: String) {
        guard !providers.isEmpty else { return }
        let count = providers.count
        begin("Preparing upload", detail: "Reading \(count) dropped item\(count == 1 ? "" : "s")…", progress: nil) { [weak self] client, id, generation in
            guard let self else { return }
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("OrbitDrop-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: staging) }
            var urls: [URL] = []
            var unreadable = 0
            for (index, provider) in providers.enumerated() {
                guard !Task.isCancelled, self.isCurrent(id, generation) else { return }
                self.publish(id, detail: .some(count > 1 ? "Reading \(index + 1) of \(count)" : "Reading the dropped item…"))
                let folder = staging.appendingPathComponent("\(index)", isDirectory: true)
                if let url = await PCDroppedItem.copy(provider, into: folder) { urls.append(url) } else { unreadable += 1 }
            }
            guard !Task.isCancelled, self.isCurrent(id, generation) else { return }
            guard !urls.isEmpty else {
                self.show("Orbit couldn't read what was dropped. Drop files or folders, or use + › Upload files.", isError: true)
                return
            }
            let note = unreadable > 0 ? "\(unreadable) dropped item\(unreadable == 1 ? "" : "s") could not be read." : nil
            await self.runUpload(urls, into: directory, client: client, id: id, generation: generation, note: note)
        }
    }

    private func runUpload(_ urls: [URL], into directory: String, client: OrbitAPIClient, id: UUID, generation: Int, note: String?) async {
        let destination = PCFilePaths.name(of: directory)
        do {
            let plan = try await Task.detached(priority: .userInitiated) { try OrbitUploadPlan.make(from: urls) }.value
            try Task.checkCancellation()
            guard isCurrent(id, generation) else { return }
            guard !plan.isEmpty else { throw OrbitError(message: "Nothing to upload: the selection only had system files or links.") }
            let oneFolder = plan.topFolderCount == 1 && plan.files.allSatisfy { $0.parent != nil }
            let fileCount = plan.files.count
            let label = oneFolder ? plan.folders[0].name : (fileCount == 1 ? plan.files[0].name : "\(fileCount) files")
            let title = "Uploading \(label)"
            let totalSize = plan.totalBytes > 0 ? " · \(OrbitFileFormat.size(plan.totalBytes))" : ""
            publish(id, title: title, detail: .some(fileCount > 1 ? "0 of \(fileCount.formatted())\(totalSize)" : nil), progress: .some(0))
            uploadHigh = 0
            let summary = try await OrbitUploader.run(plan, into: directory, client: client) { [weak self] state in
                Task { @MainActor in
                    guard let self, self.isCurrent(id, generation) else { return }
                    self.uploadHigh = max(self.uploadHigh, state.fraction)
                    let detail: String
                    if state.phase == .folders {
                        detail = "Creating folders…"
                    } else if state.filesTotal > 1 {
                        detail = "\(state.filesDone.formatted()) of \(state.filesTotal.formatted())\(totalSize)"
                    } else {
                        detail = "\(OrbitFileFormat.size(state.bytesDone)) of \(OrbitFileFormat.size(state.bytesTotal))"
                    }
                    self.publish(id, detail: .some(detail), progress: .some(state.phase == .folders ? nil : self.uploadHigh))
                }
            }
            guard isCurrent(id, generation) else { return }
            changed(directory)
            var text = summary.message(destination: destination)
            if let note { text += " " + note }
            if summary.hasProblems {
                show(text, isError: true)
            } else {
                done(oneFolder ? "Uploaded \(summary.savedFolderNames.first ?? label)" : "Uploaded \(label)")
                // Renamed or skipped items, or photos that could not be exported, are worth a line in the folder.
                if summary.renamed > 0 || summary.skipped > 0 || note != nil { show(text) }
            }
        } catch {
            if Self.isCancellation(error) {
                if vm.connectionID == generation {
                    changed(directory)
                    show("Upload cancelled. Files that had finished stay on the PC.")
                }
            } else if isCurrent(id, generation) {
                show(error)
            }
        }
    }

    private static let photoStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter
    }()

    // MARK: Operations

    func createFolder(named name: String, in directory: String) {
        operation("Creating \(name)", in: directory) { client in
            let _: PCFileResult = try await client.send(path: "/api/files/mkdir", body: PCFileNameRequest(parent: directory, name: name))
        }
    }

    func rename(_ entry: PCFileEntry, to name: String, in directory: String) {
        operation("Renaming \(entry.name)", in: directory) { client in
            let _: PCFileResult = try await client.send(path: "/api/files/rename", body: PCFileRenameRequest(path: entry.path, name: name))
        }
    }

    func move(_ entries: [PCFileEntry], to destination: String, from directory: String) {
        operation(entries.count == 1 ? "Moving \(entries[0].name)" : "Moving \(entries.count) items", in: directory) { client in
            for entry in entries {
                try Task.checkCancellation()
                let _: PCFileResult = try await client.send(path: "/api/files/move", body: PCFileMoveRequest(path: entry.path, destinationDirectory: destination))
            }
        }
    }

    func recycle(_ entries: [PCFileEntry], in directory: String) {
        operation(entries.count == 1 ? "Recycling \(entries[0].name)" : "Recycling \(entries.count) items", in: directory) { client in
            for entry in entries {
                try Task.checkCancellation()
                let _: PCFileResult = try await client.send(path: "/api/files/trash", body: PCFilePathRequest(path: entry.path))
            }
        }
    }

    private func operation(_ title: String, in directory: String, work: @escaping (OrbitAPIClient) async throws -> Void) {
        begin(title, progress: nil, delayed: true) { [weak self] client, id, generation in
            do {
                try await work(client)
                guard let self, self.isCurrent(id, generation) else { return }
                self.changed(directory)
            } catch {
                guard let self else { return }
                if self.vm.connectionID == generation { self.changed(directory) }
                if !Self.isCancellation(error), self.isCurrent(id, generation) { self.show(error) }
            }
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}

// MARK: - Drag and drop

/// One item dropped from another app, copied to a local file or folder that stays until the upload ends.
enum PCDroppedItem {
    /// The content types the Files tab accepts as a drop: folders, packages and anything that is a file.
    static let acceptedTypes: [UTType] = [.folder, .package, .data]

    static func copy(_ provider: NSItemProvider, into folder: URL) async -> URL? {
        let types = provider.registeredContentTypes
        guard let type = types.first(where: { $0.conforms(to: .folder) })
                ?? types.first(where: { $0.conforms(to: .package) || $0.conforms(to: .data) }) else { return nil }
        let suggested = provider.suggestedName
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(for: type, openInPlace: false) { url, _, _ in
                guard let url else { continuation.resume(returning: nil); return }
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let destination = folder.appendingPathComponent(name(for: url, suggested: suggested))
                    try FileManager.default.copyItem(at: url, to: destination)
                    continuation.resume(returning: destination)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// The name the sending app gave the item ("IMG_0042" + ".jpeg"), else the delivered file's own name.
    static func name(for url: URL, suggested: String?) -> String {
        let suggested = suggested?.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let suggested, !suggested.isEmpty else { return url.lastPathComponent }
        let ext = url.pathExtension
        if ext.isEmpty || (suggested as NSString).pathExtension.lowercased() == ext.lowercased() { return suggested }
        return suggested + "." + ext
    }
}
