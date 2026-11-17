import SwiftUI
import PhotosUI
import QuickLook
import UniformTypeIdentifiers

private let pcFilePreviewLimit: Int64 = 64 * 1024 * 1024

private struct PCFileLocation: Decodable, Identifiable {
    let name: String
    let path: String
    let kind: String
    var id: String { path }
}

private struct PCFileRoots: Decodable {
    let roots: [PCFileLocation]
    let shortcuts: [PCFileLocation]
}

private struct PCFileEntry: Decodable, Identifiable, OrbitSortableFile {
    let name: String
    let path: String
    let isDirectory: Bool
    let sizeBytes: Int64?
    let modifiedAt: String?
    let canPreview: Bool
    var id: String { path }
    var symbol: String {
        if isDirectory { return "folder.fill" }
        let type = UTType(filenameExtension: (name as NSString).pathExtension)
        if type?.conforms(to: .image) == true { return "photo.fill" }
        if type?.conforms(to: .movie) == true { return "film.fill" }
        if type?.conforms(to: .audio) == true { return "music.note" }
        if type?.conforms(to: .pdf) == true { return "doc.richtext.fill" }
        if type?.conforms(to: .archive) == true { return "doc.zipper" }
        if type?.conforms(to: .sourceCode) == true || type?.conforms(to: .script) == true { return "chevron.left.forwardslash.chevron.right" }
        if type?.conforms(to: .executable) == true { return "app.badge" }
        return "doc.fill"
    }
    var tint: Color {
        if isDirectory { return .cyan }
        let type = UTType(filenameExtension: (name as NSString).pathExtension)
        if type?.conforms(to: .image) == true { return .pink }
        if type?.conforms(to: .movie) == true { return .purple }
        if type?.conforms(to: .audio) == true { return .orange }
        if type?.conforms(to: .pdf) == true { return .red }
        if type?.conforms(to: .archive) == true { return .yellow }
        if type?.conforms(to: .sourceCode) == true || type?.conforms(to: .script) == true { return .mint }
        if type?.conforms(to: .executable) == true { return .green }
        return .secondary
    }
    /// "1.2 MB · Today 14:05", "Folder · 3 Mar".
    var detail: String { OrbitFileFormat.rowDetail(isDirectory: isDirectory, sizeBytes: sizeBytes, modifiedAt: modifiedAt) }
}

private struct PCFilePage: Decodable {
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

private struct PCFileArchiveJob: Decodable {
    let id: String
    let name: String
    let status: String
    let progress: Double
    let totalBytes: Int64
    let totalEntries: Int
    let archiveBytes: Int64?
    let error: String?
}

private struct PCFileNavigationLocation {
    let path: String?
    let search: String
}

private struct PCFileResult: Decodable { let ok: Bool; let path: String? }
private struct PCFileNameRequest: Encodable { let parent: String; let name: String }
private struct PCFileRenameRequest: Encodable { let path: String; let name: String }
private struct PCFileMoveRequest: Encodable { let path: String; let destinationDirectory: String }
private struct PCFilePathRequest: Encodable { let path: String }
private struct PCFileFavorite: Codable, Identifiable { let name: String; let path: String; var id: String { path } }
private enum PCFilePrompt: String, Identifiable { case folder, rename, move; var id: String { rawValue } }
private enum PCFileImportMode { case files, folder }

/// Files always use an immutable, pinned HTTPS client for the selected PC.
/// A connection generation change cancels transfers and discards old results.
struct PCFilesView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var roots: PCFileRoots?
    @State private var currentPath: String?
    @State private var parentPath: String?
    @State private var backHistory: [PCFileNavigationLocation] = []
    @State private var forwardHistory: [PCFileNavigationLocation] = []
    @State private var entries: [PCFileEntry] = []
    @State private var favorites: [PCFileFavorite] = []
    @State private var search = ""
    /// Name / date / size / kind, direction and folders first; kept between launches and folders.
    @AppStorage("orbit.files.sorting.v1") private var sorting: OrbitFileSorting = .standard
    @State private var selected = Set<String>()
    @State private var selecting = false
    @State private var loading = false
    @State private var total = 0
    @State private var truncated = false
    @State private var error: String?
    @State private var notice: String?
    @State private var prompt: PCFilePrompt?
    @State private var promptValue = ""
    @State private var actionEntries: [PCFileEntry] = []
    @State private var confirmTrash = false
    @State private var showImporter = false
    @State private var importMode: PCFileImportMode = .files
    @State private var photos: [PhotosPickerItem] = []
    /// The photo picker is presented from the List, not from inside the toolbar menu: a picker
    /// living in a Menu is torn down with the menu and never appears.
    @State private var showPhotoPicker = false
    /// Off (default, like iOS's "Transfer to Mac or PC: Automatic"): JPEG and H.264 that open
    /// anywhere on Windows. On: the untouched HEIC/HEVC originals.
    @AppStorage("orbit.files.keepOriginalPhotos") private var keepOriginalPhotos = false
    @State private var previewURL: URL?
    @State private var shareURLs: [URL] = []
    @State private var showShare = false
    @State private var transferTask: Task<Void, Never>?
    @State private var transferID = UUID()
    @State private var transferTitle: String?
    @State private var transferProgress: Double = 0
    @State private var transferIndeterminate = false
    @State private var transferPhase = "encrypted transfer"
    @State private var temporaryFiles: [URL] = []
    @State private var transferTotalBytes: Int64 = 0
    @State private var transferSpeed: Double = 0
    @State private var lastProgressTime = Date()
    @State private var lastProgressBytes: Double = 0
    @State private var refreshID = UUID()
    private var enabled: Bool { vm.metrics.isOnline && !vm.isDemoMode }
    private var favoritesKey: String { "Orbit.Files.Favorites.\(vm.selectedPCStorageKey)" }
    private var queryIdentity: String { "\(vm.connectionID)|\(currentPath ?? "")|\(search)|\(sorting.rawValue)|\(refreshID)" }

    @Environment(\.orbitTheme) private var theme

