import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private enum PCFilePrompt: String, Identifiable { case folder, rename, move; var id: String { rawValue } }
private enum PCFileImportMode { case files, folder }

/// One folder on the PC (§5.4): "Search in Downloads", the caption "142 items · Newest first", the rows, and the
/// toolbar's Sort ⇅ and Add +. The title menu holds the folder's own actions (Select, Favorites, Download as
/// ZIP, Copy path). Subfolders push onto the same stack, so the back button's long-press menu is the breadcrumb.
struct PCFolderView: View {
    @ObservedObject var store: PCFilesStore
    let route: PCFolderRoute

    @State private var entries: [PCFileEntry] = []
    @State private var total = 0
    @State private var truncated = false
    @State private var loading = false
    @State private var loadedOnce = false
    @State private var search = ""
    @State private var child: PCFolderRoute?
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var prompt: PCFilePrompt?
    @State private var promptValue = ""
    @State private var actionEntries: [PCFileEntry] = []
    @State private var confirmRecycle = false
    @State private var showImporter = false
    @State private var importMode: PCFileImportMode = .files
    @State private var photos: [PhotosPickerItem] = []
    /// Presented from the List, not from inside the Add menu: a picker living in a Menu never appears.
    @State private var showPhotoPicker = false
    @State private var reloadID = UUID()
    /// Files or folders from another app are being dragged over the list.
    @State private var isDropTargeted = false
    /// Name / date / size / kind, direction and folders on top; kept between launches and folders.
    @AppStorage("orbit.files.sorting.v1") private var sorting: OrbitFileSorting = .standard
    /// Off (default, like iOS's "Transfer to Mac or PC: Automatic"): JPEG and H.264 that open anywhere on Windows.
    /// On: the untouched HEIC/HEVC originals.
    @AppStorage("orbit.files.keepOriginalPhotos") private var keepOriginalPhotos = false
    @Environment(\.orbitPalette) private var palette

    private var vm: OrbitViewModel { store.vm }
    private var canAct: Bool { store.isLive && !store.isBusy }
    private var queryIdentity: String {
        "\(vm.connectionID)|\(vm.isDemoMode)|\(vm.metrics.isOnline)|\(search)|\(sorting.rawValue)|\(reloadID)"
    }

