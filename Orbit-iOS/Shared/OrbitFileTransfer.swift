import Foundation

// Files on the PC, shared by the iPhone/iPad and Mac apps: how a folder listing is sorted, how rows show
// their size and date, and how whole folders are uploaded (a plan of folders and files made on this
// device, then mkdir + upload against `/api/files`). Foundation only, so `Tests/check_files_transfer.py`
// compiles it next to `OrbitAPIClient.swift` and runs it against the real files router.

// MARK: - Sorting

enum OrbitFileSortKey: String, CaseIterable, Identifiable, Sendable {
    case name, modified, size, kind

    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: "Name"
        case .modified: "Date Modified"
        case .size: "Size"
        case .kind: "Kind"
        }
    }
    /// The word in "Sorted by date, newest first".
    var captionNoun: String {
        switch self {
        case .name: "name"
        case .modified: "date"
        case .size: "size"
        case .kind: "kind"
        }
    }
    /// What a key starts with when it is picked: A to Z, newest first, largest first.
    var defaultAscending: Bool { self == .name || self == .kind }
    func directionTitle(ascending: Bool) -> String {
        switch self {
        case .name, .kind: ascending ? "A to Z" : "Z to A"
        case .modified: ascending ? "Oldest first" : "Newest first"
        case .size: ascending ? "Smallest first" : "Largest first"
        }
    }
    var symbol: String {
        switch self {
        case .name: "textformat"
        case .modified: "calendar"
        case .size: "externaldrive"
        case .kind: "square.grid.2x2"
        }
    }
}

/// The sorting the agent reports it applied (PC Companions after 4.6.0). Older companions leave it out.
struct OrbitFileSortEcho: Decodable, Equatable, Sendable {
    let by: String
    let order: String
    let foldersFirst: Bool
}

/// Something a listing row can be sorted by.
protocol OrbitSortableFile {
    var name: String { get }
    var isDirectory: Bool { get }
    var sizeBytes: Int64? { get }
    var modifiedAt: String? { get }
}

/// The chosen order of a folder listing. Persisted as a short string ("modified.desc.folders") so
/// `@AppStorage` can keep it.
struct OrbitFileSorting: Equatable, Hashable, Sendable, RawRepresentable {
    var key: OrbitFileSortKey
    var ascending: Bool
    var foldersFirst: Bool

    static let standard = OrbitFileSorting(key: .name, ascending: true, foldersFirst: true)

