"""Folder upload and listing order, end to end between the agent's files router and the apps' Swift code.

The real `/api/files` router (orbit_files.py) runs on loopback TLS over a temporary "PC" folder. The production
Swift client (Orbit/OrbitAPIClient.swift) and the shared files code the iPhone/iPad and Mac apps use
(Shared/OrbitFileTransfer.swift) then:
- plan a local folder tree (nested folders, an empty folder, .DS_Store / ._ / Icon\\r junk, symbolic links,
  a name Windows refuses, a sparse file over the 2 GB limit) plus a loose file, and upload it: the tree is
  recreated with mkdir, the junk and links are skipped, the oversized file is reported, nothing is overwritten;
- upload the same items again: the top folder becomes "Trip (2)" and the file "readme (2).md";
- list the PC folder with every sort key and direction: the agent echoes the sorting it applied, and the
  apps' own sort (used for older companions that ignore it) gives the agent's order on the same rows;
- a cancelled upload stops with CancellationError.

Run with the venv python (needs fastapi, uvicorn, cryptography): python3 -I Orbit-iOS/Tests/check_files_transfer.py
"""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import threading
import time
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Orbit-Windows-Agent"))
from cryptography import x509  # noqa: E402
from fastapi import FastAPI, HTTPException, Request  # noqa: E402
import uvicorn  # noqa: E402
import orbit_files as files  # noqa: E402
from orbit_tls import ensure_tls_identity  # noqa: E402

TOKEN = "files-transfer-check-token-not-a-real-secret"

