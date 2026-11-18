import SwiftUI

/// The Files tab. iPhone, and iPad windows in compact width (Slide Over, a narrow Stage Manager window): one stack,
/// Locations → folder → subfolder. A regular-width iPad window (§6.1): Locations on the left, the open folder on the
/// right with its own stack for subfolders, and files or folders dragged in from other apps upload into that folder.
/// The store (and the transfer it may be running) outlives a switch between the two layouts.
struct PCFilesRoot: View {
    @ObservedObject var vm: OrbitViewModel
    @StateObject private var store: PCFilesStore
    @State private var opened: PCFolderRoute?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.orbitPalette) private var palette

    static let locationsWidth: CGFloat = 320

    init(vm: OrbitViewModel) {
        self.vm = vm
        _store = StateObject(wrappedValue: PCFilesStore(vm: vm))
    }

    /// Offline or not paired, the one centred empty state needs the whole width.
    private var isSplit: Bool { sizeClass == .regular && store.canBrowse }

    var body: some View {
        Group {
            if isSplit {
                split
            } else {
                NavigationStack {
                    PCFilesView(vm: vm, store: store, opened: $opened)
                }
            }
        }
    }

    private var split: some View {
        HStack(spacing: 0) {
            NavigationStack {
                PCFilesView(vm: vm, store: store, opened: $opened, isSidebar: true)
            }
            .frame(width: Self.locationsWidth)

            Rectangle()
                .fill(palette.separator)
                .frame(width: 1)
                .ignoresSafeArea()

            NavigationStack {
                if let opened {
                    PCFolderView(store: store, route: opened)
                        // Another place starts a fresh stack instead of reusing the last folder's state.
                        .id(opened.path)
                } else {
                    placeholder
                }
            }
            .frame(maxWidth: .infinity)
        }
        .task(id: defaultPlaceIdentity) { openDefaultPlace() }
    }

    private var placeholder: some View {
        OrbitEmptyState(icon: "folder", title: "Choose a place",
                        message: store.rootsLoading ? "Reading \(store.pcName)…" : "Pick a location or a drive on the left.")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .orbitCanvas()
    }

    private var defaultPlaceIdentity: String {
        "\(vm.connectionID)|\(vm.isDemoMode)|\(store.roots?.shortcuts.first?.path ?? store.roots?.roots.first?.path ?? "")"
    }

    /// With nothing open yet, the right column shows Downloads (else the first place) rather than a blank page.
    private func openDefaultPlace() {
        guard opened == nil, let roots = store.roots else { return }
        if let place = roots.shortcuts.first(where: { $0.name == "Downloads" }) ?? roots.shortcuts.first {
            opened = PCFolderRoute(path: place.path, name: place.name)
        } else if let drive = roots.roots.first {
            opened = PCFolderRoute(path: drive.path, name: drive.name)
        }
    }
}
