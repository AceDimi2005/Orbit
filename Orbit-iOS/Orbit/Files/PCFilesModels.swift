import Foundation
import UniformTypeIdentifiers

// What the PC Companion's `/api/files` returns, and the sample tree Demo Mode shows instead (no network).

/// A place on the root screen: a known folder ("Downloads", kind "shortcut") or a drive ("C:", kind "drive" or
/// "external"). Drives from PC Companions after 4.6.0 carry their free and total space.
struct PCFileLocation: Decodable, Identifiable, Hashable {
    let name: String
    let path: String
    let kind: String
    var freeBytes: Int64? = nil
    var totalBytes: Int64? = nil
    var id: String { path }

    var isExternal: Bool { kind == "external" }

    /// 0…1 of the drive in use, when the PC reported its space.
    var usedFraction: Double? {
        guard let freeBytes, let totalBytes, totalBytes > 0 else { return nil }
        return min(1, max(0, 1 - Double(freeBytes) / Double(totalBytes)))
    }

    /// "412 GB free of 1 TB".
    var spaceText: String? {
        guard let freeBytes, let totalBytes, totalBytes > 0 else { return nil }
        return "\(OrbitFileFormat.size(freeBytes)) free of \(OrbitFileFormat.size(totalBytes))"
    }

    /// The glyph of a known folder, by its (English, as the agent names it) name.
    var folderSymbol: String {
        let lower = name.lowercased()
        if lower.contains("desktop") { return "menubar.dock.rectangle" }
        if lower.contains("download") { return "arrow.down.circle" }
        if lower.contains("document") { return "doc.text" }
        if lower.contains("picture") || lower.contains("photo") { return "photo" }
        if lower.contains("video") || lower.contains("movie") { return "film" }
        if lower.contains("music") { return "music.note" }
        return "folder"
    }
}

struct PCFileRoots: Decodable {
    let roots: [PCFileLocation]
    let shortcuts: [PCFileLocation]
}

struct PCFileEntry: Decodable, Identifiable, Hashable, OrbitSortableFile {
    let name: String
    let path: String
    let isDirectory: Bool
    let sizeBytes: Int64?
    let modifiedAt: String?
    let canPreview: Bool
    var id: String { path }

    private var type: UTType? { UTType(filenameExtension: (name as NSString).pathExtension) }

    var symbol: String {
        if isDirectory { return "folder.fill" }
        let type = type
        if type?.conforms(to: .image) == true { return "photo" }
        if type?.conforms(to: .movie) == true { return "film" }
        if type?.conforms(to: .audio) == true { return "music.note" }
        if type?.conforms(to: .pdf) == true { return "doc.richtext" }
        if type?.conforms(to: .archive) == true { return "doc.zipper" }
        if type?.conforms(to: .sourceCode) == true || type?.conforms(to: .script) == true { return "chevron.left.forwardslash.chevron.right" }
        if type?.conforms(to: .executable) == true || (name as NSString).pathExtension.lowercased() == "exe" { return "app" }
        return "doc"
    }

