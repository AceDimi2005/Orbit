import SwiftUI

/// Main window (§6.2): a native sidebar (PC · Play · Remote · Files, then "PC" and "Insights") with the PC switcher
/// in its footer, and the detail on the `bg0` canvas with Windows' countdown banner on top. The toolbar holds Refresh
/// and the one Power button, whose popover is the only place in the window that sleeps, restarts or shuts down.
struct MacRootView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette
    @Environment(\.openSettings) private var openSettings
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showsPower = false
    @State private var powerRequest = MacPowerRequest()
    @ObservedObject private var stream = MoonlightStreamController.shared

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 300)
        } detail: {
            detail
                .id(vm.selectedSection)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .safeAreaInset(edge: .top, spacing: 0) { countdownBanner }
                .background(palette.bg0.ignoresSafeArea())
                .animation(.easeInOut(duration: 0.15), value: vm.selectedSection)
                .navigationTitle(vm.selectedSection.title)
                .navigationSubtitle(subtitle)
                .toolbar { toolbarContent }
        }
        .onChange(of: vm.metrics.sessionLocked, initial: true) { _, locked in stream.pcLocked = locked == true }
        #if DEBUG
        .task { MacSnapshot.startIfRequested(vm: vm) }
        #endif
        .onChange(of: vm.settingsRequest) { _, _ in
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }
        .onChange(of: vm.powerRequest) { _, request in
            guard let request else { return }
            vm.powerRequest = nil
            powerRequest = request
            showsPower = true
        }
    }

    private var subtitle: String {
        if vm.isDemoMode { return "Demo" }
        guard let pc = vm.currentPC else { return "No PC paired" }
        return vm.metrics.isOnline ? pc.name : "\(pc.name) · Offline"
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: Binding(get: { Optional(vm.selectedSection) }, set: { if let value = $0 { vm.selectedSection = value } })) {
            Section {
                ForEach(MacSection.mainGroup) { sidebarRow($0) }
            }
            Section("PC") {
                ForEach(MacSection.pcGroup) { sidebarRow($0) }
            }
            Section("Insights") {
                ForEach(MacSection.insightsGroup) { sidebarRow($0) }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { MacPCSwitcher() }
    }

    private func sidebarRow(_ section: MacSection) -> some View {
        Label {
            HStack(spacing: 6) {
                Text(section.title)
                Spacer(minLength: 4)
                if section == .preview && vm.isStreaming {
                    Circle().fill(palette.danger).frame(width: 7, height: 7).accessibilityLabel("Live")
                } else if section == .library, stream.session?.isActive == true {
                    Circle().fill(palette.positive).frame(width: 7, height: 7).accessibilityLabel("Streaming")
                } else if section == .sessions, vm.historyList?.activeSession != nil {
                    Circle().fill(palette.danger).frame(width: 7, height: 7).accessibilityLabel("Recording")
                } else if section == .files, vm.transfer != nil {
                    ProgressView().controlSize(.mini)
                }
            }
        } icon: {
            Image(systemName: section.symbol)
        }
        .tag(section)
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        switch vm.selectedSection {
        case .overview, .pcs: MacOverviewView()
        case .library: MacLibraryView()
        case .remote: MacRemoteView()
        case .files: MacFilesView()
        case .audio: MacAudioView()
        case .display: MacDisplayView()
        case .processes: MacProcessesView()
        case .clipboard: MacClipboardView()
        case .deck: MacDeckView(deck: vm.deck)
        case .preview: MacPreviewView()
        case .sessions:
            proGated(.sessions, message: "Recorded sessions with FPS, temperature and power graphs are part of Orbit Pro.") { MacSessionsView() }
        case .electricity:
            proGated(.electricity, message: "What your PC costs to run each month is part of Orbit Pro.") { MacElectricityView() }
        case .monthly:
            proGated(.monthly, message: "Your month in games, with top games, records and energy, is part of Orbit Pro.") { MacMonthlySummaryPage() }
        case .hardware: MacHardwareView()
        }
    }

    @ViewBuilder
    private func proGated<Content: View>(_ section: MacSection, message: String, @ViewBuilder content: () -> Content) -> some View {
        if OrbitProStore.shared.isProUnlocked || vm.isDemoMode {
            content()
        } else {
            MacProLockedPage(title: section.title, message: message)
        }
    }

    @ViewBuilder
    private var countdownBanner: some View {
        if vm.powerCountdown.countdown != nil {
            MacPowerCountdownBanner()
                .frame(maxWidth: 1180)
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 4)
                .frame(maxWidth: .infinity)
                .background(palette.bg0)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task { await vm.refreshMetrics() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Refresh now (⌘R)")
            Button {
                powerRequest = MacPowerRequest()
                showsPower.toggle()
            } label: {
                Label("Power", systemImage: "power")
            }
            .help("Sleep, restart, shut down or wake the PC")
            .disabled(!vm.isConfigured)
            .popover(isPresented: $showsPower, arrowEdge: .bottom) {
                MacPowerPanel(initialStep: powerRequest.confirm, fromLink: powerRequest.fromLink) { showsPower = false }
                    .id(powerRequest.id)
                    .environmentObject(vm)
                    .environment(\.orbitPalette, palette)
                    .padding(20)
                    .frame(width: 360)
                    .background(palette.bg0)
            }
        }
    }
}

