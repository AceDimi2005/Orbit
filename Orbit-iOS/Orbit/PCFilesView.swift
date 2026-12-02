import SwiftUI

/// The Files tab's root (§5.4): Locations (Desktop, Downloads, Documents, Pictures, Videos), then Drives with their
/// free space, then Favorites. Each opens a folder screen (Orbit/Files/PCFolderView.swift) on this tab's stack.
/// Files always use an immutable, pinned HTTPS client for the selected PC; transfers run in `PCFilesStore` and show
/// in the app-wide activity accessory. Demo Mode shows a sample PC without any network call.
struct PCFilesView: View {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject var store: PCFilesStore
    /// The folder open on the right (iPad split) or pushed on this stack (iPhone).
    @Binding var opened: PCFolderRoute?
    /// iPad split: Locations is the left column, so a tapped place opens on the right instead of being pushed,
    /// and the open place is highlighted.
    var isSidebar = false
    @Environment(\.orbitPalette) private var palette

    private var rootsIdentity: String { "\(vm.connectionID)|\(vm.isDemoMode)|\(vm.metrics.isOnline)" }

    var body: some View {
        Group {
            if store.canBrowse {
                locations
            } else {
                // Centred in the free space, not stuck at the top of a list.
                ScrollView {
                    PCFilesOfflineState(vm: vm)
                        .containerRelativeFrame(.vertical)
                }
                .refreshable { await vm.connect() }
            }
        }
        .orbitCanvas()
        .navigationTitle("Files")
        .modifier(PCFilesPushesFolders(store: store, opened: $opened, isEnabled: !isSidebar))
        .modifier(PCFilesPresentations(store: store, screen: ""))
        .task(id: rootsIdentity) { await store.loadRoots() }
        .onChange(of: vm.connectionID) { _, _ in
            // Another PC: its folders don't exist here, so the whole stack goes back to Locations.
            opened = nil
            store.resetConnection()
        }
        .onChange(of: vm.isDemoMode) { _, _ in
            opened = nil
            store.resetConnection()
        }
    }

    private var locations: some View {
        List {
            Section { OrbitTipSequence(tips: [FilesTip()]) }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            if let message = store.message {
                Section {
                    PCFilesMessageRow(message: message) { store.message = nil }
                }
                .orbitRow()
            }
            if let roots = store.roots {
                if !roots.shortcuts.isEmpty {
                    Section {
                        ForEach(roots.shortcuts) { place in
                            Button { open(place.path, name: place.name) } label: {
                                OrbitListRow(place.name, systemImage: place.folderSymbol)
                            }
                            .buttonStyle(OrbitRowButtonStyle())
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(rowBackground(place.path))
                            .contextMenu { favoriteButton(place.path, name: place.name) }
                        }
                    } header: { header("Locations") }
                    .orbitRow()
                }
                Section {
                    ForEach(roots.roots) { drive in
                        Button { open(drive.path, name: drive.name) } label: {
                            PCDriveRow(drive: drive)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(OrbitRowButtonStyle())
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(rowBackground(drive.path))
                    }
                } header: { header("Drives") }
                .orbitRow()
                if !store.favorites.isEmpty {
                    Section {
                        ForEach(store.favorites) { favorite in
                            Button { open(favorite.path, name: favorite.name) } label: {
                                OrbitListRow(favorite.name, systemImage: "star", subtitle: favorite.path)
                            }
                            .buttonStyle(OrbitRowButtonStyle())
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(rowBackground(favorite.path))
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { store.removeFavorite(favorite) } label: {
                                    Label("Remove", systemImage: "star.slash")
                                }
                            }
                            .contextMenu {
                                Button("Remove from Favorites", systemImage: "star.slash", role: .destructive) { store.removeFavorite(favorite) }
                            }
                        }
                    } header: { header("Favorites") }
                    .orbitRow()
                } else if !store.isDemo {
                    Section {
                    } header: { header("Favorites") } footer: {
                        Text("Add a folder you use often from its title menu or its context menu.")
                            .font(.orbitFootnote)
                            .foregroundStyle(palette.text2)
                    }
                }
            } else if store.rootsLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Reading \(store.pcName)…").font(.orbitSubhead).foregroundStyle(palette.text2)
                    }
                    .frame(maxWidth: .infinity, minHeight: OrbitSpacing.rowMinHeight)
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .orbitListChrome()
        .refreshable { await store.loadRoots() }
    }

    /// `surface1`, or `surface3` for the place open on the right in the iPad split.
    private func rowBackground(_ path: String) -> Color {
        isSidebar && opened?.path == path ? palette.surface3 : palette.surface1
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.orbitSection)
            .foregroundStyle(palette.text1)
            .textCase(nil)
            .lineLimit(2)
            .accessibilityAddTraits(.isHeader)
    }

    private func favoriteButton(_ path: String, name: String) -> some View {
        Button(store.isFavorite(path) ? "Remove from Favorites" : "Add to Favorites",
               systemImage: store.isFavorite(path) ? "star.slash" : "star") {
            store.toggleFavorite(path, name: name)
        }
    }

    private func open(_ path: String, name: String) {
        opened = PCFolderRoute(path: path, name: name)
    }
}

/// iPhone and narrow iPad windows: a tapped place pushes its folder on the Files stack.
private struct PCFilesPushesFolders: ViewModifier {
    let store: PCFilesStore
    @Binding var opened: PCFolderRoute?
    var isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content.navigationDestination(item: $opened) { route in PCFolderView(store: store, route: route) }
        } else {
            content
        }
    }
}
