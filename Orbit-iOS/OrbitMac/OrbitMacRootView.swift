import SwiftUI

/// Main window (§6.2): a native sidebar (PC · Play · Remote · Files, then "Tools" and "Insights") with the PC switcher
/// in its footer, and the detail on the `bg0` canvas with Windows' countdown banner on top. The toolbar is every page's
/// header: the title, the PC with its status under it, "Connect your PC" while demo mode is on, Refresh and the one
/// Power button, whose popover is the only place in the window that sleeps, restarts or shuts down.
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
                .navigationTitle(title)
                .navigationSubtitle(subtitle)
                .modifier(MacPlainToolbar(isPlain: vm.selectedSection.fillsWindow))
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

    /// The PC page is named after the PC; every other page after itself.
    private var title: String {
        guard vm.selectedSection == .overview || vm.selectedSection == .pcs else { return vm.selectedSection.title }
        return vm.isConfigured ? vm.selectedPCName : "No PC paired"
    }

    private var subtitle: String {
        let onOverview = vm.selectedSection == .overview || vm.selectedSection == .pcs
        if vm.isDemoMode { return onOverview ? "Demo · sample data" : "\(vm.selectedPCName) · Demo" }
        guard let pc = vm.currentPC else { return onOverview ? "" : "No PC paired" }
        let status = MacPCStatusLine.text(vm: vm, detailed: onOverview)
        return onOverview ? status : "\(pc.name) · \(status)"
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: Binding(get: { Optional(vm.selectedSection) }, set: { if let value = $0 { vm.selectedSection = value } })) {
            Section {
                ForEach(MacSection.mainGroup) { sidebarRow($0) }
            }
            Section("Tools") {
                ForEach(MacSection.pcGroup) { sidebarRow($0) }
            }
            Section("Insights") {
                ForEach(MacSection.insightsGroup) { sidebarRow($0) }
            }
        }
        .listStyle(.sidebar)
        // A quiet grey selection; the accent stays on the selected page's glyph.
        .tint(palette.selection)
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
                .foregroundStyle(section == vm.selectedSection ? palette.accent : palette.text2)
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
                .frame(maxWidth: MacLayout.contentWidth)
                .padding(.horizontal, MacLayout.gutter)
                .padding(.top, 12)
                .padding(.bottom, 4)
                .frame(maxWidth: .infinity)
                .background(palette.bg0)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // Demo mode is said once, here, instead of on every page.
        if vm.isDemoMode {
            ToolbarItem(placement: .primaryAction) {
                Button("Connect your PC") { vm.setDemoMode(false); vm.showSettings(.pcs) }
                    .help("Leave demo mode and pair your own PC")
            }
            if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
        }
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

/// Pages that fill the window (a table, the trackpad) have nothing to scroll under the toolbar, so it needs no bar of
/// its own there; scrolling pages keep the system's.
private struct MacPlainToolbar: ViewModifier {
    let isPlain: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.toolbarBackgroundVisibility(isPlain ? .hidden : .automatic, for: .windowToolbar)
        } else {
            content.toolbarBackground(isPlain ? .hidden : .automatic, for: .windowToolbar)
        }
    }
}

private extension MacSection {
    var fillsWindow: Bool { self == .files || self == .processes || self == .sessions || self == .remote }
}

private extension OrbitPalette {
    /// The selected row of the sidebar, a step above the sidebar's own glass.
    var selection: Color { surface3.mix(with: .white, amount: 0.08) }
}

/// The selected PC's status in words: "Online · 3 ms", "Offline · last seen 22:14", "Locked", "Waking…". `detailed`
/// adds the uptime and says when the PC only answers on its secondary address.
enum MacPCStatusLine {
    @MainActor
    static func text(vm: OrbitMacViewModel, detailed: Bool) -> String {
        if vm.isWaking { return "Waking…" }
        guard vm.metrics.isOnline else {
            if detailed, let last = vm.lastUpdated { return "Offline · last seen \(last.formatted(date: .omitted, time: .shortened))" }
            return "Offline"
        }
        var parts = [vm.metrics.sessionLocked == true ? "Locked" : "Online"]
        parts.append(vm.pingMs >= 1000 ? "\(MacFormat.decimal(Double(vm.pingMs) / 1000)) s" : "\(vm.pingMs) ms")
        if detailed {
            if vm.metrics.hasTelemetry { parts.append("up \(vm.metrics.formattedUptime)") }
            if vm.usingSecondaryAddress { parts.append("via secondary IP") }
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - PC switcher (sidebar footer)

/// The selected PC with its status, as a pop-up menu: the saved PCs (✓), "Add a PC…", "Manage PCs…" and demo mode.
struct MacPCSwitcher: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @State private var hovered = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Group {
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
                HStack(spacing: 9) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.text2)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(vm.isConfigured ? vm.selectedPCName : "No PC")
                            .font(.body.weight(.medium))
                            .foregroundStyle(palette.text1)
                            .lineLimit(1)
                        OrbitStatusPill(statusKind, text: statusText)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.text3)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.white.opacity(hovered ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .animation(.easeOut(duration: 0.12), value: hovered)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .onHover { hovered = $0 }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
            .padding(.top, 6)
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