// MARK: - PC switcher (sidebar footer)

/// The selected PC with its status, as a pop-up menu: the saved PCs (✓), "Add a PC…", "Manage PCs…" and demo mode.
struct MacPCSwitcher: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            Menu {
                ForEach(vm.savedPCs) { pc in
                    Button {
                        if vm.isDemoMode { vm.setDemoMode(false) }
                        vm.selectPC(pc)
                    } label: {
                        if pc.id == vm.selectedPCID && !vm.isDemoMode { Label(pc.name, systemImage: "checkmark") } else { Text(pc.name) }
                    }
                }
                if !vm.savedPCs.isEmpty { Divider() }
                Button("Add a PC…") { vm.showSettings(.pcs) }
                Button("Manage PCs…") { vm.showSettings(.pcs) }
                Divider()
                Button(vm.isDemoMode ? "Leave Demo Mode" : "Demo Mode") { vm.setDemoMode(!vm.isDemoMode) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.text2)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vm.isConfigured ? vm.selectedPCName : "No PC")
                            .font(.orbitSubheadStrong)
                            .foregroundStyle(palette.text1)
                            .lineLimit(1)
                        OrbitStatusPill(statusKind, text: statusText)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.glyph)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .help("Switch PC")
            .accessibilityLabel("PC: \(vm.selectedPCName), \(statusText)")
        }
    }

    private var statusKind: OrbitStatusKind {
        if vm.isDemoMode { return .demo }
        if vm.isWaking { return .waking }
        if vm.metrics.isOnline, vm.metrics.sessionLocked == true { return .locked }
        return vm.metrics.isOnline ? .online : .offline
    }

    private var statusText: String {
        if vm.isDemoMode { return "Demo" }
        if vm.isWaking { return "Waking…" }
        if vm.currentPC == nil { return "Not paired" }
        if vm.metrics.isOnline, vm.metrics.sessionLocked == true { return "Locked" }
        return vm.metrics.isOnline ? "Online · \(vm.pingMs) ms" : "Offline"
    }
}

// MARK: - Orbit Pro locked page

struct MacProLockedPage: View {
    let title: String
    let message: String
    @ObservedObject private var store = OrbitProStore.shared
    @Environment(\.macTheme) private var theme
    @State private var showsPaywall = false

    var body: some View {
        OrbitEmptyState(icon: "lock", title: title, message: message, actionTitle: "Unlock with Orbit Pro",
                        actionIsPrimary: true, fillsSpace: true) { showsPaywall = true }
            .sheet(isPresented: $showsPaywall) { OrbitProUnlockView(accent: theme.accent) { showsPaywall = false } }
    }
}
