import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Finder-style browser for the paired PC: places rail on the left, breadcrumb
/// navigation, a sortable file table with drag-and-drop upload, and a transfer bar.
/// Everything shown comes from the agent; unknown values render as "—".
struct MacFilesView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @Environment(\.orbitPalette) private var palette

    @State private var selection = Set<MacFileEntry.ID>()
    /// The columns get smaller widths and a short date when the card is too small for the comfortable ones.
    @State private var narrowTable = false
    @State private var dropping = false
    @State private var showsNewFolder = false
    @State private var newFolderName = ""
    @State private var renameTarget: MacFileEntry?
    @State private var renameText = ""
    @State private var moveSelection: MacFilesMoveSelection?
    @State private var pendingRecycle: [MacFileEntry] = []
    @State private var appliedSearch = ""
    @State private var appliedSearchPath: String?
    /// The table's clickable column headers, kept in step with `vm.fileSort`.
    @State private var tableSortOrder: [KeyPathComparator<MacFileEntry>] = []

    var body: some View {
        Group {
            if vm.currentPC == nil && !vm.isDemoMode {
                stateCard(tint: theme.accent) { notPairedState }
            } else if vm.isDemoMode && !macShowsSamples {
                stateCard(tint: .orange) { demoState }
            } else if !vm.metrics.isOnline {
                stateCard(tint: .orange) { offlineState }
            } else {
                browser
            }
        }
        .task { await load() }
        .onChange(of: vm.selectedPCID) { _, _ in
            selection = []
            Task { await load() }
        }
        .onChange(of: vm.filesEnabled) { _, enabled in
            if enabled { Task { await load() } }
        }
        .onChange(of: vm.fileEntries) { _, entries in
            let ids = Set(entries.map(\.id))
            selection = selection.intersection(ids)
        }
        .onChange(of: vm.filePath) { _, _ in
            selection = []
            appliedSearch = ""
        }
        .onChange(of: vm.fileSearch) { old, new in handleSearchChange(old: old, new: new) }
        .task(id: vm.filesNotice) { await expireNotice() }
        .alert("New Folder", isPresented: $showsNewFolder) {
            TextField("Folder name", text: $newFolderName)
            Button("Create") { createFolder() }
            Button("Cancel", role: .cancel) { newFolderName = "" }
        } message: {
            Text("The folder is created inside \(currentFolderName).")
        }
        .alert("Rename", isPresented: renamePresented) {
            TextField("Name", text: $renameText)
            Button("Rename") { commitRename() }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        } message: {
            Text(renameTarget.map { "Enter a new name for “\($0.name)”." } ?? "")
        }
        .sheet(item: $moveSelection) { request in
            MacFilesMoveSheet(entries: request.entries).environmentObject(vm)
        }
        .confirmationDialog(recycleTitle, isPresented: recyclePresented, titleVisibility: .visible) {
            Button("Move to Recycle Bin", role: .destructive) {
                let items = pendingRecycle
                pendingRecycle = []
                Task { await vm.recycle(items) }
            }
            Button("Cancel", role: .cancel) { pendingRecycle = [] }
        } message: {
            Text("Items go to the Windows Recycle Bin on \(vm.selectedPCName) and can be restored there.")
        }
    }

    // MARK: - Derived state

    private var canModify: Bool { vm.filesEnabled && vm.filePath != nil && vm.transfer == nil }
    private var selectedEntries: [MacFileEntry] { vm.fileEntries.filter { selection.contains($0.id) } }
    private var hasMore: Bool { vm.fileTruncated || vm.fileEntries.count < vm.fileTotal }
    private var crumbs: [MacFilesCrumb] { vm.filePath.map(MacFilesCrumb.crumbs(for:)) ?? [] }
    private var currentFolderName: String {
        guard let path = vm.filePath else { return "Computer" }
        return crumbs.last?.title ?? path
    }
    private var showsErrorNotice: Bool { vm.filesError != nil && !(vm.filePath == nil && vm.fileRoots == nil) }
    private var renamePresented: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }
    private var recyclePresented: Binding<Bool> {
        Binding(get: { !pendingRecycle.isEmpty }, set: { if !$0 { pendingRecycle = [] } })
    }
    private var recycleTitle: String {
        if pendingRecycle.count == 1 { return "Move “\(pendingRecycle[0].name)” to the Recycle Bin?" }
        return "Move \(pendingRecycle.count) items to the Recycle Bin?"
    }
    /// "128 items · Name, A to Z", "40 of 128 items · Date Modified, Newest first".
    private var countLabel: String {
        let shown = vm.fileEntries.count
        let total = max(vm.fileTotal, shown)
        let count = shown < total ? "\(shown) of \(total) items" : "\(shown) item\(shown == 1 ? "" : "s")"
        return count + " · \(vm.fileSort.key.title), \(vm.fileSort.directionTitle)"
    }
    /// "Report.pdf · 2.4 MB", "3 selected · 18 MB" (folders have no size of their own).
    private var selectionLabel: String {
        let items = selectedEntries
        let size = items.compactMap(\.sizeBytes).reduce(0, +)
        let name = items.count == 1 ? items[0].name : "\(items.count) selected"
        return size > 0 ? "\(name) · \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))" : name
    }

    // MARK: - Empty / blocked states

    private func stateCard<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        MacPage {
            content()
                .frame(maxWidth: .infinity)
                .macGlass(tint: tint, elevated: true)
        }
    }

    private var notPairedState: some View {
        MacEmptyState(icon: "desktopcomputer.and.arrow.down", title: "Pair your PC",
                      message: "Browse, download and upload files on your Windows PC once it is paired with Orbit.",
                      tint: theme.accent, actionTitle: "Pair or import a PC") { vm.showSettings(.pcs) }
    }

    private var demoState: some View {
        MacEmptyState(icon: "folder.badge.questionmark", title: "Files need a real PC",
                      message: "Demo mode only simulates telemetry. Pair your Windows PC to browse its drives, download files and upload from this Mac.",
                      tint: .orange, actionTitle: "Pair a PC") {
            vm.setDemoMode(false)
            vm.showSettings(.pcs)
        }
    }

    private var offlineState: some View {
        VStack(spacing: 4) {
            MacEmptyState(icon: "wifi.slash", title: "\(vm.selectedPCName) is offline",
                          message: vm.connectionError ?? "Connect to your PC to browse its files.", tint: .orange)
            HStack(spacing: 10) {
                Button { Task { await vm.wakePC() } } label: { Label(vm.isWaking ? "Waking…" : "Power On", systemImage: "power") }
                    .buttonStyle(MacHoverButtonStyle(tint: .mint, prominent: true))
                    .disabled(vm.isWaking || vm.currentPC?.macAddress.isEmpty == true)
                Button { Task { await vm.refreshMetrics() } } label: { Label("Retry", systemImage: "arrow.clockwise") }
                    .buttonStyle(MacHoverButtonStyle(tint: theme.accent))
            }
            .padding(.bottom, 24)
        }
    }

    // MARK: - Browser layout

    private var browser: some View {
        HStack(alignment: .top, spacing: MacLayout.gutter) {
            rail.frame(width: 196)
            mainArea.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, MacLayout.gutter)
        .padding(.top, 12)
        .padding(.bottom, MacLayout.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Places and favorites, drawn straight on the page like a source list.
    private var rail: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                placesSection
                favoritesSection
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func railTitle(_ title: String) -> some View {
        Text(title)
            .font(.orbitFootnote.weight(.semibold))
            .foregroundStyle(palette.text2)
            .padding(.leading, 8)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private var placesSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            railTitle("Places")
            MacFilesRailRow(title: "Computer", symbol: "desktopcomputer", isSelected: vm.filePath == nil) {
                vm.openLocation(nil)
            }
            if let roots = vm.fileRoots {
                ForEach(roots.roots) { railRow($0) }
                ForEach(roots.shortcuts) { railRow($0) }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading places…").font(.orbitFootnote).foregroundStyle(palette.text2)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        }
    }

    private func railRow(_ location: MacFileLocation) -> some View {
        MacFilesRailRow(title: location.name, symbol: location.symbol, isSelected: vm.filePath == location.path) {
            vm.openLocation(location.path)
        }
        .contextMenu {
            Button("Open") { vm.openLocation(location.path) }
            Button("Copy Path") { copyToPasteboard(location.path) }
            Divider()
            Button(vm.isFavorite(location.path) ? "Remove from Favorites" : "Add to Favorites") { vm.toggleFavorite(location.path) }
        }
        .help(volumeUsage(for: location).map { "\(location.path) · \($0.label)" } ?? location.path)
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            railTitle("Favorites")
            if vm.fileFavorites.isEmpty {
                Text("Right-click a folder and choose Add to Favorites.")
                    .font(.orbitFootnote).foregroundStyle(palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            } else {
                ForEach(vm.fileFavorites) { favorite in
                    MacFilesRailRow(title: favorite.name, symbol: "star.fill", isSelected: vm.filePath == favorite.path) {
                        vm.openLocation(favorite.path)
                    }
                    .contextMenu {
                        Button("Open") { vm.openLocation(favorite.path) }
                        Button("Copy Path") { copyToPasteboard(favorite.path) }
                        Divider()
                        Button("Remove from Favorites", role: .destructive) { vm.toggleFavorite(favorite.path) }
                    }
                    .help(favorite.path)
                }
            }
        }
    }

    private var mainArea: some View {
        VStack(alignment: .leading, spacing: MacLayout.card) {
            navigationRow
            notices
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let transfer = vm.transfer { transferBar(transfer) }
        }
    }

    // MARK: - Navigation row

    /// Back, forward, up and the path on the left; search, order, New Folder and Upload on the right, only in a folder.
    /// When both don't fit side by side the tools take a line of their own.
    private var navigationRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                navigationButtons
                breadcrumb
                Spacer(minLength: 16)
                folderTools
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    navigationButtons
                    breadcrumbBar
                }
                if vm.filePath != nil { HStack(spacing: 8) { folderTools } }
            }
        }
    }

    private var navigationButtons: some View {
        HStack(spacing: 6) {
            iconAction("chevron.left", help: "Back (⌘[)") { vm.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!vm.canGoBack)
            iconAction("chevron.right", help: "Forward (⌘])") { vm.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!vm.canGoForward)
            iconAction("arrow.up", help: "Enclosing folder (⌘↑)") { vm.goToParent() }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(vm.filePath == nil)
        }
    }

    @ViewBuilder
    private var folderTools: some View {
        if vm.isLoadingFiles { ProgressView().controlSize(.small) }
        if vm.filePath != nil {
            MacSearchField(prompt: "Search", text: $vm.fileSearch) { submitSearch() }
                .frame(minWidth: 150, idealWidth: 180, maxWidth: 240)
            MacFilesSortMenu()
            iconAction("folder.badge.plus", help: "New folder (⇧⌘N)") { newFolderName = ""; showsNewFolder = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!canModify)
        }
        iconAction("arrow.clockwise", help: "Refresh (⇧⌘R)") { Task { await vm.refreshFiles() } }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        if vm.filePath != nil {
            Button { chooseUploads() } label: { Text("Upload…") }
                .buttonStyle(MacHoverButtonStyle())
                .disabled(!canModify)
                .help("Upload files or folders to this folder")
        }
    }

    private var breadcrumbBar: some View {
        ViewThatFits(in: .horizontal) {
            breadcrumb
            // A long path scrolls and keeps its last folder in view.
            ScrollView(.horizontal, showsIndicators: false) { breadcrumb }.defaultScrollAnchor(.trailing)
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .contextMenu {
            if let path = vm.filePath { Button("Copy Path") { copyToPasteboard(path) } }
        }
    }

    private var breadcrumb: some View {
        HStack(spacing: 1) {
            crumbButton(title: "Computer", isCurrent: vm.filePath == nil) { vm.openLocation(nil) }
            ForEach(crumbs) { crumb in
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(palette.glyph)
                crumbButton(title: crumb.title, isCurrent: crumb.id == crumbs.count - 1) { vm.openLocation(crumb.path) }
            }
        }
        .fixedSize()
    }

    private func crumbButton(title: String, isCurrent: Bool, action: @escaping () -> Void) -> some View {
        MacFilesCrumbButton(title: title, isCurrent: isCurrent, action: action)
    }

    private func iconAction(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(MacIconButtonStyle(size: 28))
            .help(help)
            .accessibilityLabel(help)
    }

    // MARK: - Notices

    @ViewBuilder
    private var notices: some View {
        if let notice = vm.filesNotice {
            MacNotice(title: "Files", message: notice, icon: "checkmark.circle.fill", tint: .mint)
                .onTapGesture { vm.filesNotice = nil }
        }
        if let error = vm.filesError, showsErrorNotice {
            ZStack(alignment: .topTrailing) {
                MacNotice(title: "Something went wrong", message: error, icon: "exclamationmark.triangle.fill", tint: .orange)
                Button { vm.filesError = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(MacIconButtonStyle(size: 22))
                    .padding(8)
                    .help("Dismiss")
                    .accessibilityLabel("Dismiss error")
            }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if vm.filePath == nil {
            locationsOverview
        } else {
            fileTable
        }
    }

    @ViewBuilder
    private var locationsOverview: some View {
        if let roots = vm.fileRoots {
            ScrollView {
                VStack(alignment: .leading, spacing: MacLayout.section) {
                    if !roots.roots.isEmpty {
                        VStack(alignment: .leading, spacing: MacLayout.card) {
                            MacSectionHeader("Drives")
                            MacBalancedGrid(minTileWidth: 230) {
                                ForEach(roots.roots) { location in
                                    MacFilesLocationTile(location: location, usage: volumeUsage(for: location)) { vm.openLocation(location.path) }
                                }
                            }
                        }
                    }
                    if !roots.shortcuts.isEmpty {
                        VStack(alignment: .leading, spacing: MacLayout.card) {
                            MacSectionHeader("Folders")
                            MacBalancedGrid(minTileWidth: 230) {
                                ForEach(roots.shortcuts) { location in
                                    MacFilesLocationTile(location: location, usage: nil) { vm.openLocation(location.path) }
                                }
                            }
                        }
                    }
                    if roots.roots.isEmpty && roots.shortcuts.isEmpty {
                        MacEmptyState(icon: "externaldrive.badge.questionmark", title: "No locations",
                                      message: "The PC Companion did not report any drives or folders for this PC.", tint: theme.accent)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, 4)
            }
        } else if let error = vm.filesError {
            MacEmptyState(icon: "folder.badge.gearshape", title: "File access unavailable",
                          message: "\(error) If this keeps happening, turn on file access in the PC Companion's settings on Windows.",
                          tint: .orange, actionTitle: "Try Again") { Task { await vm.refreshFiles() } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .orbitCard()
        } else {
            VStack(spacing: 10) {
                ProgressView()
                Text("Reading locations on \(vm.selectedPCName)…").font(.orbitFootnote).foregroundStyle(palette.text2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .orbitCard()
        }
    }

    private var fileTable: some View {
        VStack(spacing: 0) {
            table.frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: Bool.self) { $0.size.width < 740 } action: { narrowTable = $0 }
            Rectangle().fill(palette.separator).frame(height: 1)
            selectionBar
        }
        .orbitCard()
        .clipShape(RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous))
        .overlay { if dropping { dropOverlay } }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in handleDrop(providers) }
    }

    private var table: some View {
        ZStack {
            Table(vm.fileEntries, selection: $selection, sortOrder: $tableSortOrder) {
                TableColumn("Name", value: \.name) { entry in nameCell(entry) }
                    .width(min: 140, ideal: narrowTable ? 150 : 280)
                TableColumn("Date Modified", value: \.sortDate) { entry in
                    Text(Self.modifiedLabel(entry, short: narrowTable)).foregroundStyle(.secondary).monospacedDigit()
                }
                .width(min: 80, ideal: narrowTable ? 84 : 150)
                TableColumn("Size", value: \.sortSize) { entry in
                    Text(entry.sizeLabel).foregroundStyle(.secondary).monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 56, ideal: narrowTable ? 60 : 90)
                TableColumn("Kind", value: \.sortKind) { entry in
                    Text(MacFilesKind.label(for: entry)).foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: narrowTable ? 66 : 120)
            }
            .onAppear { tableSortOrder = MacFilesSortMenu.comparators(for: vm.fileSort) }
            .onChange(of: vm.fileSort) { _, sorting in
                let wanted = MacFilesSortMenu.comparators(for: sorting)
                if tableSortOrder != wanted { tableSortOrder = wanted }
            }
            .onChange(of: tableSortOrder) { _, order in
                // A header click: a new column starts in its natural direction (newest, largest, A to Z),
                // clicking the same column again flips it.
                guard let first = order.first, let key = MacFilesSortMenu.key(for: first) else { return }
                var sorting = vm.fileSort
                if key != sorting.key { sorting.select(key) } else { sorting.ascending = first.order == .forward }
                vm.setFileSort(sorting)
            }
            .id(narrowTable)
            .tableStyle(.inset)
            .scrollContentBackground(.hidden)
            .alternatingRowBackgrounds(.disabled)
            .contextMenu(forSelectionType: MacFileEntry.ID.self) { ids in
                contextMenuItems(for: ids)
            } primaryAction: { ids in
                openEntries(entries(for: ids))
            }
            .onDeleteCommand {
                if !selectedEntries.isEmpty, canModify { pendingRecycle = selectedEntries }
            }
            tableOverlay
        }
    }

    /// The bottom of the table: how many items there are, or what's selected with what you can do to it.
    private var selectionBar: some View {
        HStack(spacing: 8) {
            if selectedEntries.isEmpty {
                Text(countLabel).font(.orbitSubhead.monospacedDigit()).foregroundStyle(palette.text2).lineLimit(1)
                Spacer(minLength: 8)
                if hasMore {
                    Button("Show more") { Task { await vm.loadMoreFiles() } }
                        .buttonStyle(MacHoverButtonStyle())
                        .disabled(vm.isLoadingFiles)
                }
            } else {
                Text(selectionLabel)
                    .font(.orbitSubhead.weight(.medium).monospacedDigit())
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Button("Open") { openEntries(selectedEntries) }
                    .buttonStyle(MacHoverButtonStyle())
                    .keyboardShortcut("o", modifiers: .command)
                    .help("Open (⌘O)")
                Button("Download…") { chooseDownloadFolder(for: selectedEntries) }
                    .buttonStyle(MacHoverButtonStyle())
                    .disabled(vm.transfer != nil)
                iconAction("trash", help: "Move to Recycle Bin (⌫)") { pendingRecycle = selectedEntries }
                    .disabled(!canModify)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
    }

    private func nameCell(_ entry: MacFileEntry) -> some View {
        HStack(spacing: 8) {
            Image(systemName: entry.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(entry.isDirectory ? palette.accent : palette.text2)
                .frame(width: 20, height: 20)
            Text(entry.name).foregroundStyle(palette.text1).lineLimit(1).truncationMode(.middle)
            if entry.isDirectory && vm.isFavorite(entry.path) {
                Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(palette.text2).accessibilityLabel("Favorite")
            }
        }
        .help(entry.path)
    }

    @ViewBuilder
    private var tableOverlay: some View {
        if vm.isLoadingFiles && vm.fileEntries.isEmpty {
            VStack(spacing: 10) {
                ProgressView()
                Text("Reading \(currentFolderName)…").font(.orbitFootnote).foregroundStyle(.secondary)
            }
            .allowsHitTesting(false)
        } else if vm.fileEntries.isEmpty {
            if appliedSearch.isEmpty {
                MacEmptyState(icon: "folder", title: "Empty folder",
                              message: "Drop files or folders here, or use Upload to copy them from this Mac to \(currentFolderName).",
                              tint: theme.accent, actionTitle: canModify ? "Upload files…" : nil) { chooseUploads() }
            } else {
                MacEmptyState(icon: "magnifyingglass", title: "No matches",
                              message: "Nothing in \(currentFolderName) matches “\(appliedSearch)”.", tint: theme.accent)
            }
        }
    }

    private var dropOverlay: some View {
        ZStack {
            RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous).fill(theme.accent.opacity(0.08))
            RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous)
                .strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            VStack(spacing: 8) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(theme.accent)
                Text(canModify ? "Drop files or folders to upload to \(currentFolderName)" : "Open a folder first")
                    .font(.headline.weight(.semibold))
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - Transfer

    private func transferBar(_ transfer: MacTransferState) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(transfer.title).font(.orbitSubheadStrong).foregroundStyle(palette.text1).lineLimit(1)
                    Text(transfer.phase).font(.orbitFootnote).foregroundStyle(palette.text2).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(Self.transferDetail(transfer)).font(.orbitSubhead.monospacedDigit()).foregroundStyle(palette.text2)
                }
                if transfer.indeterminate {
                    ProgressView().progressViewStyle(.linear).controlSize(.small).tint(palette.accent)
                } else {
                    MacBar(progress: transfer.progress, height: 4, showsHeat: false)
                }
            }
            Button { vm.cancelTransfer() } label: { Image(systemName: "xmark") }
                .buttonStyle(MacIconButtonStyle(size: 26))
                .help("Cancel transfer")
                .accessibilityLabel("Cancel transfer")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .orbitCard()
    }

    private static func transferDetail(_ transfer: MacTransferState) -> String {
        guard !transfer.indeterminate else { return "" }
        var text = "\(Int((min(1, max(0, transfer.progress)) * 100).rounded()))%"
        if transfer.bytesPerSecond > 0 { text += " · \(MacFormat.transferRate(transfer.bytesPerSecond / 1_000_000))" }
        return text
    }

    private static func modifiedLabel(_ entry: MacFileEntry, short: Bool) -> String {
        guard let date = entry.modifiedDate else { return "—" }
        let day = Date.FormatStyle.dateTime.day().month().year()
        return date.formatted(short ? day : day.hour().minute())
    }

    // MARK: - Context menu

    @ViewBuilder
    private func contextMenuItems(for ids: Set<MacFileEntry.ID>) -> some View {
        let items = entries(for: ids)
        if items.isEmpty {
            Button("New Folder…") { newFolderName = ""; showsNewFolder = true }.disabled(!canModify)
            Button("Upload Files…") { chooseUploads() }.disabled(!canModify)
            Button("Upload Folder…") { chooseUploads(foldersOnly: true) }.disabled(!canModify)
            Button("Refresh") { Task { await vm.refreshFiles() } }
        } else {
            Button(items.count == 1 && items[0].isDirectory ? "Open" : "Open with Default App") { openEntries(items) }
            Button("Download…") { chooseDownloadFolder(for: items) }.disabled(vm.transfer != nil)
            Divider()
            if items.count == 1 {
                Button("Rename…") { renameText = items[0].name; renameTarget = items[0] }.disabled(!canModify)
            }
            Button("Move to…") { moveSelection = MacFilesMoveSelection(entries: items) }.disabled(!canModify)
            Button("Copy Path") { copyToPasteboard(items.map(\.path).joined(separator: "\n")) }
            let folders = items.filter(\.isDirectory)
            if folders.count == 1 {
                Button(vm.isFavorite(folders[0].path) ? "Remove from Favorites" : "Add to Favorites") { vm.toggleFavorite(folders[0].path) }
            }
            Divider()
            Button("Move to Recycle Bin", role: .destructive) { pendingRecycle = items }.disabled(!canModify)
        }
    }

    // MARK: - Actions

    private func load() async {
        vm.loadFavorites()
        guard vm.filesEnabled else { return }
        await vm.refreshFiles()
    }

    private func entries(for ids: Set<MacFileEntry.ID>) -> [MacFileEntry] {
        vm.fileEntries.filter { ids.contains($0.id) }
    }

    private func openEntries(_ items: [MacFileEntry]) {
        guard let first = items.first else { return }
        if first.isDirectory {
            vm.openLocation(first.path)
        } else {
            vm.startOpening(first)
        }
    }

    private func submitSearch() {
        appliedSearch = vm.fileSearch
        appliedSearchPath = vm.filePath
        Task { await vm.refreshFiles() }
    }

    /// Re-runs the listing when the user clears a submitted search. Navigation also
    /// clears `fileSearch`, but it already reloads, so that case is skipped.
    private func handleSearchChange(old: String, new: String) {
        guard new.isEmpty, !old.isEmpty else { return }
        guard !appliedSearch.isEmpty, appliedSearchPath == vm.filePath else { appliedSearch = ""; return }
        appliedSearch = ""
        Task { await vm.refreshFiles() }
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        newFolderName = ""
        guard !name.isEmpty, canModify else { return }
        Task { await vm.createFolder(named: name) }
    }

    private func commitRename() {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target = renameTarget else { return }
        renameTarget = nil
        guard !name.isEmpty, name != target.name, canModify else { return }
        Task { await vm.rename(target, to: name) }
    }

    /// Files and folders in one panel (folders are uploaded with everything inside them).
    private func chooseUploads(foldersOnly: Bool = false) {
        guard canModify else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = !foldersOnly
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "Upload"
        panel.message = foldersOnly
            ? "Choose folders to upload to \(currentFolderName) on \(vm.selectedPCName). Everything inside them is copied."
            : "Choose files or folders to upload to \(currentFolderName) on \(vm.selectedPCName)."
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        guard !urls.isEmpty else { return }
        vm.upload(urls)
    }

    private func chooseDownloadFolder(for items: [MacFileEntry]) {
        guard !items.isEmpty, vm.transfer == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose where to save \(items.count) item\(items.count == 1 ? "" : "s"). Folders are downloaded as ZIP archives."
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        vm.startDownload(items, to: url)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard canModify else { return false }
        let candidates = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !candidates.isEmpty else { return false }
        Task { @MainActor in
            let urls = await MacFilesDropLoader.urls(from: candidates)
            guard !urls.isEmpty else { return }
            vm.upload(urls)
        }
        return true
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        vm.filesNotice = "Copied to the Mac clipboard."
    }

    private func expireNotice() async {
        guard let notice = vm.filesNotice else { return }
        try? await Task.sleep(for: .seconds(6))
        guard !Task.isCancelled, vm.filesNotice == notice else { return }
        vm.filesNotice = nil
    }

    /// Matches a drive root against the volumes reported by `/api/specs`; nil when unknown.
    private func volumeUsage(for location: MacFileLocation) -> MacFilesVolumeUsage? {
        guard location.kind != "shortcut", let volumes = vm.specs?.volumes else { return nil }
        let target = Self.normalizedDrive(location.path)
        guard !target.isEmpty,
              let volume = volumes.first(where: { Self.normalizedDrive($0.mountpoint ?? "") == target }),
              let total = volume.totalGB, let used = volume.usedGB, total > 0 else { return nil }
        let free = max(0, total - used)
        return MacFilesVolumeUsage(fraction: min(1, max(0, used / total)), label: "\(MacFormat.decimal(free, digits: 0)) GB free of \(MacFormat.decimal(total, digits: 0)) GB")
    }

    private static func normalizedDrive(_ path: String) -> String {
        var value = path.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        while value.hasSuffix("\\") || value.hasSuffix("/") { value.removeLast() }
        return value
    }
}

// MARK: - Helper types

private struct MacFilesCrumb: Identifiable, Hashable {
    let id: Int
    let title: String
    let path: String

    /// Splits a Windows path into clickable prefixes ("C:\", "C:\Users", …).
    static func crumbs(for path: String) -> [MacFilesCrumb] {
        let isUNC = path.hasPrefix("\\\\")
        let parts = path.split(separator: "\\", omittingEmptySubsequences: true).map(String.init)
        var result: [MacFilesCrumb] = []
        for index in parts.indices {
            var partial = parts[0...index].joined(separator: "\\")
            if isUNC { partial = "\\\\" + partial }
            if index == 0 && !isUNC && partial.hasSuffix(":") { partial += "\\" }
            result.append(MacFilesCrumb(id: index, title: parts[index], path: partial))
        }
        return result
    }
}

private struct MacFilesVolumeUsage {
    let fraction: Double
    let label: String
}

private struct MacFilesMoveSelection: Identifiable {
    let id = UUID()
    let entries: [MacFileEntry]
}

private struct MacFilesQuickPick: Identifiable, Hashable {
    let name: String
    let path: String
    let symbol: String
    var id: String { path }
}

private enum MacFilesKind {
    static func label(for entry: MacFileEntry) -> String {
        if entry.isDirectory { return "Folder" }
        let ext = entry.fileExtension
        switch ext {
        case "": return "Document"
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "bmp", "tiff": return "\(ext.uppercased()) image"
        case "mp4", "mov", "mkv", "avi", "webm": return "\(ext.uppercased()) video"
        case "mp3", "wav", "flac", "aac", "m4a", "ogg": return "\(ext.uppercased()) audio"
        case "pdf": return "PDF document"
        case "zip", "7z", "rar", "tar", "gz": return "\(ext.uppercased()) archive"
        case "exe": return "Application"
        case "msi": return "Installer package"
        case "bat", "cmd", "ps1": return "Script"
        case "lnk": return "Shortcut"
        case "txt", "md", "log": return "Text document"
        case "json", "xml", "csv", "ini", "yaml", "yml": return "\(ext.uppercased()) data"
        case "py", "swift", "js", "ts", "cs", "cpp", "c", "h", "java", "rs", "go": return "Source code"
        default: return "\(ext.uppercased()) file"
        }
    }
}

/// Resolves dropped `public.file-url` items to local URLs off the main thread.
private enum MacFilesDropLoader {
    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers {
            if let url = await loadURL(from: provider) { urls.append(url) }
        }
        return urls
    }

    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolved: URL?
                if let data = item as? Data {
                    resolved = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolved = url
                } else if let text = item as? String {
                    resolved = URL(string: text)
                } else {
                    resolved = nil
                }
                // Finder may put a file reference URL (file:///.file/id=…) on the pasteboard: use the path.
                continuation.resume(returning: resolved.map { (($0 as NSURL).filePathURL ?? $0) })
            }
        }
    }
}

