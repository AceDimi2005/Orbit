import QuickLook
import SwiftUI
import UniformTypeIdentifiers

// The pieces both Files screens use: rows (§3.3), the sort menu (§5.4), the message line, the offline state
// (§3.8), the share sheet and the Photos export.

// MARK: - Rows

/// A file or folder: glyph · name (two lines, truncated in the middle) with the meta line under it · ••• for a
/// file, a chevron for a folder. Folder glyphs are `accentText`, file glyphs `text2`.
struct PCFileRow<Actions: View>: View {
    let entry: PCFileEntry
    let sortKey: OrbitFileSortKey
    var selecting = false
    var isSelected = false
    var onTap: () -> Void
    @ViewBuilder var actions: () -> Actions
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    if selecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(isSelected ? palette.accent : palette.glyph)
                            .contentTransition(.symbolEffect(.replace))
                            .accessibilityHidden(true)
                    }
                    Image(systemName: entry.symbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(entry.isDirectory ? palette.accentText : palette.text2)
                        .frame(width: OrbitSpacing.rowIconColumn)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name)
                            .font(.orbitBody)
                            .foregroundStyle(palette.text1)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: true)
                        let meta = entry.meta(sortedBy: sortKey)
                        if !meta.isEmpty {
                            Text(verbatim: meta)
                                .font(.orbitFootnote.monospacedDigit())
                                .foregroundStyle(palette.text2)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if entry.isDirectory && !selecting {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.glyph)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: OrbitSpacing.rowMinHeight - 8)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            .buttonStyle(.plain)
            if !selecting && !entry.isDirectory {
                Menu { actions() } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.text2)
                        .frame(width: 34, height: 34)
                        .background(palette.surface3, in: Circle())
                        .frame(width: OrbitSpacing.minTapTarget, height: OrbitSpacing.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Actions for \(entry.name)")
            }
        }
    }
}

/// A drive on the root screen: "C:" · "412 GB free of 1 TB" with a thin bar under it.
struct PCDriveRow: View {
    let drive: PCFileLocation
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: drive.isExternal ? "externaldrive" : "internaldrive")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(palette.text2)
                .frame(width: OrbitSpacing.rowIconColumn)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        title
                        Spacer(minLength: 8)
                        if let space = drive.spaceText { spaceText(space) }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        if let space = drive.spaceText { spaceText(space) }
                    }
                }
                if let used = drive.usedFraction {
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(palette.track)
                            Capsule().fill(palette.loadTint(used)).frame(width: max(4, geometry.size.width * used))
                        }
                    }
                    .frame(height: 4)
                    .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.glyph)
                .accessibilityHidden(true)
        }
        .frame(minHeight: OrbitSpacing.rowMinHeight - 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text(drive.isExternal ? "\(drive.name) Removable" : drive.name)
            .font(.orbitBody)
            .foregroundStyle(palette.text1)
            .lineLimit(1)
    }

    private func spaceText(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.orbitFootnote.monospacedDigit())
            .foregroundStyle(palette.text2)
            .lineLimit(1)
    }
}

// MARK: - Sort menu

/// The toolbar's Sort ⇅: three sections whose labels follow the field.
///   Sort by  ✓ Date modified · Name · Size · Kind
///   Order    ✓ Newest first · Oldest first   (Name: A to Z · Z to A; Size: Largest first · Smallest first)
///   ✓ Folders on top
/// Kept per device in `orbit.files.sorting.v1`.
struct PCFilesSortMenu: View {
    @Binding var sorting: OrbitFileSorting
    @Environment(\.orbitPalette) private var palette

    private static let keys: [OrbitFileSortKey] = [.modified, .name, .size, .kind]

    private static func title(_ key: OrbitFileSortKey) -> String {
        switch key {
        case .modified: "Date modified"
        case .name: "Name"
        case .size: "Size"
        case .kind: "Kind"
        }
    }

    var body: some View {
        Menu {
            Section("Sort by") {
                Picker("Sort by", selection: Binding(get: { sorting.key }, set: { key in OrbitHaptics.selection(); sorting.select(key) })) {
                    ForEach(Self.keys) { key in Text(Self.title(key)).tag(key) }
                }
                .pickerStyle(.inline)
                .padHasHeading()
            }
            Section("Order") {
                Picker("Order", selection: Binding(get: { sorting.ascending }, set: { value in OrbitHaptics.selection(); sorting.ascending = value })) {
                    // The natural direction first: Newest first, Largest first, A to Z.
                    ForEach([sorting.key.defaultAscending, !sorting.key.defaultAscending], id: \.self) { ascending in
                        Text(sorting.key.directionTitle(ascending: ascending)).tag(ascending)
                    }
                }
                .pickerStyle(.inline)
                .padHasHeading()
            }
            Section {
                Toggle("Folders on top", isOn: $sorting.foldersFirst)
            }
        } label: {
            // Toolbar icons stay untinted text1, never accent (§3.5).
            Label("Sort", systemImage: "arrow.up.arrow.down")
                .foregroundStyle(palette.text1)
        }
        .tint(palette.text1)
        .accessibilityValue(PCFolderCaption.orderText(sorting))
    }
}