SWIFT = r'''
import Foundation

func check(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition { print("FAIL line \(line): \(message)"); exit(1) }
}

struct Row: Decodable, OrbitSortableFile {
    let name: String
    let isDirectory: Bool
    let sizeBytes: Int64?
    let modifiedAt: String?
}
struct Page: Decodable { let entries: [Row]; let total: Int; let sorting: OrbitFileSortEcho? }

@main struct Check {
    static func main() async throws {
        let args = CommandLine.arguments
        let client = try OrbitAPIClient(host: "127.0.0.1", port: Int(args[1])!, token: args[2], fingerprint: args[3])
        let pc = args[4], local = URL(fileURLWithPath: args[5]), casesFile = URL(fileURLWithPath: args[6])
        let trip = local.appendingPathComponent("Trip"), readme = local.appendingPathComponent("readme.md")

        // Sorting model.
        check(OrbitFileSorting.standard.caption == "Sorted by name, a to z", OrbitFileSorting.standard.caption)
        var sorting = OrbitFileSorting.standard
        sorting.select(.modified)
        check(sorting.caption == "Sorted by date, newest first" && !sorting.ascending, sorting.caption)
        sorting.select(.size)
        check(sorting.directionTitle == "Largest first", sorting.directionTitle)
        sorting.ascending = true; sorting.foldersFirst = false
        check(sorting.caption == "Sorted by size, smallest first, folders mixed in", sorting.caption)
        check(OrbitFileSorting(rawValue: sorting.rawValue) == sorting && sorting.rawValue == "size.asc.mixed", sorting.rawValue)
        check(OrbitFileSorting(rawValue: "colour.asc.folders") == nil && OrbitFileSorting(rawValue: "") == nil, "bad raw values")
        check(OrbitFileSortKey.allCases.map { $0.directionTitle(ascending: false) } == ["Z to A", "Newest first", "Largest first", "Z to A"], "labels")
        check(OrbitFileSorting(key: .kind, ascending: true, foldersFirst: true).listQuery
              == ["sort": "name", "sortBy": "kind", "order": "asc", "foldersFirst": "true"], "kind falls back to name for old companions")
        check(OrbitFileFormat.rowDetail(isDirectory: false, sizeBytes: 2048, modifiedAt: nil) == OrbitFileFormat.size(2048), "size only")
        check(OrbitFileFormat.rowDetail(isDirectory: true, sizeBytes: nil, modifiedAt: "2020-03-03T10:00:00+00:00").hasPrefix("Folder · "), "folder")
        check(OrbitFileFormat.date("2026-11-17T08:30:00.123456+00:00") != nil && OrbitFileFormat.date("2026-11-17T08:30:00+00:00") != nil, "dates")
        check(OrbitFileNames.numbered("My.Project", attempt: 2, isFolder: true) == "My.Project (2)", "folder numbering")

        // The plan.
        let plan = try OrbitUploadPlan.make(from: [trip, readme])
        let folderPaths = plan.folders.map(\.displayPath)
        check(Set(folderPaths) == ["Trip", "Trip/Day 1", "Trip/Day 1/Evening", "Trip/empty"], "folders \(folderPaths)")
        check(folderPaths.first == "Trip", "parents first")
        for (index, folder) in plan.folders.enumerated() { if let parent = folder.parent { check(parent < index, "parent before child") } }
        let filePaths = Set(plan.files.map(\.displayPath))
        check(filePaths == ["Trip/notes.txt", "Trip/.gitignore", "Trip/bad_name_.txt", "Trip/big.bin", "Trip/Day 1/photo.jpg",
                            "Trip/Day 1/Evening/video.mov", "readme.md"], "files \(filePaths.sorted())")
        // FileManager itself hides ._ AppleDouble files on APFS; isJunk catches them on other volumes.
        check(plan.skipped == 5, "skipped .DS_Store, Icon\\r, two links and a nested .DS_Store: \(plan.skipped)")
        check(OrbitUploadPlan.isJunk("._photo.jpg") && OrbitUploadPlan.isJunk("Icon\r") && OrbitUploadPlan.isJunk(".DS_Store")
              && !OrbitUploadPlan.isJunk(".gitignore") && !OrbitUploadPlan.isJunk("Icon.png"), "junk names")
        check(plan.topFolderCount == 1, "one top folder")

        // A cancelled upload sends nothing.
        let cancelled = Task { try await OrbitUploader.run(plan, into: pc, client: client) { _ in } }
        cancelled.cancel()
        do { _ = try await cancelled.value; check(false, "cancelled upload finished") } catch is CancellationError {} catch { check(false, "\(error)") }
        check(!FileManager.default.fileExists(atPath: pc + "/Trip"), "nothing created after cancel")

        // Upload.
        let reports = ProgressLog()
        let first = try await OrbitUploader.run(plan, into: pc, client: client) { reports.add($0) }
        check(first.totalFiles == 7 && first.uploadedFiles == 6, "uploaded \(first.uploadedFiles) of \(first.totalFiles)")
        check(first.failures == [OrbitUploadFailure(path: "Trip/big.bin", message: "The upload limit is 2 GB per file.")], "\(first.failures)")
        check(first.savedFolderNames == ["Trip"] && first.renamed == 0 && first.createdFolders == 4, "\(first)")
        let last = reports.last!
        check(last.filesDone == 7 && last.bytesDone == plan.totalBytes && last.fraction == 1, "final progress \(last)")
        check(reports.isMonotonic, "progress never goes back")
        let message = first.message(destination: "Downloads")
        check(message.hasPrefix("Uploaded 6 of 7 files to Downloads.") && message.contains("1 failed: Trip/big.bin (The upload limit is 2 GB per file.)")
              && message.contains("Skipped 5 system files"), message)

        // Again: nothing is overwritten, the top folder and the loose file get numbered names.
        let small = try OrbitUploadPlan.make(from: [trip, readme])
        var withoutBig = small
        withoutBig.files.removeAll { $0.name == "big.bin" }
        let second = try await OrbitUploader.run(withoutBig, into: pc, client: client) { _ in }
        check(second.savedFolderNames == ["Trip (2)"] && second.renamed == 2 && !second.hasProblems, "\(second)")
        check(second.message(destination: "Downloads") == "Uploaded folder “Trip (2)” (6 files) to Downloads. 2 renamed because the name was already taken. Skipped 5 system files and links (.DS_Store and similar).",
              second.message(destination: "Downloads"))

        // Listing order: the agent applies and echoes every sorting; the apps' own sort agrees on the same rows.
        let cases = try JSONSerialization.jsonObject(with: Data(contentsOf: casesFile)) as! [[String: Any]]
        for item in cases {
            let wanted = OrbitFileSorting(rawValue: item["sorting"] as! String)!
            let page: Page = try await client.get(path: "/api/files/list", query: wanted.listQuery.merging(["path": item["path"] as! String]) { $1 })
            check(wanted.isApplied(by: page.sorting), "echo for \(wanted.rawValue): \(String(describing: page.sorting))")
            let names = page.entries.map(\.name)
            check(names == item["names"] as! [String], "\(wanted.rawValue): \(names)")
            check(wanted.sorted(page.entries.reversed()).map(\.name) == names, "client sort for \(wanted.rawValue): \(wanted.sorted(page.entries.reversed()).map(\.name))")
        }
        check(!OrbitFileSorting.standard.isApplied(by: nil), "an older companion's order is re-sorted")
        print("SWIFT OK")
    }
}

final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [OrbitUploadProgress] = []
    func add(_ value: OrbitUploadProgress) { lock.lock(); items.append(value); lock.unlock() }
    var last: OrbitUploadProgress? { lock.lock(); defer { lock.unlock() }; return items.last }
    var isMonotonic: Bool {
        lock.lock(); defer { lock.unlock() }
        // Byte callbacks can arrive late from the transfer queue; finished-file counts never go back.
        return zip(items, items.dropFirst()).allSatisfy { $0.filesDone <= $1.filesDone }
    }
}
'''


def authorized(request: Request):
    if request.headers.get("authorization") != f"Bearer {TOKEN}":
        raise HTTPException(401, "Control token required")