    init(key: OrbitFileSortKey, ascending: Bool, foldersFirst: Bool) {
        self.key = key; self.ascending = ascending; self.foldersFirst = foldersFirst
    }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: ".").map(String.init)
        guard parts.count == 3, let key = OrbitFileSortKey(rawValue: parts[0]),
              ["asc", "desc"].contains(parts[1]), ["folders", "mixed"].contains(parts[2]) else { return nil }
        self.init(key: key, ascending: parts[1] == "asc", foldersFirst: parts[2] == "folders")
    }

    var rawValue: String { "\(key.rawValue).\(order).\(foldersFirst ? "folders" : "mixed")" }
    var order: String { ascending ? "asc" : "desc" }
    var directionTitle: String { key.directionTitle(ascending: ascending) }

    /// "Sorted by date, newest first".
    var caption: String { "Sorted by \(key.captionNoun), \(directionTitle.lowercased())" + (foldersFirst ? "" : ", folders mixed in") }

    /// Picks a key; a new key starts in its natural direction (newest, largest, A to Z).
    mutating func select(_ newKey: OrbitFileSortKey) {
        guard newKey != key else { return }
        key = newKey
        ascending = newKey.defaultAscending
    }

    /// Query items for `GET /api/files/list`. `sort` is what companions up to 4.6.0 read (they have no
    /// "kind" and ignore the other three); newer ones use `sortBy`, `order` and `foldersFirst`.
    var listQuery: [String: String] {
        ["sort": key == .kind ? "name" : key.rawValue, "sortBy": key.rawValue, "order": order,
         "foldersFirst": foldersFirst ? "true" : "false"]
    }

    /// True when the PC says it sorted exactly like this (so its order, across pages, is kept as is).
    func isApplied(by echo: OrbitFileSortEcho?) -> Bool {
        guard let echo else { return false }
        return echo.by == key.rawValue && echo.order == order && echo.foldersFirst == foldersFirst
    }

    /// The agent's order, for rows from a companion that could not sort this way itself.
    func sorted<Entry: OrbitSortableFile>(_ entries: [Entry]) -> [Entry] {
        let indexed = Array(entries.enumerated())
        let result = indexed.sorted { left, right in
            let a = left.element, b = right.element
            if foldersFirst && a.isDirectory != b.isDirectory { return a.isDirectory }
            let primary = compare(a, b)
            if primary != .orderedSame { return ascending ? primary == .orderedAscending : primary == .orderedDescending }
            let byName = Self.compareNames(a.name, b.name)
            if byName != .orderedSame { return byName == .orderedAscending }
            return left.offset < right.offset
        }
        return result.map(\.element)
    }

    private func compare(_ a: OrbitSortableFile, _ b: OrbitSortableFile) -> ComparisonResult {
        switch key {
        case .name:
            return Self.compareNames(a.name, b.name)
        case .size:
            return Self.compareValues(a.sizeBytes ?? -1, b.sizeBytes ?? -1)
        case .modified:
            let left = OrbitFileFormat.date(a.modifiedAt)?.timeIntervalSince1970 ?? 0
            let right = OrbitFileFormat.date(b.modifiedAt)?.timeIntervalSince1970 ?? 0
            return Self.compareValues(left, right)
        case .kind:
            let left = Self.kindKey(a), right = Self.kindKey(b)
            if left.0 != right.0 { return Self.compareValues(left.0, right.0) }
            return Self.compareValues(left.1, right.1)
        }
    }

    private static func kindKey(_ entry: OrbitSortableFile) -> (Int, String) {
        entry.isDirectory ? (0, "") : (1, (entry.name as NSString).pathExtension.lowercased())
    }
    private static func compareNames(_ a: String, _ b: String) -> ComparisonResult {
        let folded = compareValues(a.lowercased(), b.lowercased())
        return folded != .orderedSame ? folded : compareValues(a, b)
    }
    private static func compareValues<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
    }
}

// MARK: - Row details

enum OrbitFileFormat {
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    nonisolated(unsafe) private static let plain = ISO8601DateFormatter()
    private static let lock = NSLock()

    /// The agent's `modifiedAt` (ISO 8601, with or without fractions of a second).
    static func date(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        lock.lock(); defer { lock.unlock() }
        return fractional.date(from: value) ?? plain.date(from: value)
    }