// MARK: - Message line

/// What went wrong (in `danger`) or what an upload changed, with a close button.
struct PCFilesMessageRow: View {
    let message: PCFilesMessage
    var onClose: () -> Void
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: message.isError ? "exclamationmark.circle" : "info.circle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(message.isError ? palette.danger : palette.text2)
                .accessibilityHidden(true)
            Text(message.text)
                .font(.orbitSubhead)
                .foregroundStyle(message.isError ? palette.danger : palette.text1)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.text2)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss")
        }
    }
}

// MARK: - Offline

/// §3.8, centred: "Connect to Gaming PC to see its files." with Wake PC (when Orbit knows how) or Retry.
struct PCFilesOfflineState: View {
    @ObservedObject var vm: OrbitViewModel

    var body: some View {
        if !vm.isConfigured {
            OrbitEmptyState(icon: "folder", title: "No PC yet",
                            message: "Add your PC to browse its files and send photos to it.",
                            actionTitle: "Set up a PC", actionIsPrimary: true, fillsSpace: true) {
                vm.isShowingIPConfigSheet = true
            }
        } else if vm.isWakingUp {
            OrbitEmptyState(icon: "folder", title: "Waking \(vm.selectedPCName)…",
                            message: "Wake-on-LAN sent. Files appear as soon as it answers.", fillsSpace: true)
        } else if vm.pcMAC.isEmpty {
            OrbitEmptyState(icon: "folder", title: "\(vm.selectedPCName) is offline",
                            message: "Connect to \(vm.selectedPCName) to see its files.",
                            actionTitle: "Retry", fillsSpace: true) {
                OrbitHaptics.tap()
                Task { await vm.connect() }
            }
        } else {
            OrbitEmptyState(icon: "folder", title: "\(vm.selectedPCName) is offline",
                            message: "Connect to \(vm.selectedPCName) to see its files.",
                            actionTitle: "Wake PC", actionIsPrimary: true, fillsSpace: true) {
                Task { await vm.wakePC() }
            }
        }
    }
}

// MARK: - Share sheet

struct PCFileShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: urls, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) { }
}

/// Quick Look and the share sheet for finished downloads, presented by the screen on top of the Files stack.
struct PCFilesPresentations: ViewModifier {
    @ObservedObject var store: PCFilesStore
    let screen: String

    private var isActive: Bool { store.activeScreen == screen }

    func body(content: Content) -> some View {
        content
            .quickLookPreview(Binding(get: { isActive ? store.previewURL : nil },
                                      set: { url in
                                          guard isActive, url == nil, store.previewURL != nil else { return }
                                          store.previewURL = nil
                                          store.presentationEnded()
                                      }))
            .sheet(isPresented: Binding(get: { isActive && store.isShowingShare },
                                        set: { visible in
                                            guard isActive, !visible, store.isShowingShare else { return }
                                            store.shareURLs = []
                                            store.presentationEnded()
                                        })) {
                PCFileShareSheet(urls: store.shareURLs)
            }
            // Download: the system's "Save to Files" picker moves the downloaded copies where you choose.
            .fileMover(isPresented: Binding(get: { isActive && store.isSaving },
                                            set: { visible in
                                                guard isActive, !visible, store.isSaving else { return }
                                                store.saveURLs = []
                                                store.presentationEnded()
                                            }),
                       files: store.saveURLs) { result in
                if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled { store.show(error) }
            }
            .onAppear { store.activeScreen = screen }
    }
}

// MARK: - Photos export

/// One item exported from the Photos picker into its own temporary folder. Videos are matched first, so a Live
/// Photo arrives as its still image rather than as a bundle.
struct PCPhotoTransfer: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in try store(received.file) }
        FileRepresentation(importedContentType: .image) { received in try store(received.file) }
    }

    private static func store(_ file: URL) throws -> PCPhotoTransfer {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OrbitPhotos-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(file.lastPathComponent.isEmpty ? "item" : file.lastPathComponent)
        do { try FileManager.default.moveItem(at: file, to: destination) } catch { try FileManager.default.copyItem(at: file, to: destination) }
        return PCPhotoTransfer(url: destination)
    }

    /// Keeps a meaningful original name ("IMG_1234.JPG") with Windows-invalid characters replaced; a generated or
    /// empty one becomes "Photo 2026-10-21 19.41.12.jpg", numbered when several were picked.
    static func uploadName(for file: URL, index: Int, count: Int, stamp: String) -> String {
        let ext = file.pathExtension
        let base = file.deletingPathExtension().lastPathComponent
        let type = UTType(filenameExtension: ext)
        let generic = base.isEmpty || ext.isEmpty || base.hasPrefix("public.") || base.contains("=")
            || UUID(uuidString: base) != nil || base.count > 120
        let kind = type?.conforms(to: .movie) == true ? "Video" : "Photo"
        let fallback = "\(kind) \(stamp)\(count > 1 ? " \(index + 1)" : "")" + (ext.isEmpty ? "" : ".\(ext)")
        return OrbitFileNames.windowsSafe(generic ? fallback : file.lastPathComponent) ?? fallback
    }
}