    var body: some View {
        List {
            if !enabled {
                Section {
                    OrbitEmptyState(icon: "folder.badge.questionmark", title: "Files on your PC",
                                    message: vm.isDemoMode ? "Connect to your own PC to browse and transfer files." : "Keep your PC and Orbit Agent running, then connect to it.",
                                    tint: theme.accent)
                }
                .orbitRow()
            }
            if let error {
                Section { Label(error, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.orange).textSelection(.enabled) }
                    .orbitRow(tint: .orange)
            }
            if let notice { Section { Label(notice, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.mint) }.orbitRow(tint: .mint) }
            if let currentPath {
                Section { folderHeader(currentPath) }.orbitRow(tint: theme.accent)
                folderRows
            } else {
                locationsBody
            }
        }
        .orbitListChrome(isOnline: vm.metrics.isOnline)
        .safeAreaInset(edge: .bottom) {
            if transferTitle != nil {
                transferCard
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 1), value: transferTitle != nil)
        .animation(.spring(response: 0.3, dampingFraction: 1), value: selecting)
        .navigationTitle(currentPath.map(folderName) ?? "Files")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Search this folder")
        .toolbar { fileToolbar }
        .task(id: queryIdentity) {
            if !search.isEmpty {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
            await refresh()
        }
        .onChange(of: vm.connectionID) { _, _ in resetConnection() }
        .onChange(of: photos) { _, items in uploadPhotos(items) }
        .onDisappear { cancelTransfer(); cleanTemporaryFiles() }
        .onChange(of: previewURL) { before, after in if before != nil && after == nil { cleanTemporaryFiles() } }
        .onChange(of: showShare) { _, visible in if !visible { shareURLs = []; cleanTemporaryFiles() } }
        .refreshable { await refresh() }
        .quickLookPreview($previewURL)
        .sheet(isPresented: $showShare) { PCFileShareSheet(urls: shareURLs) }
        .sheet(item: $prompt) { item in promptSheet(item) }
        // One importer for both modes: two .fileImporter modifiers on the same view do not both present.
        .fileImporter(isPresented: $showImporter, allowedContentTypes: importMode == .folder ? [.folder] : [.item],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): uploadItems(urls)
            case .failure(let failure): error = failure.localizedDescription
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photos, maxSelectionCount: 50, selectionBehavior: .ordered,
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: keepOriginalPhotos ? .current : .compatible)
        .confirmationDialog("Move to Recycle Bin?", isPresented: $confirmTrash, titleVisibility: .visible) {
            Button("Recycle \(actionEntries.count) item\(actionEntries.count == 1 ? "" : "s")", role: .destructive) { recycleSelection() }
            Button("Cancel", role: .cancel) { actionEntries = [] }
        } message: { Text("The selected items will be moved to the Windows Recycle Bin. Orbit never permanently deletes them.") }
    }

    // MARK: Path helpers

    private func folderName(_ path: String) -> String {
        let components = pathComponents(path)
        return components.last ?? path
    }

    /// `C:\Users\Dimi` → ["C:", "Users", "Dimi"]; network paths keep their server as the first part.
    private func pathComponents(_ path: String) -> [String] {
        path.replacingOccurrences(of: "/", with: "\\").split(separator: "\\", omittingEmptySubsequences: true).map(String.init)
    }

    private func path(forComponents components: ArraySlice<String>) -> String {
        let joined = components.joined(separator: "\\")
        return components.count == 1 && joined.hasSuffix(":") ? joined + "\\" : joined
    }

    // MARK: Navigation header