    var body: some View {
        List {
            if !store.canBrowse {
                PCFilesOfflineState(vm: vm)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                if let message = store.message {
                    Section {
                        PCFilesMessageRow(message: message) { store.message = nil }
                    }
                    .orbitRow()
                }
                rows
            }
        }
        .listStyle(.insetGrouped)
        .orbitListChrome()
        // Drag and drop from other apps (Files, Photos, Safari…): files and whole folders upload into this folder
        // through the same pipeline as + › Upload files / Upload a folder.
        .onDrop(of: PCDroppedItem.acceptedTypes, isTargeted: $isDropTargeted) { providers in
            guard canAct, !providers.isEmpty else { return false }
            store.uploadDropped(providers, into: route.path)
            return true
        }
        .overlay { dropHighlight }
        .animation(OrbitMotion.quick, value: isDropTargeted)
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleMenu { titleMenu }
        .searchable(text: $search, prompt: Text("Search in \(route.name)"))
        .toolbar { toolbar }
        .navigationDestination(item: $child) { route in PCFolderView(store: store, route: route) }
        .task(id: queryIdentity) {
            if !search.isEmpty {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
            await load()
        }
        .refreshable { await load() }
        .onChange(of: store.change) { _, change in
            if change?.path == route.path { reloadID = UUID() }
        }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            store.uploadPhotos(items, into: route.path, keepOriginals: keepOriginalPhotos)
            photos = []
        }
        .modifier(PCFilesPresentations(store: store, screen: route.path))
        .sheet(item: $prompt) { kind in promptSheet(kind) }
        // One importer for both modes: two .fileImporter modifiers on the same view do not both present.
        .fileImporter(isPresented: $showImporter, allowedContentTypes: importMode == .folder ? [.folder] : [.item],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): store.upload(urls, into: route.path)
            case .failure(let failure): store.show(failure)
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photos, maxSelectionCount: 50, selectionBehavior: .ordered,
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: keepOriginalPhotos ? .current : .compatible)
        .confirmationDialog(recycleTitle, isPresented: $confirmRecycle, titleVisibility: .visible) {
            Button("Recycle", role: .destructive) {
                store.recycle(actionEntries, in: route.path)
                endSelection()
            }
            Button("Cancel", role: .cancel) { actionEntries = [] }
        } message: {
            Text("Windows moves them to the Recycle Bin. Orbit never deletes anything permanently.")
        }
        .animation(OrbitMotion.state, value: selecting)
    }

    /// While a drag hovers: an accent outline around the list and what a drop will do.
    @ViewBuilder private var dropHighlight: some View {
        if isDropTargeted {
            RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous)
                .strokeBorder(canAct ? palette.accent : palette.text3, lineWidth: 2)
                .padding(8)
                .overlay(alignment: .top) {
                    Label(canAct ? "Drop to upload to \(route.name)" : "Connect to upload", systemImage: "arrow.up.doc")
                        .font(.orbitSubheadStrong)
                        .foregroundStyle(palette.text1)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .orbitGlass(in: Capsule())
                        .padding(.top, 20)
                        .padding(.horizontal, 24)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
                .accessibilityHidden(true)
        }
    }

    private var recycleTitle: String {
        actionEntries.count == 1 ? "Move “\(actionEntries[0].name)” to the Recycle Bin?" : "Move \(actionEntries.count) items to the Recycle Bin?"
    }

    // MARK: Rows

    @ViewBuilder private var rows: some View {
        Section {
            ForEach(entries) { entry in
                row(entry)
            }
            if loading && entries.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Reading \(route.name)…").font(.orbitSubhead).foregroundStyle(palette.text2)
                }
                .frame(maxWidth: .infinity, minHeight: OrbitSpacing.rowMinHeight)
            } else if loadedOnce && entries.isEmpty {
                emptyFolder
            }
            if entries.count < total {
                Button {
                    Task { await loadMore() }
                } label: {
                    HStack(spacing: 8) {
                        if loading { ProgressView() }
                        Text("Show more · \(entries.count.formatted()) of \(total.formatted())")
                    }
                    .frame(maxWidth: .infinity, minHeight: OrbitSpacing.minTapTarget)
                }
                .buttonStyle(OrbitTextButtonStyle())
                .disabled(loading)
            }
        } header: {
            if loadedOnce || !entries.isEmpty {
                HStack(spacing: 8) {
                    Text(verbatim: PCFolderCaption.text(total: total, sorting: sorting))
                        .contentTransition(.numericText())
                    if selecting {
                        Spacer(minLength: 8)
                        Text("\(selected.count) selected")
                    }
                }
                .font(.orbitFootnote)
                .foregroundStyle(palette.text2)
                .textCase(nil)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
        } footer: {
            if truncated {
                Text("This folder has more than 100,000 items. Search, or open a subfolder.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
            }
        }
        .orbitRow()
    }

    @ViewBuilder private var emptyFolder: some View {
        if search.isEmpty {
            OrbitEmptyState(icon: "folder", title: "Empty folder",
                            message: store.isDemo ? "Nothing in this sample folder." : "Upload photos, files or a whole folder with +.")
                .listRowBackground(Color.clear)
        } else {
            OrbitEmptyState(icon: "magnifyingglass", title: "No results",
                            message: "Nothing in \(route.name) matches “\(search)”.")
                .listRowBackground(Color.clear)
        }
    }

    private func row(_ entry: PCFileEntry) -> some View {
        PCFileRow(entry: entry, sortKey: sorting.key, selecting: selecting, isSelected: selected.contains(entry.path),
                  onTap: { tap(entry) }) {
            actions(for: entry)
        }
        .listRowBackground(selected.contains(entry.path) ? palette.surface3 : palette.surface1)
        .contextMenu { if !selecting { actions(for: entry) } }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if store.isLive && !selecting {
                Button(role: .destructive) { askRecycle([entry]) } label: { Label("Recycle", systemImage: "trash") }
                Button { startRename(entry) } label: { Label("Rename", systemImage: "pencil") }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if store.isLive && !selecting {
                Button { store.download([entry], as: .save) } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
                .tint(palette.accent)
                .disabled(store.isBusy)
            }
        }
    }

    private func tap(_ entry: PCFileEntry) {
        if selecting {
            OrbitHaptics.selection()
            if selected.contains(entry.path) { selected.remove(entry.path) } else { selected.insert(entry.path) }
        } else if entry.isDirectory {
            child = PCFolderRoute(path: entry.path, name: entry.name)
        } else if store.isLive {
            store.download([entry], as: entry.canPreview ? .preview : .share)
        }
    }

    /// The row's ••• and context menu: only what the PC Companion can do.
    @ViewBuilder private func actions(for entry: PCFileEntry) -> some View {
        Group {
            if !entry.isDirectory && entry.canPreview {
                Button("Quick Look", systemImage: "eye") { store.download([entry], as: .preview) }
            }
            Button(entry.isDirectory ? "Download as ZIP" : "Download", systemImage: "arrow.down.circle") {
                store.download([entry], as: .save)
            }
            Button("Share", systemImage: "square.and.arrow.up") { store.download([entry], as: .share) }
        }
        .disabled(!canAct)
        Section {
            Group {
                Button("Rename", systemImage: "pencil") { startRename(entry) }
                Button("Move", systemImage: "folder") { actionEntries = [entry]; promptValue = ""; prompt = .move }
            }
            .disabled(!canAct)
            if entry.isDirectory {
                Button(store.isFavorite(entry.path) ? "Remove from Favorites" : "Add to Favorites",
                       systemImage: store.isFavorite(entry.path) ? "star.slash" : "star") {
                    store.toggleFavorite(entry.path, name: entry.name)
                }
            }
            Button("Copy path", systemImage: "doc.on.doc") { UIPasteboard.general.string = entry.path }
        }
        Section {
            Button("Recycle", systemImage: "trash", role: .destructive) { askRecycle([entry]) }
                .disabled(!canAct)
        }
    }

    private func startRename(_ entry: PCFileEntry) {
        guard canAct else { return }
        actionEntries = [entry]; promptValue = entry.name; prompt = .rename
    }

    private func askRecycle(_ items: [PCFileEntry]) {
        guard canAct, !items.isEmpty else { return }
        OrbitHaptics.warning()
        actionEntries = items
        confirmRecycle = true
    }

    private func endSelection() {
        selecting = false
        selected = []
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                let all = !entries.isEmpty && selected.count == entries.count
                Button(all ? "Deselect all" : "Select all") {
                    OrbitHaptics.selection()
                    selected = all ? [] : Set(entries.map(\.path))
                }
                .tint(palette.text1)
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if selecting {
                Button("Done") { endSelection() }
                    .fontWeight(.semibold)
                    .tint(palette.text1)
            } else {
                PCFilesSortMenu(sorting: $sorting)
                    .disabled(!store.canBrowse)
                addMenu
            }
        }
        if selecting {
            ToolbarItemGroup(placement: .bottomBar) {
                let picked = entries.filter { selected.contains($0.path) }
                Button("Download", systemImage: "arrow.down.circle") {
                    store.download(picked, as: .save)
                    endSelection()
                }
                .disabled(!canAct || picked.isEmpty)
                Spacer()
                Button("Move", systemImage: "folder") { actionEntries = picked; promptValue = ""; prompt = .move }
                    .disabled(!canAct || picked.isEmpty)
                Spacer()
                Button("Recycle", systemImage: "trash", role: .destructive) { askRecycle(picked) }
                    .disabled(!canAct || picked.isEmpty)
            }
        }
    }

    /// Add +: Upload photos or videos · Upload files · Upload a folder · New folder, and the photo format.
    private var addMenu: some View {
        Menu {
            Section {
                Button("Upload photos or videos", systemImage: "photo.on.rectangle") { showPhotoPicker = true }
                Button("Upload files", systemImage: "doc.badge.plus") { importMode = .files; showImporter = true }
                Button("Upload a folder", systemImage: "folder.badge.plus") { importMode = .folder; showImporter = true }
            }
            Section {
                Button("New folder", systemImage: "plus.rectangle.on.folder") { actionEntries = []; promptValue = ""; prompt = .folder }
            }
            Section {
                Picker(selection: $keepOriginalPhotos) {
                    Text("Most compatible (JPEG, H.264)").tag(false)
                    Text("Originals (HEIC, HEVC)").tag(true)
                } label: {
                    Label("Photo format", systemImage: "photo")
                }
                .pickerStyle(.menu)
            }
        } label: {
            Label("Add", systemImage: "plus")
                .foregroundStyle(palette.text1)
        }
        .tint(palette.text1)
        .disabled(!canAct)
        .accessibilityLabel("Add to \(route.name)")
    }

    /// The folders above this one, nearest first ("Alex", "Users", "C:"). A favorite opened from the root has no
    /// screens under it on the stack, so this is how it reaches its parents.
    private var ancestors: [PCFolderRoute] {
        let parts = route.path.replacingOccurrences(of: "/", with: "\\").split(separator: "\\", omittingEmptySubsequences: true).map(String.init)
        guard parts.count > 1 else { return [] }
        let network = route.path.hasPrefix("\\\\") || route.path.hasPrefix("//")
        return (1..<parts.count).reversed().compactMap { count in
            let slice = parts[0..<count]
            var path = slice.joined(separator: "\\")
            if network {
                guard count >= 2 else { return nil }  // \\server alone is not a folder
                path = "\\\\" + path
            } else if count == 1 && path.hasSuffix(":") {
                path += "\\"
            }
            return PCFolderRoute(path: path, name: slice.last ?? path)
        }
    }

    /// The title's menu: what applies to this folder as a whole, and the way up to its parents.
    @ViewBuilder private var titleMenu: some View {
        if !ancestors.isEmpty {
            Menu("Enclosing folders", systemImage: "arrow.turn.left.up") {
                ForEach(ancestors) { folder in
                    Button(folder.name, systemImage: "folder") { child = folder }
                }
            }
        }
        Button("Select", systemImage: "checkmark.circle") {
            selected = []
            selecting = true
        }
        .disabled(!store.isLive || entries.isEmpty)
        Button(store.isFavorite(route.path) ? "Remove from Favorites" : "Add to Favorites",
               systemImage: store.isFavorite(route.path) ? "star.slash" : "star") {
            store.toggleFavorite(route.path, name: route.name)
        }
        .disabled(!store.canBrowse)
        Button("Download as ZIP", systemImage: "arrow.down.circle") {
            store.download([PCFileEntry(name: route.name, path: route.path, isDirectory: true, sizeBytes: nil, modifiedAt: nil, canPreview: false)],
                           as: .save)
        }
        .disabled(!canAct)
        Button("Copy path", systemImage: "doc.on.doc") { UIPasteboard.general.string = route.path }
        Button("Refresh", systemImage: "arrow.clockwise") { reloadID = UUID() }
            .disabled(!store.canBrowse)
    }

    // MARK: Prompts

    private func promptSheet(_ kind: PCFilePrompt) -> some View {
        NavigationStack {
            Form {
                Section {
                    TextField(kind == .move ? "Folder path, e.g. D:\\Documents" : "Name", text: $promptValue)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { submit(kind) }
                } footer: {
                    if kind == .move {
                        Text(actionEntries.count > 1
                             ? "\(actionEntries.count) items move into this folder. Nothing that is already there is replaced."
                             : "The full path of a folder on the PC. Nothing that is already there is replaced.")
                    }
                }
                if kind == .move, !moveSuggestions.isEmpty {
                    Section("Places") {
                        ForEach(moveSuggestions, id: \.path) { place in
                            Button {
                                promptValue = place.path
                            } label: {
                                OrbitListRow(place.name, systemImage: "folder", subtitle: place.path, showsChevron: false)
                            }
                            .buttonStyle(OrbitRowButtonStyle())
                            .listRowInsets(EdgeInsets())
                        }
                    }
                }
            }
            .orbitListChrome()
            .navigationTitle(kind == .folder ? "New folder" : kind == .rename ? "Rename" : "Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { prompt = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(kind == .folder ? "Create" : kind == .rename ? "Rename" : "Move") { submit(kind) }
                        .disabled(promptValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !canAct)
                }
            }
        }
        .orbitAppearance()
        .presentationDetents([.medium, .large])
    }

    private var moveSuggestions: [(name: String, path: String)] {
        var seen = Set<String>()
        let places = store.favorites.map { ($0.name, $0.path) } + (store.roots?.shortcuts ?? []).map { ($0.name, $0.path) }
        return places.filter { seen.insert($0.1).inserted && $0.1 != route.path }.map { (name: $0.0, path: $0.1) }
    }

    private func submit(_ kind: PCFilePrompt) {
        let value = promptValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, canAct else { return }
        let targets = actionEntries
        prompt = nil
        switch kind {
        case .folder: store.createFolder(named: value, in: route.path)
        case .rename: if let entry = targets.first { store.rename(entry, to: value, in: route.path) }
        case .move:
            store.move(targets, to: value, from: route.path)
            endSelection()
        }
        actionEntries = []
    }

    // MARK: Loading

    @MainActor private func load() async {
        if store.isDemo {
            var rows = sorting.sorted(PCFilesDemo.entries(in: route.path))
            if !search.isEmpty { rows = rows.filter { $0.name.localizedCaseInsensitiveContains(search) } }
            entries = rows; total = rows.count; truncated = false; loadedOnce = true
            return
        }
        guard store.isLive else { return }
        let generation = vm.connectionID
        let requestedSorting = sorting, requestedSearch = search
        loading = true
        defer { if vm.connectionID == generation { loading = false } }
        do {
            var query = requestedSorting.listQuery
            query["path"] = route.path; query["search"] = requestedSearch
            let page: PCFilePage = try await vm.companionClient().get(path: "/api/files/list", query: query)
            try Task.checkCancellation()
            guard vm.connectionID == generation, sorting == requestedSorting, search == requestedSearch else { return }
            entries = requestedSorting.isApplied(by: page.sorting) ? page.entries : requestedSorting.sorted(page.entries)
            total = page.total; truncated = page.truncated == true; loadedOnce = true
            selected.formIntersection(Set(entries.map(\.path)))
        } catch is CancellationError {
        } catch {
            if vm.connectionID == generation && (error as? URLError)?.code != .cancelled { store.show(error); loadedOnce = true }
        }
    }

    @MainActor private func loadMore() async {
        guard store.isLive, !loading else { return }
        let generation = vm.connectionID
        let requestedSearch = search, requestedSorting = sorting
        loading = true
        defer { if vm.connectionID == generation { loading = false } }
        do {
            var query = requestedSorting.listQuery
            query["path"] = route.path; query["search"] = requestedSearch; query["offset"] = String(entries.count)
            let page: PCFilePage = try await vm.companionClient().get(path: "/api/files/list", query: query)
            guard vm.connectionID == generation, search == requestedSearch, sorting == requestedSorting else { return }
            let previous = Set(entries.map(\.path))
            entries += page.entries.filter { !previous.contains($0.path) }
            // An older companion pages in its own order: keep what is loaded in the chosen order.
            if !requestedSorting.isApplied(by: page.sorting) { entries = requestedSorting.sorted(entries) }
            total = page.total
        } catch {
            if vm.connectionID == generation { store.show(error) }
        }
    }
}