    /// "PDF document", "EXE file".
    var kindText: String {
        if isDirectory { return "Folder" }
        if let description = type?.localizedDescription, !description.isEmpty { return description }
        let ext = (name as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "File" : "\(ext) file"
    }

    /// The line under the name, leading with what the folder is sorted by: "84 MB · Today 14:02" (size, name),
    /// "Today 14:02 · 84 MB" (date), "PDF document · 2.4 MB" (kind). Folders show their date only.
    func meta(sortedBy key: OrbitFileSortKey) -> String {
        let date = OrbitFileFormat.date(modifiedAt).map { OrbitFileFormat.compactDate($0) }
        if isDirectory { return date ?? "" }
        let size = sizeBytes.map(OrbitFileFormat.size)
        let parts: [String?]
        switch key {
        case .modified: parts = [date, size]
        case .kind: parts = [kindText, size]
        case .name, .size: parts = [size, date]
        }
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}

struct PCFilePage: Decodable {
    let path: String
    let parentPath: String?
    let entries: [PCFileEntry]
    let total: Int
    let offset: Int
    let limit: Int
    let truncated: Bool?
    /// PC Companions after 4.6.0: the order it applied. Missing on older companions, whose rows the app sorts itself.
    let sorting: OrbitFileSortEcho?
}

struct PCFileArchiveJob: Decodable {
    let id: String
    let name: String
    let status: String
    let progress: Double
    let totalBytes: Int64
    let totalEntries: Int
    let archiveBytes: Int64?
    let error: String?
}

struct PCFileResult: Decodable { let ok: Bool; let path: String? }
struct PCFileNameRequest: Encodable { let parent: String; let name: String }
struct PCFileRenameRequest: Encodable { let path: String; let name: String }
struct PCFileMoveRequest: Encodable { let path: String; let destinationDirectory: String }
struct PCFilePathRequest: Encodable { let path: String }
struct PCFileFavorite: Codable, Identifiable, Hashable { let name: String; let path: String; var id: String { path } }

/// A folder pushed on the Files navigation stack.
struct PCFolderRoute: Hashable, Identifiable {
    let path: String
    let name: String
    var id: String { path }

    init(path: String, name: String? = nil) {
        self.path = path
        self.name = name ?? PCFilePaths.name(of: path)
    }
}

enum PCFilePaths {
    /// `C:\Users\Dimi\Downloads` → "Downloads"; `D:\` → "D:".
    static func name(of path: String) -> String {
        path.replacingOccurrences(of: "/", with: "\\").split(separator: "\\", omittingEmptySubsequences: true).last.map(String.init) ?? path
    }
}

/// "142 items · Newest first": how many things the folder holds and the order they are in.
enum PCFolderCaption {
    static func text(total: Int, sorting: OrbitFileSorting) -> String {
        let count = "\(total.formatted()) item\(total == 1 ? "" : "s")"
        return "\(count) · \(orderText(sorting))"
    }

    static func orderText(_ sorting: OrbitFileSorting) -> String {
        sorting.key == .kind ? "By kind, \(sorting.directionTitle.lowercased())" : sorting.directionTitle
    }
}

// MARK: - Demo Mode

/// A believable PC for Demo Mode screenshots: the usual places, two drives, a favorite, and a Downloads folder
/// with files of different kinds, sizes and dates. Nothing here touches the network.
enum PCFilesDemo {
    static let home = "C:\\Users\\Alex"
    static let downloads = home + "\\Downloads"

    static let roots = PCFileRoots(
        roots: [
            PCFileLocation(name: "C:", path: "C:\\", kind: "drive", freeBytes: 412_000_000_000, totalBytes: 1_000_000_000_000),
            PCFileLocation(name: "D:", path: "D:\\", kind: "drive", freeBytes: 1_240_000_000_000, totalBytes: 2_000_000_000_000),
        ],
        shortcuts: ["Desktop", "Downloads", "Documents", "Pictures", "Videos"].map {
            PCFileLocation(name: $0, path: home + "\\" + $0, kind: "shortcut")
        })

    static let favorites = [PCFileFavorite(name: "Projects", path: home + "\\Documents\\Projects")]

    static func entries(in path: String, now: Date = Date()) -> [PCFileEntry] {
        func ago(_ seconds: TimeInterval) -> String { ISO8601DateFormatter().string(from: now.addingTimeInterval(-seconds)) }
        func folder(_ name: String, _ age: TimeInterval) -> PCFileEntry {
            PCFileEntry(name: name, path: path + "\\" + name, isDirectory: true, sizeBytes: nil, modifiedAt: ago(age), canPreview: false)
        }
        func file(_ name: String, _ size: Int64, _ age: TimeInterval, preview: Bool = true) -> PCFileEntry {
            PCFileEntry(name: name, path: path + "\\" + name, isDirectory: false, sizeBytes: size, modifiedAt: ago(age), canPreview: preview)
        }
        let hour: TimeInterval = 3600, day: TimeInterval = 86_400
        switch path {
        case downloads:
            return [
                folder("Screenshots", 2 * hour),
                folder("Projects", 3 * day),
                file("setup.exe", 84_000_000, 0.4 * hour, preview: false),
                file("clip.mp4", 1_200_000_000, 1.1 * day, preview: false),
                file("Invoice-October.pdf", 2_400_000, 2 * day),
                file("IMG_2048.heic", 3_100_000, 4 * day),
                file("soundtrack.flac", 41_500_000, 9 * day, preview: false),
                file("mods.zip", 612_000_000, 23 * day, preview: false),
                file("notes.txt", 4_200, 41 * day),
            ]
        case home + "\\Desktop":
            return [folder("Stream overlays", 5 * day), file("Steam.lnk", 2_100, 12 * day, preview: false),
                    file("todo.txt", 1_300, 3 * hour)]
        case home + "\\Documents\\Projects", downloads + "\\Projects":
            return [folder("Orbit overlay", 6 * hour), file("brief.docx", 96_000, 26 * hour), file("cover.psd", 214_000_000, 4 * day, preview: false)]
        case home + "\\Documents":
            return [folder("Projects", 3 * day), folder("Taxes", 60 * day), file("Resume.pdf", 180_000, 30 * day)]
        case home + "\\Pictures":
            return [folder("Screenshots", 2 * hour), file("Wallpaper.png", 8_400_000, 15 * day)]
        case home + "\\Videos":
            return [folder("Captures", 1 * day), file("Highlights.mp4", 2_800_000_000, 6 * day, preview: false)]
        default:
            return []
        }
    }
}