def make_local_tree(local):
    trip = local / "Trip"
    (trip / "Day 1" / "Evening").mkdir(parents=True)
    (trip / "empty").mkdir()
    (trip / "notes.txt").write_text("notes")
    (trip / ".gitignore").write_text("*.tmp\n")
    (trip / "bad:name?.txt").write_text("windows refuses : and ?")
    (trip / ".DS_Store").write_bytes(b"\0" * 16)
    (trip / "Icon\r").write_bytes(b"")
    (trip / "Day 1" / "photo.jpg").write_bytes(b"jpeg" * 1000)
    (trip / "Day 1" / "._photo.jpg").write_bytes(b"appledouble")
    (trip / "Day 1" / "Evening" / "video.mov").write_bytes(b"m" * 300_000)
    (trip / "Day 1" / "Evening" / ".DS_Store").write_bytes(b"\0")
    (trip / "link-to-notes.txt").symlink_to(trip / "notes.txt")
    (trip / "link-to-day").symlink_to(trip / "Day 1")
    with open(trip / "big.bin", "wb") as stream:  # sparse: reports 2 GB + 1 byte without using the disk
        stream.truncate(files.MAX_UPLOAD_BYTES + 1)
    (local / "readme.md").write_text("# readme")


def make_listing(folder):
    for name, size, minutes in (("b.txt", 30, 300), ("A.pdf", 10, 100), ("c.jpg", 20, 200), ("d.txt", 20, 400), ("README", 5, 500)):
        path = folder / name
        path.write_bytes(b"x" * size)
        os.utime(path, (time.time() - minutes * 60,) * 2)
    for name, minutes in (("Photos", 50), ("archive", 1050)):
        (folder / name).mkdir()
        os.utime(folder / name, (time.time() - minutes * 60,) * 2)


def main():
    with tempfile.TemporaryDirectory(prefix="orbit-files-transfer-") as directory:
        base = Path(directory).resolve()  # /var is a link; the agent refuses paths through links
        pc, local, listing = base / "pc", base / "local", base / "pc" / "listing"
        pc.mkdir(); local.mkdir(); listing.mkdir()
        make_local_tree(local)
        make_listing(listing)
        cases = []
        rows = files.list_directory(str(listing), limit=500)["entries"]
        for key in files.SORT_KEYS:
            for order in ("asc", "desc"):
                for folders_first in (True, False):
                    ordered = [dict(row) for row in rows]
                    files.sort_rows(ordered, key, order, folders_first)
                    cases.append({"path": str(listing), "names": [row["name"] for row in ordered],
                                  "sorting": f"{key}.{order}.{'folders' if folders_first else 'mixed'}"})
        (base / "cases.json").write_text(json.dumps(cases), encoding="utf-8")
        with patch("orbit_tls.local_names", return_value=[x509.DNSName("files-check.invalid")]):
            cert, key, fingerprint = ensure_tls_identity(base / "tls")
        (base / "Check.swift").write_text(SWIFT, encoding="utf-8")
        binary = base / "check"
        subprocess.run(["swiftc", "-parse-as-library", str(ROOT / "Orbit-iOS/Orbit/OrbitAPIClient.swift"),
                        str(ROOT / "Orbit-iOS/Shared/OrbitError.swift"), str(ROOT / "Orbit-iOS/Shared/OrbitFileTransfer.swift"),
                        str(base / "Check.swift"), "-o", str(binary)], check=True)
        app = FastAPI()
        app.include_router(files.create_files_router(authorized))
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            port = probe.getsockname()[1]
        server = uvicorn.Server(uvicorn.Config(app, host="127.0.0.1", port=port, lifespan="off", ssl_certfile=str(cert),
                                               ssl_keyfile=str(key), access_log=False, log_level="error"))
        thread = threading.Thread(target=server.run, daemon=True)
        thread.start()
        try:
            for _ in range(200):
                if server.started:
                    break
                time.sleep(.025)
            assert server.started, "Local TLS server did not start"
            subprocess.run([str(binary), str(port), TOKEN, fingerprint, str(pc), str(local), str(base / "cases.json")],
                           check=True, timeout=120)
        finally:
            server.should_exit = True
            thread.join(5)
        tree = sorted(str(path.relative_to(pc)) for path in pc.rglob("*") if not str(path.relative_to(pc)).startswith("listing"))
        expected = []
        for top in ("Trip", "Trip (2)"):
            expected += [top, f"{top}/.gitignore", f"{top}/Day 1", f"{top}/Day 1/Evening", f"{top}/Day 1/Evening/video.mov",
                         f"{top}/Day 1/photo.jpg", f"{top}/bad_name_.txt", f"{top}/empty", f"{top}/notes.txt"]
        expected += ["readme (2).md", "readme.md"]
        assert tree == sorted(expected), tree
        assert (pc / "Trip (2)" / "Day 1" / "Evening" / "video.mov").read_bytes() == b"m" * 300_000
        assert not any(path.name.startswith(".orbit-upload-") for path in pc.rglob("*")), "temporary upload files left behind"
    print("PASS: the iPhone/iPad and Mac apps upload a whole folder tree (mkdir parents first, empty folders kept), skip "
          ".DS_Store/._/Icon junk and symbolic links, make names Windows-safe, report a file over 2 GB without sending it, "
          "number a taken top folder \"Trip (2)\" and file \"readme (2).md\" instead of overwriting, stop on cancel, and sort "
          "listings by name, date, size and kind in both directions with folders first or mixed exactly like the PC Companion")



if __name__ == "__main__":
    main()