    /// "Today 14:05", "Yesterday 09:12", "3 Mar", "3 Mar 2024".
    static func compactDate(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return "Today \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday \(time)"
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    /// One compact line under a row's name: "1.2 MB · Today 14:05", "Folder · 3 Mar".
    static func rowDetail(isDirectory: Bool, sizeBytes: Int64?, modifiedAt: String?) -> String {
        var parts: [String] = []
        if isDirectory { parts.append("Folder") } else if let sizeBytes { parts.append(size(sizeBytes)) }
        if let date = date(modifiedAt) { parts.append(compactDate(date)) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Folder upload plan

/// What will be uploaded: folders to create (parents before children) and files, each placed in one of
/// those folders or directly in the destination. Names are already Windows-safe.
struct OrbitUploadPlan: Sendable {
    struct Folder: Sendable, Equatable {
        /// Index into `folders`; nil = the PC folder being uploaded into.
        let parent: Int?
        let name: String
        /// "Trip/Day 1", for messages.
        let displayPath: String
    }
    struct File: Sendable, Equatable {
        let source: URL
        let parent: Int?
        let name: String
        let size: Int64
        let displayPath: String
    }

    var folders: [Folder] = []
    var files: [File] = []
    /// Junk (.DS_Store, ._ files, Icon\r…), symbolic links and other non-files left out.
    var skipped = 0
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
    var topFolderCount: Int { folders.filter { $0.parent == nil }.count }
    var isEmpty: Bool { folders.isEmpty && files.isEmpty }

    /// Most files one upload takes (a whole drive picked by mistake is refused before anything is sent).
    static let maxFiles = 20_000
    /// The companion's per-file limit (`MAX_UPLOAD_BYTES` in orbit_files.py).
    static let maxFileBytes: Int64 = 2 * 1024 * 1024 * 1024

    private static let junkNames: Set<String> = [".ds_store", "icon\r", ".localized", ".spotlight-v100", ".trashes",
                                                 ".fseventsd", ".temporaryitems", ".documentrevisions-v100", ".apdisk",
                                                 ".com.apple.timemachine.donotpresent", ".volumeicon.icns"]

    /// macOS/iOS bookkeeping that means nothing on Windows, plus the companion's own transfer files.
    static func isJunk(_ name: String) -> Bool {
        let lower = name.lowercased()
        return junkNames.contains(lower) || name.hasPrefix("._") || lower.hasPrefix(".orbit-upload-")
    }

    private static let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .isAliasFileKey]

    /// Walks the picked items (files and folders, recursively). Call it while the security-scoped
    /// access to the picked URLs is held, off the main thread for big folders.
    static func make(from urls: [URL], maxFiles: Int = OrbitUploadPlan.maxFiles) throws -> OrbitUploadPlan {
        var plan = OrbitUploadPlan()
        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            let values = try? url.resourceValues(forKeys: Set(keys))
            let original = url.lastPathComponent
            if values?.isSymbolicLink == true || isJunk(original) { plan.skipped += 1; continue }
            if values?.isDirectory == true {
                try plan.addFolder(url, name: safeName(original, fallback: "Folder \(index + 1)"), maxFiles: maxFiles)
            } else if values?.isRegularFile == true {
                let name = safeName(original, fallback: "Upload \(index + 1)")
                plan.files.append(File(source: url, parent: nil, name: name, size: Int64(values?.fileSize ?? 0), displayPath: name))
            } else {
                plan.skipped += 1
            }
            if plan.files.count > maxFiles { throw tooMany(maxFiles) }
        }
        return plan
    }

    private mutating func addFolder(_ root: URL, name: String, maxFiles: Int) throws {
        folders.append(Folder(parent: nil, name: name, displayPath: name))
        var folderIndex: [String: Int] = [Self.key(root): folders.count - 1]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Self.keys, options: [],
                                                              errorHandler: { _, _ in true }) else { return }
        var counter = 0
        for case let url as URL in enumerator {
            counter += 1
            if counter % 256 == 0 { try Task.checkCancellation() }
            guard let parent = folderIndex[Self.key(url.deletingLastPathComponent())] else {
                // Inside something that was left out.
                enumerator.skipDescendants(); continue
            }
            let values = try? url.resourceValues(forKeys: Set(Self.keys))
            let original = url.lastPathComponent
            if values?.isSymbolicLink == true || Self.isJunk(original) {
                skipped += 1
                if values?.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            let parentPath = folders[parent].displayPath
            if values?.isDirectory == true {
                let safe = Self.safeName(original, fallback: "Folder")
                folders.append(Folder(parent: parent, name: safe, displayPath: parentPath + "/" + safe))
                folderIndex[Self.key(url)] = folders.count - 1
            } else if values?.isRegularFile == true {
                let safe = Self.safeName(original, fallback: "File")
                files.append(File(source: url, parent: parent, name: safe, size: Int64(values?.fileSize ?? 0),
                                  displayPath: parentPath + "/" + safe))
                if files.count > maxFiles { throw Self.tooMany(maxFiles) }
            } else {
                skipped += 1
            }
        }
    }

    private static func key(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }
    private static func safeName(_ name: String, fallback: String) -> String {
        OrbitFileNames.windowsSafe(name) ?? fallback
    }
    private static func tooMany(_ limit: Int) -> OrbitError {
        OrbitError(message: "That is more than \(limit.formatted()) files. Choose a smaller folder, or upload it in parts.")
    }
}

// MARK: - Uploading a plan

struct OrbitUploadProgress: Sendable, Equatable {
    var filesDone = 0
    var filesTotal = 0
    var bytesDone: Int64 = 0
    var bytesTotal: Int64 = 0
    var currentName = ""
    var phase: Phase = .folders

    enum Phase: Sendable, Equatable { case folders, files }

    var fraction: Double {
        if bytesTotal > 0 { return min(1, max(0, Double(bytesDone) / Double(bytesTotal))) }
        return filesTotal > 0 ? Double(filesDone) / Double(filesTotal) : 0
    }
    /// "12 of 340 files · 120 MB of 1.2 GB".
    var detail: String {
        if phase == .folders { return "Creating folders on the PC…" }
        var text = "\(filesDone) of \(filesTotal) file\(filesTotal == 1 ? "" : "s")"
        if bytesTotal > 0 { text += " · \(OrbitFileFormat.size(bytesDone)) of \(OrbitFileFormat.size(bytesTotal))" }
        return text
    }
}

struct OrbitUploadFailure: Sendable, Equatable {
    let path: String
    let message: String
}

struct OrbitUploadSummary: Sendable, Equatable {
    var uploadedFiles = 0
    var totalFiles = 0
    var createdFolders = 0
    /// Top-level items saved under a numbered name ("Trip (2)", "notes (2).txt").
    var renamed = 0
    var skipped = 0
    var failures: [OrbitUploadFailure] = []
    /// Names the top-level folders were saved under, in order.
    var savedFolderNames: [String] = []
    /// Set when the upload stopped early (the PC stopped answering).
    var stoppedReason: String?

    var hasProblems: Bool { !failures.isEmpty || stoppedReason != nil }

    /// One paragraph for the notice/error line: what arrived, what was renamed or skipped, and which
    /// files failed (the first few by path, with the PC's reason).
    func message(destination: String) -> String {
        var parts: [String] = []
        let folders = savedFolderNames.count
        if hasProblems {
            parts.append("Uploaded \(uploadedFiles) of \(totalFiles) file\(totalFiles == 1 ? "" : "s") to \(destination).")
        } else if folders == 1 {
            parts.append("Uploaded folder “\(savedFolderNames[0])” (\(uploadedFiles) file\(uploadedFiles == 1 ? "" : "s")) to \(destination).")
        } else if folders > 1 {
            parts.append("Uploaded \(folders) folders (\(uploadedFiles) file\(uploadedFiles == 1 ? "" : "s")) to \(destination).")
        } else {
            parts.append("Uploaded \(uploadedFiles) file\(uploadedFiles == 1 ? "" : "s") to \(destination).")
        }
        if renamed > 0 { parts.append("\(renamed) renamed because the name was already taken.") }
        if skipped > 0 { parts.append("Skipped \(skipped) system file\(skipped == 1 ? "" : "s") and link\(skipped == 1 ? "" : "s") (.DS_Store and similar).") }
        if let stoppedReason { parts.append("Stopped: \(stoppedReason)") }
        if !failures.isEmpty {
            let shown = failures.prefix(3).map { "\($0.path) (\($0.message))" }.joined(separator: "; ")
            let more = failures.count > 3 ? "; and \(failures.count - 3) more" : ""
            parts.append("\(failures.count) failed: \(shown)\(more).")
        }
        return parts.joined(separator: " ")
    }
}

enum OrbitUploader {
    /// Runs a plan into `directory` on the PC: folders first (a taken top-level name becomes "Name (2)"),
    /// then every file with overall progress. A file that fails is listed and the rest continue; three
    /// connection failures in a row stop the upload. Cancelling the task stops it (CancellationError).
    static func run(_ plan: OrbitUploadPlan, into directory: String, client: OrbitAPIClient,
                    progress: @escaping @Sendable (OrbitUploadProgress) -> Void) async throws -> OrbitUploadSummary {
        var summary = OrbitUploadSummary(totalFiles: plan.files.count, skipped: plan.skipped)
        var state = OrbitUploadProgress(filesTotal: plan.files.count, bytesTotal: plan.totalBytes)
        progress(state)
        var folderPaths: [Int: String] = [:]
        var failedFolders = Set<Int>()
        var connectionFailures = 0

        for (index, folder) in plan.folders.enumerated() {
            try Task.checkCancellation()
            let parentPath: String
            if let parent = folder.parent {
                guard let known = folderPaths[parent] else { failedFolders.insert(index); continue }
                parentPath = known
            } else {
                parentPath = directory
            }
            state.currentName = folder.displayPath
            progress(state)
            do {
                let created = try await client.createFolderAvoidingConflicts(parent: parentPath, name: folder.name)
                folderPaths[index] = created.path
                summary.createdFolders += 1
                connectionFailures = 0
                if folder.parent == nil {
                    summary.savedFolderNames.append(created.name)
                    if created.name != folder.name { summary.renamed += 1 }
                }
            } catch {
                if isCancellation(error) { throw CancellationError() }
                failedFolders.insert(index)
                summary.failures.append(OrbitUploadFailure(path: folder.displayPath + "/", message: error.localizedDescription))
                if isConnectionFailure(error) {
                    connectionFailures += 1
                    if connectionFailures >= 3 { summary.stoppedReason = error.localizedDescription; return summary }
                }
            }
        }

        state.phase = .files
        var bytesBefore: Int64 = 0
        for file in plan.files {
            try Task.checkCancellation()
            defer {
                bytesBefore += file.size
                state.filesDone += 1
                state.bytesDone = bytesBefore
                progress(state)
            }
            let target: String
            if let parent = file.parent {
                guard let known = folderPaths[parent] else {
                    summary.failures.append(OrbitUploadFailure(path: file.displayPath, message: "Its folder could not be created on the PC."))
                    continue
                }
                target = known
            } else {
                target = directory
            }
            guard file.size <= OrbitUploadPlan.maxFileBytes else {
                summary.failures.append(OrbitUploadFailure(path: file.displayPath, message: "The upload limit is 2 GB per file."))
                continue
            }
            state.currentName = file.displayPath
            progress(state)
            let base = bytesBefore, size = file.size, snapshot = state
            do {
                let saved = try await client.uploadAvoidingConflicts(directory: target, name: file.name, file: file.source) { fraction in
                    var live = snapshot
                    live.bytesDone = base + Int64(Double(size) * min(1, max(0, fraction)))
                    progress(live)
                }
                summary.uploadedFiles += 1
                connectionFailures = 0
                if saved != file.name && file.parent == nil { summary.renamed += 1 }
            } catch {
                if isCancellation(error) { throw CancellationError() }
                summary.failures.append(OrbitUploadFailure(path: file.displayPath, message: error.localizedDescription))
                if isConnectionFailure(error) {
                    connectionFailures += 1
                    if connectionFailures >= 3 { summary.stoppedReason = error.localizedDescription; return summary }
                }
            }
        }
        return summary
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError || Task.isCancelled { return true }
        return (error as? URLError)?.code == .cancelled
    }
    /// No answer from the PC at all (as opposed to the PC refusing one file).
    private static func isConnectionFailure(_ error: Error) -> Bool {
        if let error = error as? OrbitError { return error.statusCode == nil }
        return error is URLError
    }
}