// MARK: - Sort menu

/// The Sort button: Name / Date Modified / Size / Kind, the direction in plain words ("Newest first",
/// "A to Z"…) and Folders First. The table's column headers sort too; both go through `vm.setFileSort`.
private struct MacFilesSortMenu: View {
    @EnvironmentObject var vm: OrbitMacViewModel

    var body: some View {
        let sorting = vm.fileSort
        Menu {
            Section("Sort By") {
                Picker("Sort By", selection: Binding(get: { sorting.key }, set: { key in
                    var next = vm.fileSort; next.select(key); vm.setFileSort(next)
                })) {
                    ForEach(OrbitFileSortKey.allCases) { key in Text(key.title).tag(key) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section("Order") {
                Picker("Order", selection: Binding(get: { sorting.ascending }, set: { ascending in
                    var next = vm.fileSort; next.ascending = ascending; vm.setFileSort(next)
                })) {
                    ForEach([sorting.key.defaultAscending, !sorting.key.defaultAscending], id: \.self) { ascending in
                        Text(sorting.key.directionTitle(ascending: ascending)).tag(ascending)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Divider()
            Toggle("Folders First", isOn: Binding(get: { sorting.foldersFirst }, set: { value in
                var next = vm.fileSort; next.foldersFirst = value; vm.setFileSort(next)
            }))
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .macIconMenu()
        .help("Sort · \(sorting.caption)")
        .accessibilityLabel("Sort")
        .accessibilityValue(sorting.caption)
    }

    static func comparators(for sorting: OrbitFileSorting) -> [KeyPathComparator<MacFileEntry>] {
        let order: SortOrder = sorting.ascending ? .forward : .reverse
        switch sorting.key {
        case .name: return [KeyPathComparator(\MacFileEntry.name, order: order)]
        case .modified: return [KeyPathComparator(\MacFileEntry.sortDate, order: order)]
        case .size: return [KeyPathComparator(\MacFileEntry.sortSize, order: order)]
        case .kind: return [KeyPathComparator(\MacFileEntry.sortKind, order: order)]
        }
    }

    static func key(for comparator: KeyPathComparator<MacFileEntry>) -> OrbitFileSortKey? {
        let path: PartialKeyPath<MacFileEntry> = comparator.keyPath
        if path == \MacFileEntry.name as PartialKeyPath<MacFileEntry> { return .name }
        if path == \MacFileEntry.sortDate as PartialKeyPath<MacFileEntry> { return .modified }
        if path == \MacFileEntry.sortSize as PartialKeyPath<MacFileEntry> { return .size }
        if path == \MacFileEntry.sortKind as PartialKeyPath<MacFileEntry> { return .kind }
        return nil
    }
}

// MARK: - Breadcrumb and rail rows

/// One folder of the path; the last one is where you are.
private struct MacFilesCrumbButton: View {
    var title: String
    var isCurrent: Bool
    var action: () -> Void
    @State private var hovered = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(isCurrent ? .semibold : .regular))
                .foregroundStyle(isCurrent || hovered ? palette.text1 : palette.text2)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(hovered && !isCurrent ? palette.surface2 : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

private struct MacFilesRailRow: View {
    var title: String
    var symbol: String
    var isSelected: Bool
    var detail: String? = nil
    var action: () -> Void
    @State private var hovered = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? palette.accent : palette.text2)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.body.weight(isSelected ? .medium : .regular))
                        .foregroundStyle(palette.text1)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let detail {
                        Text(detail).font(.orbitFootnote).foregroundStyle(palette.text2).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background(isSelected ? palette.surface3 : (hovered ? palette.surface2 : Color.clear), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }
}

// MARK: - Location tile

/// A drive with how full it is, or one of the user's folders.
private struct MacFilesLocationTile: View {
    let location: MacFileLocation
    let usage: MacFilesVolumeUsage?
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: location.symbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(location.name).font(.body.weight(.medium)).foregroundStyle(palette.text1).lineLimit(1)
                        Text(usage?.label ?? location.path)
                            .font(.orbitFootnote.monospacedDigit())
                            .foregroundStyle(palette.text2)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                if let usage { MacBar(progress: usage.fraction) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(hovered ? palette.surface2 : palette.surface1, in: RoundedRectangle(cornerRadius: OrbitRadius.tile, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: OrbitRadius.tile, style: .continuous))
        }
        .buttonStyle(OrbitPlainPressStyle())
        .animation(.easeOut(duration: 0.12), value: hovered)
        .onHover { hovered = $0 }
        .help(location.path)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Move sheet

private struct MacFilesMoveSheet: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macTheme) private var theme
    let entries: [MacFileEntry]
    @State private var destination = ""

    private var trimmed: String { destination.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canMove: Bool { !trimmed.isEmpty && trimmed != (vm.filePath ?? "") }

    private var quickPicks: [MacFilesQuickPick] {
        var seen = Set<String>()
        var picks: [MacFilesQuickPick] = []
        func add(_ name: String, _ path: String, _ symbol: String) {
            guard !path.isEmpty, seen.insert(path).inserted else { return }
            picks.append(MacFilesQuickPick(name: name, path: path, symbol: symbol))
        }
        let moving = Set(entries.map(\.path))
        if let parent = vm.fileParentPath { add("Enclosing folder", parent, "arrow.turn.left.up") }
        for folder in vm.fileEntries where folder.isDirectory && !moving.contains(folder.path) { add(folder.name, folder.path, "folder.fill") }
        for favorite in vm.fileFavorites { add(favorite.name, favorite.path, "star.fill") }
        if let roots = vm.fileRoots {
            for shortcut in roots.shortcuts { add(shortcut.name, shortcut.path, shortcut.symbol) }
            for root in roots.roots { add(root.name, root.path, root.symbol) }
        }
        return picks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Move \(entries.count) item\(entries.count == 1 ? "" : "s")").font(.orbitSection)
            Text("Destination folder on \(vm.selectedPCName). Items are moved on the PC; nothing is copied to this Mac.")
                .font(.orbitFootnote).foregroundStyle(.secondary)
            TextField("C:\\Users\\…", text: $destination)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
            Text("Suggestions").font(.orbitSubheadStrong)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(quickPicks) { pick in
                        MacFilesRailRow(title: pick.name, symbol: pick.symbol, isSelected: pick.path == trimmed, detail: pick.path) {
                            destination = pick.path
                        }
                    }
                    if quickPicks.isEmpty {
                        Text("Type a folder path above.").font(.orbitFootnote).foregroundStyle(.secondary).padding(.vertical, 8)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(MacHoverButtonStyle())
                Button("Move") {
                    let target = trimmed
                    dismiss()
                    Task { await vm.move(entries, toDirectory: target) }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(MacHoverButtonStyle(tint: theme.accent, prominent: true))
                .disabled(!canMove)
            }
        }
        .padding(20)
        .frame(width: 480, height: 480)
        .background(MacAmbientBackground())
        .onAppear { destination = vm.filePath ?? "" }
    }
}