    private func navButton(_ icon: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            OrbitHaptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.06), in: Circle())
                .overlay(Circle().strokeBorder(theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.borderless)
        .disabled(!enabled || !self.enabled || transferTitle != nil)
        .accessibilityLabel(label)
    }

    private func breadcrumb(_ path: String) -> some View {
        let components = pathComponents(path)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Button { open(nil) } label: {
                        Image(systemName: "house.fill").font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 9).padding(.vertical, 6)
                            .background(.white.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("All locations")
                    ForEach(Array(components.enumerated()), id: \.offset) { index, component in
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                        let isLast = index == components.count - 1
                        Button { open(self.path(forComponents: components[0...index])) } label: {
                            Text(component)
                                .font(.caption.weight(isLast ? .bold : .semibold))
                                .lineLimit(1)
                                .foregroundStyle(isLast ? Color.primary : Color.secondary)
                                .padding(.horizontal, 9).padding(.vertical, 6)
                                .background(isLast ? AnyShapeStyle(theme.accent.opacity(0.18)) : AnyShapeStyle(Color.white.opacity(0.06)), in: Capsule())
                        }
                        .buttonStyle(.borderless)
                        .disabled(isLast)
                        .id(index)
                    }
                }
                .padding(.vertical, 2)
            }
            .onAppear { proxy.scrollTo(components.count - 1, anchor: .trailing) }
            .onChange(of: components.count) { _, count in withAnimation(.spring(response: 0.3, dampingFraction: 1)) { proxy.scrollTo(count - 1, anchor: .trailing) } }
        }
        .frame(height: 30)
    }

    private func folderHeader(_ path: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                navButton("chevron.left", label: "Back", enabled: !backHistory.isEmpty) { goBack() }
                navButton("chevron.right", label: "Forward", enabled: !forwardHistory.isEmpty) { goForward() }
                breadcrumb(path)
            }
            HStack(alignment: .center, spacing: 10) {
                OrbitIconBadge(systemName: "folder.fill", tint: theme.accent, size: 40, filled: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(folderName(path)).font(.title3.weight(.bold)).lineLimit(1)
                    Text(loading && entries.isEmpty ? "Reading folder…" : "\(total) item\(total == 1 ? "" : "s")")
                        .font(.caption).foregroundStyle(.secondary).contentTransition(.numericText())
                    Text(sorting.caption).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    OrbitHaptics.selection()
                    toggleFavorite(path)
                } label: {
                    Image(systemName: favorites.contains { $0.path == path } ? "star.fill" : "star")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(favorites.contains { $0.path == path } ? .yellow : .secondary)
                        .frame(width: 34, height: 34)
                        .background(.white.opacity(0.06), in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Favorite folder")
                PCFilesSortMenu(sorting: $sorting)
                    .disabled(!enabled || transferTitle != nil)
                Menu {
                    Button("Download this folder as ZIP", systemImage: "arrow.down.doc") { download([folderEntry(path)], preview: false) }
                    Button("Copy path", systemImage: "doc.on.doc") { UIPasteboard.general.string = path }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 34, height: 34)
                        .background(.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(.borderless)
                .disabled(!enabled || transferTitle != nil)
                .accessibilityLabel("Folder actions")
            }
            if selecting {
                HStack(spacing: 10) {
                    Text("\(selected.count) selected").font(.caption.weight(.semibold)).contentTransition(.numericText())
                    Spacer()
                    Button("Select loaded") { selected = Set(entries.map(\.path)) }
                    Button("Clear") { selected = [] }
                }
                .font(.caption)
                .buttonStyle(.borderless)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Locations

    @ViewBuilder private var locationsBody: some View {
        if !backHistory.isEmpty || !forwardHistory.isEmpty {
            Section {
                HStack(spacing: 8) {
                    navButton("chevron.left", label: "Back", enabled: !backHistory.isEmpty) { goBack() }
                    navButton("chevron.right", label: "Forward", enabled: !forwardHistory.isEmpty) { goForward() }
                    Text("All locations").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .orbitRow()
        }
        if let roots {
            if !roots.shortcuts.isEmpty {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 10)], spacing: 10) {
                        ForEach(roots.shortcuts) { location in
                            Button { open(location.path) } label: { locationTile(location.name, icon: folderIcon(for: location.name)) }
                                .buttonStyle(.orbitPressable)
                                .disabled(!enabled)
                        }
                    }
                    .padding(.vertical, 4)
                } header: { sectionTitle("Quick access", icon: "sparkles") }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
            if !favorites.isEmpty {
                Section {
                    ForEach(favorites) { favorite in
                        Button { open(favorite.path) } label: {
                            locationLabel(favorite.name, detail: favorite.path, icon: "star.fill", tint: .yellow)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { favorites.removeAll { $0.id == favorite.id }; saveFavorites() } label: { Label("Remove", systemImage: "star.slash") }
                        }
                        .contextMenu { Button("Remove favorite", role: .destructive) { favorites.removeAll { $0.id == favorite.id }; saveFavorites() } }
                    }
                } header: { sectionTitle("Favorites", icon: "star.fill") }
                .orbitRow(tint: .yellow)
            }
            Section {
                ForEach(roots.roots) { location in driveRow(location) }
            } header: { sectionTitle("Drives", icon: "internaldrive.fill") }
            .orbitRow()
            Section {
                Label("Files stay on your PC until you open or download them. Transfers use your trusted encrypted connection.", systemImage: "lock.shield")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .orbitRow()
        } else if loading {
            Section { HStack { ProgressView().tint(theme.accent); Text("Reading PC locations…").foregroundStyle(.secondary) } }.orbitRow()
        }
    }

    private func sectionTitle(_ title: String, icon: String) -> some View {
        Text(title)
            .font(.orbitSection)
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
    }

    private func locationTile(_ name: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            OrbitIconBadge(systemName: icon, tint: theme.accent, size: 36)
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlass(cornerRadius: 18, tint: theme.accent)
    }

    private func locationLabel(_ name: String, detail: String?, icon: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            OrbitIconBadge(systemName: icon, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(.primary)
                if let detail, detail != name {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }

    private func driveRow(_ location: PCFileLocation) -> some View {
        let letter = String(location.path.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: ":", with: "").prefix(1)).uppercased()
        let external = location.kind == "external"
        return Button { open(location.path) } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(external ? Color.orange.opacity(0.18) : theme.accent.opacity(0.16))
                        .frame(width: 36, height: 36)
                    Text(letter.isEmpty ? "?" : letter)
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(external ? Color.orange : theme.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(location.name).foregroundStyle(.primary).lineLimit(1)
                    Text(external ? "Removable drive" : "Local drive").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: external ? "externaldrive.fill" : "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
        }
        .disabled(!enabled)
    }

    private func folderIcon(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("desktop") { return "menubar.dock.rectangle" }
        if lower.contains("download") { return "arrow.down.circle.fill" }
        if lower.contains("document") { return "doc.text.fill" }
        if lower.contains("picture") || lower.contains("photo") { return "photo.fill" }
        if lower.contains("video") || lower.contains("movie") { return "film.fill" }
        if lower.contains("music") { return "music.note" }
        return "folder.fill"
    }

    // MARK: Folder contents

    @ViewBuilder private var folderRows: some View {
        Section {
            ForEach(entries) { entry in
                fileRow(entry)
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button { download([entry], preview: false) } label: {
                            Label(entry.isDirectory ? "ZIP" : "Save", systemImage: entry.isDirectory ? "arrow.down.doc" : "arrow.down.circle")
                        }
                        .tint(theme.accent)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { actionEntries = [entry]; confirmTrash = true } label: { Label("Recycle", systemImage: "trash") }
                        Button { actionEntries = [entry]; promptValue = ""; prompt = .move } label: { Label("Move", systemImage: "folder") }
                            .tint(.indigo)
                        Button { actionEntries = [entry]; promptValue = entry.name; prompt = .rename } label: { Label("Rename", systemImage: "pencil") }
                            .tint(.gray)
                    }
            }
            if loading { HStack { Spacer(); ProgressView().tint(theme.accent); Spacer() } }
            if !loading && entries.isEmpty {
                ContentUnavailableView(search.isEmpty ? "Empty folder" : "No matching files", systemImage: search.isEmpty ? "folder" : "magnifyingglass")
            }
            if entries.count < total {
                Button {
                    Task { await loadMore() }
                } label: {
                    Label("Load more · \(entries.count) of \(total)", systemImage: "arrow.down").font(.subheadline.weight(.semibold))
                }
                .disabled(loading)
            }
        } footer: {
            Text(truncated ? "This folder has more than 100,000 entries. Narrow your search or open a subfolder." : "Swipe right to save, left for more · Windows account permissions apply")
        }
        .orbitRow()
    }

    private func fileRow(_ entry: PCFileEntry) -> some View {
        let isSelected = selected.contains(entry.path)
        return HStack(spacing: 8) {
            Button {
                if selecting {
                    OrbitHaptics.selection()
                    if isSelected { selected.remove(entry.path) } else { selected.insert(entry.path) }
                } else if entry.isDirectory { open(entry.path) } else { download([entry], preview: entry.canPreview) }
            } label: {
                HStack(spacing: 12) {
                    if selecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? theme.accent : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    OrbitIconBadge(systemName: entry.symbol, tint: entry.isDirectory ? theme.accent : (theme.isFlat ? Color.white.opacity(0.85) : entry.tint), size: 34, filled: entry.isDirectory)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                        if !entry.detail.isEmpty { Text(entry.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                    if !selecting {
                        Image(systemName: entry.isDirectory ? "chevron.right" : entry.canPreview ? "eye" : "arrow.down.circle")
                            .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !selecting {
                Menu { fileActions(entry) } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).frame(minWidth: 32, minHeight: 36)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Actions for \(entry.name)")
            }
        }
        .padding(.vertical, 3)
        .listRowBackground(isSelected ? theme.accent.opacity(0.12) : nil)
        .disabled(!enabled || transferTitle != nil)
        .contextMenu { fileActions(entry) }
    }

    @ViewBuilder private func fileActions(_ entry: PCFileEntry) -> some View {
        if entry.isDirectory {
            Button("Download folder as ZIP", systemImage: "arrow.down.doc") { download([entry], preview: false) }
            Button("Favorite", systemImage: "star") { toggleFavorite(entry.path) }
        } else {
            if entry.canPreview { Button("Preview", systemImage: "eye") { download([entry], preview: true) } }
            Button("Download / Save to Files", systemImage: "square.and.arrow.down") { download([entry], preview: false) }
        }
        Button("Rename", systemImage: "pencil") { actionEntries = [entry]; promptValue = entry.name; prompt = .rename }
        Button("Move", systemImage: "folder") { actionEntries = [entry]; promptValue = ""; prompt = .move }
        Button("Recycle", systemImage: "trash", role: .destructive) { actionEntries = [entry]; confirmTrash = true }
    }

    @ToolbarContentBuilder private var fileToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let currentPath {
                Button(selecting ? "Done" : "Select") {
                    OrbitHaptics.tap()
                    selecting.toggle()
                    selected = []
                }
                .disabled(!enabled)
                Menu {
                    Section("Add to \(folderName(currentPath))") {
                        Button("New folder", systemImage: "folder.badge.plus") { actionEntries = []; promptValue = ""; prompt = .folder }
                        Button("Upload from Files", systemImage: "square.and.arrow.up") { importMode = .files; showImporter = true }
                        Button("Upload Folder", systemImage: "folder.badge.plus") { importMode = .folder; showImporter = true }
                        Button("Upload photos or videos", systemImage: "photo.on.rectangle.angled") { showPhotoPicker = true }
                    }
                    Section("Photo & video format") {
                        Picker("Photo & video format", selection: $keepOriginalPhotos) {
                            Text("Windows-ready (JPEG / H.264)").tag(false)
                            Text("Originals (HEIC / HEVC)").tag(true)
                        }
                        .pickerStyle(.inline)
                    }
                    Button("Refresh", systemImage: "arrow.clockwise") { refreshID = UUID() }
                } label: { Image(systemName: "plus.circle") }
                .disabled(!enabled || transferTitle != nil)
                .accessibilityLabel("Add or upload")
            } else {
                Button { refreshID = UUID() } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(!enabled || transferTitle != nil)
                    .accessibilityLabel("Refresh locations")
            }
        }
        if selecting && !selected.isEmpty {
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Download", systemImage: "arrow.down.circle") { download(entries.filter { selected.contains($0.path) }, preview: false) }
                    .disabled(!enabled || transferTitle != nil || !entries.contains { selected.contains($0.path) })
                Spacer()
                Button("Move", systemImage: "folder") { actionEntries = entries.filter { selected.contains($0.path) }; promptValue = ""; prompt = .move }
                    .disabled(!enabled || transferTitle != nil)
                Spacer()
                Button("Recycle", systemImage: "trash", role: .destructive) { actionEntries = entries.filter { selected.contains($0.path) }; confirmTrash = true }
                    .disabled(!enabled || transferTitle != nil)
            }
        }
    }

    private var transferCard: some View {
        HStack(spacing: 12) {
            ZStack {
                OrbitRingGauge(progress: transferIndeterminate ? nil : transferProgress, lineWidth: 4, tint: theme.accent)
                    .frame(width: 44, height: 44)
                if transferIndeterminate {
                    ProgressView().controlSize(.small).tint(theme.accent)
                } else {
                    Text(verbatim: "\(Int(transferProgress * 100))")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.6)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(transferTitle ?? "Transfer").font(.subheadline.weight(.semibold)).lineLimit(2)
                HStack {
                    Text(transferIndeterminate ? transferPhase : "\(Int(transferProgress * 100))% · \(transferPhase)")
                    Spacer()
                    if transferSpeed > 0 { Text("\(ByteCountFormatter.string(fromByteCount: Int64(transferSpeed), countStyle: .file))/s").monospacedDigit() }
                }.font(.caption).foregroundStyle(.secondary)
                if !transferIndeterminate {
                    ProgressView(value: transferProgress).tint(theme.accent)
                }
            }
            Button {
                OrbitHaptics.warning()
                cancelTransfer()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.07), in: Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Cancel transfer")
        }
        .padding(14)
        .liquidGlass(cornerRadius: 20, tint: theme.accent, elevated: true)
    }

    private func promptSheet(_ kind: PCFilePrompt) -> some View {
        NavigationStack {
            Form {
                Section {
                    TextField(kind == .move ? "Destination folder, e.g. D:\\Documents" : "Name", text: $promptValue)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if kind == .move {
                        Text("Enter the full path of an existing folder on your PC.").font(.caption).foregroundStyle(.secondary)
                        if !favorites.isEmpty {
                            ForEach(favorites) { favorite in Button(favorite.name) { promptValue = favorite.path } }
                        }
                        if let roots {
                            ForEach(roots.shortcuts) { location in Button(location.name) { promptValue = location.path } }
                        }
                    }
                }
                if kind == .move && actionEntries.count > 1 {
                    Text("\(actionEntries.count) items will be moved. Existing files are never overwritten.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .orbitListChrome()
            .navigationTitle(kind == .folder ? "New folder" : kind == .rename ? "Rename" : "Move items")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { prompt = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(kind == .folder ? "Create" : kind == .rename ? "Rename" : "Move") { submitPrompt(kind) }
                        .disabled(promptValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !enabled)
                }
            }
        }
        .orbitAppearance()
        .presentationDetents([.medium, .large])
    }

    @MainActor private func refresh() async {
        guard enabled else { return }
        let generation = vm.connectionID
        let requestedPath = currentPath
        loading = true
        error = nil
        loadFavorites()
        defer { if vm.connectionID == generation { loading = false } }
        do {
            let client = try vm.companionClient()
            if let requestedPath {
                let requestedSorting = sorting
                var query = requestedSorting.listQuery
                query["path"] = requestedPath; query["search"] = search
                let page: PCFilePage = try await client.get(path: "/api/files/list", query: query)
                try Task.checkCancellation()
                guard vm.connectionID == generation && currentPath == requestedPath && sorting == requestedSorting else { return }
                entries = requestedSorting.isApplied(by: page.sorting) ? page.entries : requestedSorting.sorted(page.entries)
                parentPath = page.parentPath; total = page.total; truncated = page.truncated == true
                selected.formIntersection(Set(entries.map(\.path)))
            } else {
                let locations: PCFileRoots = try await client.get(path: "/api/files/roots")
                try Task.checkCancellation()
                guard vm.connectionID == generation && currentPath == nil else { return }
                roots = locations
            }
        } catch is CancellationError { } catch {
            if vm.connectionID == generation { self.error = error.localizedDescription }
        }
    }

    @MainActor private func loadMore() async {
        guard enabled, let path = currentPath, !loading else { return }
        let generation = vm.connectionID
        let requestedSearch = search, requestedSorting = sorting
        loading = true
        defer { if vm.connectionID == generation { loading = false } }
        do {
            var query = requestedSorting.listQuery
            query["path"] = path; query["search"] = search; query["offset"] = String(entries.count)
            let page: PCFilePage = try await vm.companionClient().get(path: "/api/files/list", query: query)
            guard vm.connectionID == generation && currentPath == path && search == requestedSearch && sorting == requestedSorting else { return }
            let previous = Set(entries.map(\.path))
            entries += page.entries.filter { !previous.contains($0.path) }
            // An older companion pages in its own order: keep what is loaded in the chosen order.
            if !requestedSorting.isApplied(by: page.sorting) { entries = requestedSorting.sorted(entries) }
            total = page.total
        } catch { if vm.connectionID == generation { self.error = error.localizedDescription } }
    }

    private var navigationLocation: PCFileNavigationLocation {
        PCFileNavigationLocation(path: currentPath, search: search)
    }

    private func open(_ path: String?) {
        guard currentPath != path else { return }
        backHistory.append(navigationLocation)
        if backHistory.count > 100 { backHistory.removeFirst() }
        forwardHistory = []
        restoreLocation(PCFileNavigationLocation(path: path, search: ""))
    }

    private func goBack() {
        guard let previous = backHistory.popLast() else { return }
        forwardHistory.append(navigationLocation)
        restoreLocation(previous)
    }

    private func goForward() {
        guard let next = forwardHistory.popLast() else { return }
        backHistory.append(navigationLocation)
        restoreLocation(next)
    }

    private func restoreLocation(_ location: PCFileNavigationLocation) {
        currentPath = location.path; search = location.search
        parentPath = nil; entries = []; total = 0; selected = []; selecting = false; error = nil; notice = nil
    }

    private func folderEntry(_ path: String) -> PCFileEntry {
        let name = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? "PC files"
        return PCFileEntry(name: name, path: path, isDirectory: true, sizeBytes: nil, modifiedAt: nil, canPreview: false)
    }

    private func resetConnection() {
        cancelTransfer(); roots = nil; currentPath = nil; parentPath = nil; backHistory = []; forwardHistory = []; entries = []; favorites = []; selected = []; selecting = false
        actionEntries = []; prompt = nil; confirmTrash = false; previewURL = nil; showShare = false; error = nil; notice = nil; search = ""; loading = false
        loadFavorites()
    }

    private func loadFavorites() {
        favorites = UserDefaults.standard.data(forKey: favoritesKey).flatMap { try? JSONDecoder().decode([PCFileFavorite].self, from: $0) } ?? []
    }
    private func saveFavorites() { if let data = try? JSONEncoder().encode(favorites) { UserDefaults.standard.set(data, forKey: favoritesKey) } }
    private func toggleFavorite(_ path: String) {
        if favorites.contains(where: { $0.path == path }) { favorites.removeAll { $0.path == path } }
        else {
            let name = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? path
            favorites.append(PCFileFavorite(name: name, path: path))
        }
        saveFavorites()
    }

    private func cancelTransfer() {
        transferTask?.cancel(); transferTask = nil; transferID = UUID(); transferTitle = nil; transferProgress = 0; transferSpeed = 0; transferIndeterminate = false; transferPhase = "encrypted transfer"
    }

    private func cleanTemporaryFiles() {
        guard previewURL == nil && !showShare && transferTitle == nil else { return }
        for url in temporaryFiles { try? FileManager.default.removeItem(at: url) }
        temporaryFiles = []
    }

    private func beginProgress(size: Int64) {
        transferTotalBytes = size; transferSpeed = 0; transferProgress = 0; lastProgressBytes = 0; lastProgressTime = Date()
        transferIndeterminate = false; transferPhase = "encrypted transfer"
    }

    private func progressHandler(_ identifier: UUID, generation: Int) -> @Sendable (Double) -> Void {
        { progress in Task { @MainActor in
            guard transferID == identifier && vm.connectionID == generation else { return }
            transferProgress = min(1, max(0, progress))
            let elapsed = Date().timeIntervalSince(lastProgressTime)
            if elapsed >= 0.25 {
                let bytes = Double(transferTotalBytes) * transferProgress
                transferSpeed = max(0, (bytes - lastProgressBytes) / elapsed)
                lastProgressBytes = bytes; lastProgressTime = Date()
            }
        } }
    }

    private func download(_ items: [PCFileEntry], preview: Bool) {
        guard enabled, !items.isEmpty, transferTitle == nil else { return }
        if preview && items.contains(where: { ($0.sizeBytes ?? Int64.max) > pcFilePreviewLimit }) {
            error = "Preview is limited to 64 MB per file. Choose Download / Save to Files for larger files."
            return
        }
        let client: OrbitAPIClient
        do { client = try vm.companionClient() } catch { self.error = error.localizedDescription; return }
        let generation = vm.connectionID
        let identifier = UUID(); transferID = identifier
        transferProgress = 0; transferTitle = "Downloading \(items[0].name)"; error = nil; notice = nil
        transferTask = Task { @MainActor in
            defer { if transferID == identifier { transferTitle = nil; transferTask = nil } }
            var downloads: [URL] = []
            do {
                for (index, item) in items.enumerated() {
                    try Task.checkCancellation()
                    guard generation == vm.connectionID else { throw CancellationError() }
                    let url: URL
                    if item.isDirectory {
                        url = try await downloadArchive(item, index: index, count: items.count, client: client, identifier: identifier, generation: generation)
                    } else {
                        beginProgress(size: item.sizeBytes ?? 0)
                        transferTitle = "Downloading \(item.name) · \(index + 1)/\(items.count)"
                        url = try await client.download(path: "/api/files/download", query: ["path": item.path], progress: progressHandler(identifier, generation: generation))
                    }
                    downloads.append(url)
                    temporaryFiles.append(url)
                }
                try Task.checkCancellation()
                guard generation == vm.connectionID && transferID == identifier else { return }
                if preview, let first = downloads.first {
                    // The PC file may have grown after its directory metadata
                    // was read. Verify the local payload before Quick Look.
                    let downloadedSize = try first.resourceValues(forKeys: [.fileSizeKey]).fileSize
                    if let downloadedSize, Int64(downloadedSize) <= pcFilePreviewLimit {
                        previewURL = first
                    } else {
                        notice = "This file exceeds the 64 MB preview limit. Save or share it instead."
                        shareURLs = downloads; showShare = true
                    }
                } else { shareURLs = downloads; showShare = true }
                selected = []; selecting = false
            } catch is CancellationError {
                for url in downloads { try? FileManager.default.removeItem(at: url) }
            } catch {
                if generation == vm.connectionID && transferID == identifier { self.error = error.localizedDescription }
            }
        }
    }

    @MainActor private func downloadArchive(_ folder: PCFileEntry, index: Int, count: Int, client: OrbitAPIClient,
                                           identifier: UUID, generation: Int) async throws -> URL {
        transferTitle = "Preparing \(folder.name).zip · \(index + 1)/\(count)"
        transferProgress = 0; transferSpeed = 0; transferIndeterminate = true; transferPhase = "Checking folder contents…"
        // An unstructured request can finish returning its job ID after a
        // cancellation, allowing the matching server job to be removed.
        let preparation = Task { () throws -> PCFileArchiveJob in
            try await client.send(path: "/api/files/archive", body: PCFilePathRequest(path: folder.path))
        }
        var job = try await preparation.value
        let jobID = job.id
        guard jobID.count == 32 && jobID.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw NSError(domain: "Orbit.Files", code: 3, userInfo: [NSLocalizedDescriptionKey: "The PC returned an invalid folder transfer. Update Orbit Agent and try again."])
        }
        defer {
            let path = "/api/files/archive/\(jobID)"
            Task { _ = try? await client.data(path, method: "DELETE") }
        }
        let deadline = Date().addingTimeInterval(150)
        while true {
            try Task.checkCancellation()
            guard generation == vm.connectionID && identifier == transferID else { throw CancellationError() }
            guard job.id == jobID else {
                throw NSError(domain: "Orbit.Files", code: 3, userInfo: [NSLocalizedDescriptionKey: "The folder transfer changed unexpectedly. Start the download again."])
            }
            if job.status == "ready" { break }
            guard Date() < deadline else {
                throw NSError(domain: "Orbit.Files", code: 4, userInfo: [NSLocalizedDescriptionKey: "This folder is taking too long to prepare. Choose a smaller folder and try again."])
            }
            if job.status == "failed" || job.status == "cancelling" {
                throw NSError(domain: "Orbit.Files", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: job.error ?? "Folder download was cancelled. Start it again when ready."])
            }
            transferIndeterminate = job.status == "scanning"
            transferProgress = min(1, max(0, job.progress))
            transferPhase = transferIndeterminate ? "Checking folder contents…" : "preparing ZIP · \(job.totalEntries) items"
            try await Task.sleep(for: .milliseconds(400))
            job = try await client.get(path: "/api/files/archive/\(jobID)")
        }
        beginProgress(size: job.archiveBytes ?? 0)
        transferTitle = "Downloading \(job.name) · \(index + 1)/\(count)"
        return try await client.download(path: "/api/files/archive/\(jobID)/download", query: [:],
                                         progress: progressHandler(identifier, generation: generation))
    }

    private func uploadFiles(_ urls: [URL], securityScoped: Bool, unreadable: Int = 0) {
        guard enabled, let directory = currentPath, !urls.isEmpty, transferTitle == nil else { return }
        let client: OrbitAPIClient
        do { client = try vm.companionClient() } catch { self.error = error.localizedDescription; return }
        let generation = vm.connectionID
        let identifier = UUID(); transferID = identifier
        transferTitle = "Preparing upload…"; transferProgress = 0; error = nil; notice = nil
        transferTask = Task { @MainActor in
            var completed = 0
            var renamed = 0
            defer {
                if !securityScoped {
                    for url in urls {
                        try? FileManager.default.removeItem(at: url)
                        let folder = url.deletingLastPathComponent()
                        if folder.lastPathComponent.hasPrefix("OrbitPhotos-") { try? FileManager.default.removeItem(at: folder) }
                    }
                }
                if transferID == identifier { transferTitle = nil; transferTask = nil; refreshID = UUID() }
            }
            do {
                for (index, url) in urls.enumerated() {
                    try Task.checkCancellation()
                    guard generation == vm.connectionID else { throw CancellationError() }
                    let access = securityScoped && url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                        throw NSError(domain: "Orbit.Files", code: 1, userInfo: [NSLocalizedDescriptionKey: "Select files rather than folders. Folder uploads are not supported."])
                    }
                    beginProgress(size: Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
                    let name = OrbitFileNames.windowsSafe(url.lastPathComponent) ?? "Upload \(index + 1)"
                    transferTitle = "Uploading \(name) · \(index + 1)/\(urls.count)"
                    // A name that is already taken on the PC becomes "name (2).ext": nothing is overwritten.
                    let saved = try await client.uploadAvoidingConflicts(directory: directory, name: name, file: url,
                                                                         progress: progressHandler(identifier, generation: generation))
                    if saved != name { renamed += 1 }
                    completed += 1
                }
                if generation == vm.connectionID && transferID == identifier {
                    var parts = ["Uploaded \(completed) file\(completed == 1 ? "" : "s") to \(folderName(directory))."]
                    if renamed > 0 { parts.append("\(renamed) renamed because the name was already taken.") }
                    if unreadable > 0 { parts.append("\(unreadable) item\(unreadable == 1 ? "" : "s") could not be exported from Photos.") }
                    notice = parts.joined(separator: " ")
                }
            } catch is CancellationError { } catch {
                if generation == vm.connectionID && transferID == identifier { self.error = "\(completed > 0 ? "\(completed) file(s) uploaded. " : "")\(error.localizedDescription)" }
            }
        }
    }

    /// Files and folders picked in the Files app (Upload from Files / Upload Folder). Folders are recreated
    /// on the PC with everything inside them (a taken top-level name becomes "Name (2)"); .DS_Store-style
    /// junk and symbolic links are left out. Access to the picked items is held until the upload ends.
    private func uploadItems(_ urls: [URL]) {
        guard enabled, let directory = currentPath, !urls.isEmpty, transferTitle == nil else { return }
        let client: OrbitAPIClient
        do { client = try vm.companionClient() } catch { self.error = error.localizedDescription; return }
        let generation = vm.connectionID
        let identifier = UUID(); transferID = identifier
        let destination = folderName(directory)
        transferTitle = "Preparing upload…"; transferProgress = 0; transferSpeed = 0; transferIndeterminate = true
        transferPhase = "Reading the selected items…"; error = nil; notice = nil
        transferTask = Task { @MainActor in
            let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer {
                for url in scoped { url.stopAccessingSecurityScopedResource() }
                if transferID == identifier { transferTitle = nil; transferTask = nil; transferIndeterminate = false; refreshID = UUID() }
            }
            do {
                let plan = try await Task.detached(priority: .userInitiated) { try OrbitUploadPlan.make(from: urls) }.value
                try Task.checkCancellation()
                guard generation == vm.connectionID, transferID == identifier else { throw CancellationError() }
                guard !plan.isEmpty else {
                    throw OrbitError(message: "Nothing to upload: the selection only had system files or links.")
                }
                let onlyOneFolder = plan.topFolderCount == 1 && plan.files.allSatisfy { $0.parent != nil }
                let label = onlyOneFolder ? plan.folders[0].name : "\(plan.files.count) file\(plan.files.count == 1 ? "" : "s")"
                beginProgress(size: plan.totalBytes)
                transferTitle = "Uploading \(label)"
                let summary = try await OrbitUploader.run(plan, into: directory, client: client,
                                                          progress: uploadProgressHandler(identifier, generation: generation, label: label))
                guard generation == vm.connectionID, transferID == identifier else { return }
                let text = summary.message(destination: destination)
                if summary.hasProblems { error = text } else { notice = text }
            } catch is CancellationError {
                if generation == vm.connectionID { notice = "Upload cancelled. Files that had finished stay on the PC." }
            } catch {
                if generation == vm.connectionID && transferID == identifier { self.error = error.localizedDescription }
            }
        }
    }

    private func uploadProgressHandler(_ identifier: UUID, generation: Int, label: String) -> @Sendable (OrbitUploadProgress) -> Void {
        { state in Task { @MainActor in
            guard transferID == identifier && vm.connectionID == generation else { return }
            transferIndeterminate = state.phase == .folders
            transferTitle = state.currentName.isEmpty ? "Uploading \(label)" : "Uploading \(label) · \(state.currentName)"
            transferPhase = state.detail
            // Byte reports of a finished file can arrive late; the bar never moves back.
            transferProgress = max(transferProgress, state.fraction)
            let elapsed = Date().timeIntervalSince(lastProgressTime)
            if elapsed >= 0.25 {
                let bytes = Double(state.bytesDone)
                transferSpeed = max(0, (bytes - lastProgressBytes) / elapsed)
                lastProgressBytes = bytes; lastProgressTime = Date()
            }
        } }
    }

    private static let photoStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter
    }()

    /// Items picked in Photos: each one is exported (JPEG / H.264 unless originals are chosen), given a
    /// Windows-safe name and then uploaded exactly like files from the Files app.
    private func uploadPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        guard enabled, currentPath != nil, transferTitle == nil else { photos = []; return }
        let generation = vm.connectionID
        let identifier = UUID(); transferID = identifier
        transferTitle = "Preparing \(items.count) item\(items.count == 1 ? "" : "s") from Photos"
        transferProgress = 0; transferSpeed = 0; transferIndeterminate = true
        transferPhase = keepOriginalPhotos ? "Reading originals…" : "Converting to JPEG / H.264…"
        error = nil; notice = nil
        let stamp = Self.photoStampFormatter.string(from: Date())
        transferTask = Task { @MainActor in
            var prepared: [URL] = []
            var unreadable = 0
            defer {
                photos = []
                if transferID == identifier { transferTask = nil; transferTitle = nil; transferIndeterminate = false }
            }
            do {
                for (index, item) in items.enumerated() {
                    try Task.checkCancellation()
                    guard generation == vm.connectionID, transferID == identifier else { throw CancellationError() }
                    transferPhase = "Exporting \(index + 1) of \(items.count) from Photos…"
                    guard let exported = try? await item.loadTransferable(type: PCPhotoTransfer.self) else { unreadable += 1; continue }
                    let name = PCPhotoTransfer.uploadName(for: exported.url, index: index, count: items.count, stamp: stamp)
                    let destination = exported.url.deletingLastPathComponent().appendingPathComponent(name)
                    if destination != exported.url { try FileManager.default.moveItem(at: exported.url, to: destination) }
                    prepared.append(destination)
                }
                try Task.checkCancellation()
                guard generation == vm.connectionID, transferID == identifier else { throw CancellationError() }
                guard !prepared.isEmpty else {
                    throw OrbitError(message: "Photos could not export the selected item\(items.count == 1 ? "" : "s"). If they are kept in iCloud, check the internet connection and try again.")
                }
                temporaryFiles += prepared.map { $0.deletingLastPathComponent() }
                transferTask = nil; transferTitle = nil; transferIndeterminate = false
                uploadFiles(prepared, securityScoped: false, unreadable: unreadable)
            } catch {
                for url in prepared { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                if !(error is CancellationError), generation == vm.connectionID, transferID == identifier { self.error = error.localizedDescription }
            }
        }
    }

    private func submitPrompt(_ kind: PCFilePrompt) {
        let value = promptValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let targets = actionEntries
        let directory = currentPath
        prompt = nil
        performOperation(title: kind == .folder ? "Creating folder…" : kind == .rename ? "Renaming…" : "Moving items…") { client in
            if kind == .folder, let directory {
                let _: PCFileResult = try await client.send(path: "/api/files/mkdir", body: PCFileNameRequest(parent: directory, name: value))
            } else if kind == .rename, let item = targets.first {
                let _: PCFileResult = try await client.send(path: "/api/files/rename", body: PCFileRenameRequest(path: item.path, name: value))
            } else if kind == .move {
                for item in targets {
                    try Task.checkCancellation()
                    let _: PCFileResult = try await client.send(path: "/api/files/move", body: PCFileMoveRequest(path: item.path, destinationDirectory: value))
                }
            }
        }
    }

    private func recycleSelection() {
        let targets = actionEntries
        performOperation(title: "Moving to Recycle Bin…") { client in
            for item in targets {
                try Task.checkCancellation()
                let _: PCFileResult = try await client.send(path: "/api/files/trash", body: PCFilePathRequest(path: item.path))
            }
        }
    }

    private func performOperation(title: String, work: @escaping (OrbitAPIClient) async throws -> Void) {
        guard enabled, transferTitle == nil else { return }
        let client: OrbitAPIClient
        do { client = try vm.companionClient() } catch { self.error = error.localizedDescription; return }
        let generation = vm.connectionID
        let identifier = UUID(); transferID = identifier
        transferTitle = title; transferProgress = 0; error = nil; notice = nil
        transferTask = Task { @MainActor in
            defer {
                if transferID == identifier { transferTitle = nil; transferTask = nil; selected = []; selecting = false; actionEntries = []; refreshID = UUID() }
            }
            do {
                try Task.checkCancellation()
                guard generation == vm.connectionID else { throw CancellationError() }
                try await work(client)
                guard generation == vm.connectionID && transferID == identifier else { return }
                notice = "Operation completed."
            } catch is CancellationError { } catch {
                if generation == vm.connectionID && transferID == identifier { self.error = error.localizedDescription }
            }
        }
    }
}

/// The Sort button of a PC folder: Name / Date Modified / Size / Kind, the direction in plain words
/// ("Newest first", "A to Z"…) and Folders first. The choice is kept in `orbit.files.sorting.v1`.
private struct PCFilesSortMenu: View {
    @Binding var sorting: OrbitFileSorting

    var body: some View {
        Menu {
            Section("Sort by") {
                Picker("Sort by", selection: Binding(get: { sorting.key }, set: { key in OrbitHaptics.selection(); sorting.select(key) })) {
                    ForEach(OrbitFileSortKey.allCases) { key in Label(key.title, systemImage: key.symbol).tag(key) }
                }
                .pickerStyle(.inline)
            }
            Section("Order") {
                Picker("Order", selection: $sorting.ascending) {
                    // The natural direction first: Newest first, Largest first, A to Z.
                    ForEach([sorting.key.defaultAscending, !sorting.key.defaultAscending], id: \.self) { ascending in
                        Text(sorting.key.directionTitle(ascending: ascending)).tag(ascending)
                    }
                }
                .pickerStyle(.inline)
            }
            Section {
                Toggle("Folders first", systemImage: "folder", isOn: $sorting.foldersFirst)
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 13, weight: .bold))
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.06), in: Circle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Sort")
        .accessibilityValue(sorting.caption)
    }
}

private struct PCFileShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: urls, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) { }
}

/// One item exported from the Photos picker into its own temporary folder. Videos are matched first,
/// so a Live Photo arrives as its still image rather than as a bundle.
private struct PCPhotoTransfer: Transferable {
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

    /// Keeps a meaningful original name ("IMG_1234.JPG") with Windows-invalid characters replaced; a
    /// generated or empty one becomes "Photo 2026-10-21 19.41.12.jpg", numbered when several were picked.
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
