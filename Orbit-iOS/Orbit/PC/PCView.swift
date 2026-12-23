import SwiftUI

// The PC tab (§5.1): "is my PC OK and can I play?" in one glance, everything else one tap away.
// Header with the PC menu and status · three rings and a verdict · the stream-launch card · volume ·
// Lock, Preview, Power · readings tiles · the PC and Insights lists. Offline, not-paired and demo states.
// Power itself lives in the Power sheet (Orbit/Power), Windows' countdown in the activity accessory.

struct PCView: View {
    @ObservedObject var vm: OrbitViewModel
    /// A page an `orbit://audio`-style link (or the iPad sidebar, when the window turns compact) pushes on this tab.
    @Binding var linkedPage: OrbitPCPage?
    @ObservedObject private var pro = OrbitProStore.shared
    @State private var detail: PCMetricDetail?
    @State private var showsEditor = false
    @State private var showsDiscovery = false
    @Environment(\.orbitPalette) private var palette
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(vm: OrbitViewModel, linkedPage: Binding<OrbitPCPage?> = .constant(nil)) {
        self.vm = vm
        _linkedPage = linkedPage
    }

    /// Demo metrics are online too; a demo Sleep or Shut down shows the offline state with a working Wake PC.
    private var isLive: Bool { vm.metrics.isOnline }
    private var isPaired: Bool { vm.isConfigured || vm.isDemoMode }
    private var pcName: String { vm.isDemoMode ? vm.metrics.hostname : vm.selectedPCName }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let gutter = OrbitSpacing.gutter(forWidth: geometry.size.width)
                let layout = PCLayout(width: geometry.size.width, gutter: gutter, isRegular: sizeClass == .regular,
                                      isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
                ScrollView {
                    Group {
                        if let columns = layout.columns, isPaired {
                            wideContent(columns)
                        } else {
                            content
                        }
                    }
                    .padding(.horizontal, gutter)
                    .padding(.top, OrbitSpacing.xxs)
                    .padding(.bottom, OrbitSpacing.xxl)
                    .frame(maxWidth: layout.maxContentWidth)
                    .frame(maxWidth: .infinity)
                    .animation(OrbitMotion.state, value: vm.metrics.isOnline)
                    .animation(OrbitMotion.state, value: vm.dashboardConfiguration)
                }
                .refreshable { await vm.refreshMetrics() }
            }
            .orbitCanvas()
            .navigationTitle("PC")
            .navigationBarTitleDisplayMode(.inline)
            // The PC's name is the header in the content; the bar keeps only its buttons ("PC" stays the back title).
            .modifier(PCHiddenBarTitle())
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // The Live Activity's one on/off switch: a phone with its Lock Screen platter, highlighted while on.
                    Toggle(isOn: Binding(get: { vm.isDynamicIslandActive }, set: { _ in
                        OrbitHaptics.press()
                        vm.toggleDynamicIsland()
                    })) {
                        Label("Live Activity", systemImage: "platter.filled.top.iphone")
                    }
                    .toggleStyle(.button)
                    .orbitToolbarIcon()
                    .disabled(!vm.isDynamicIslandActive && !vm.metrics.isOnline)
                    .accessibilityHint(vm.isDynamicIslandActive ? "Stops the Live Activity" : "Shows this PC on the Lock Screen and in the Dynamic Island")

                    Button {
                        vm.isShowingIPConfigSheet = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .orbitToolbarIcon()
                }
            }
            .navigationDestination(item: $linkedPage) { page in PCPageView(vm: vm, page: page) }
            .sheet(item: $detail) { detail in MetricDetailSheet(vm: vm, detail: detail) }
            .sheet(isPresented: $showsEditor) { ReadingsEditorView(vm: vm) }
            .sheet(isPresented: $showsDiscovery) { PCDiscoveryView(vm: vm) }
            .orbitAlert("Live Activity unavailable", isPresented: Binding(
                get: { vm.liveActivityError != nil && !vm.isShowingIPConfigSheet },
                set: { if !$0 { vm.liveActivityError = nil } }
            )) {
                Button("OK") { vm.liveActivityError = nil }
            } message: {
                Text(vm.liveActivityError ?? "Live Activities could not be started.")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            // "Manage PCs…" opens Settings, where the PCs live (§4.4).
            PCHeader(vm: vm, onAddPC: addPC, onManagePCs: { vm.isShowingIPConfigSheet = true }, onConnectDemo: addPC)

            if !isPaired {
                notPaired
                    .padding(.top, OrbitSpacing.xxxl)
            } else if isLive {
                online
            } else {
                offline
            }
        }
    }

    /// Demo mode stays on while the PC is found and paired; pairing ends it, closing the sheet keeps the demo.
    private func addPC() {
        showsDiscovery = true
    }

    // MARK: Online

    @ViewBuilder
    private var online: some View {
        // First-run tips (Orbit/Onboarding/OrbitTips.swift): the rings and Power, then the Live Activity and widgets.
        OrbitTipSequence(tips: [PCOverviewTip(), LiveActivityWidgetsTip()])
            .padding(.top, OrbitSpacing.m)
        onlineHero(ringDiameter: 104)

        if vm.metrics.telemetryAvailable != false {
            readings(dimmed: false)
                .padding(.top, OrbitSpacing.xxl)
        }

        lists
    }

    /// Rings and verdict, the stream-launch card, volume and the quick row: the whole iPhone page above the
    /// readings, and the left column on iPad.
    @ViewBuilder
    private func onlineHero(ringDiameter: CGFloat) -> some View {
        PCRingCluster(vm: vm, ringDiameter: ringDiameter, onSelect: { detail = .ring($0) }, onEdit: { showsEditor = true })
            .padding(.top, OrbitSpacing.xl)

        StreamLaunchCard(vm: vm)
            .padding(.top, OrbitSpacing.xxl)

        if vm.dashboardConfiguration.showsVolume {
            volumeCard
                .padding(.top, OrbitSpacing.item)
        }

        quickRow
            .padding(.top, OrbitSpacing.xl)
    }

    // MARK: Wide (iPad, 700 pt and wider)

    /// Two columns (§6.1): on the left (5/12) the header, rings at up to 128 pt, the stream card, volume and the
    /// quick row; on the right (7/12) the readings in three columns, then the PC and Insights lists.
    private func wideContent(_ columns: PCLayout.Columns) -> some View {
        HStack(alignment: .top, spacing: columns.spacing) {
            VStack(alignment: .leading, spacing: 0) {
                PCHeader(vm: vm, onAddPC: addPC, onManagePCs: { vm.isShowingIPConfigSheet = true }, onConnectDemo: addPC)
                if isLive {
                    onlineHero(ringDiameter: 128)
                } else {
                    offlineHero
                }
            }
            .frame(width: columns.leading, alignment: .topLeading)

            VStack(alignment: .leading, spacing: 0) {
                if isLive {
                    if vm.metrics.telemetryAvailable != false {
                        readings(dimmed: false, maxColumns: columns.readingColumns)
                    }
                } else if vm.lastUpdated != nil {
                    readings(dimmed: true, maxColumns: columns.readingColumns)
                }
                lists
            }
            // The first section header lines up with the PC's name on the left.
            .padding(.top, OrbitSpacing.xs)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var volumeCard: some View {
        let unavailable = vm.metrics.volumeAvailable == false
        return HStack(spacing: OrbitSpacing.s) {
            Button {
                OrbitHaptics.tap()
                Task { await vm.sendPowerAction("mute") }
            } label: {
                Image(systemName: vm.metrics.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(OrbitIconButtonStyle(diameter: 44, isActive: vm.metrics.isMuted))
            .accessibilityLabel(vm.metrics.isMuted ? "Unmute PC" : "Mute PC")

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("PC volume")
                        .font(.orbitSubheadStrong)
                        .foregroundStyle(palette.text1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 8)
                    Text(verbatim: unavailable ? "—" : (vm.metrics.isMuted ? "Muted" : "\(Int(vm.metrics.volume)) %"))
                        .orbitNumberFont(.row)
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
                Slider(value: Binding(get: { vm.metrics.volume }, set: { vm.setVolume($0) }), in: 0...100, step: 1) { editing in
                    vm.isDraggingVolume = editing
                    if !editing { OrbitHaptics.tap() }
                }
                .tint(vm.metrics.isMuted ? palette.text3 : palette.accent)
                .accessibilityLabel("PC volume")
            }
        }
        .padding(.horizontal, OrbitSpacing.cardPadding)
        .padding(.vertical, OrbitSpacing.s)
        .orbitCard()
        .disabled(!vm.metrics.isOnline || unavailable)
    }

    /// Lock · Preview · Power, three 56 pt round buttons.
    private var quickRow: some View {
        HStack(alignment: .top, spacing: 0) {
            OrbitLargeIconButton(title: "Lock", systemImage: "lock.fill") {
                OrbitHaptics.tap()
                Task { if await vm.sendPowerAction("lock") { OrbitHaptics.success() } }
            }
            .frame(maxWidth: .infinity)
            .disabled(!vm.metrics.isOnline)

            OrbitLargeIconButton(title: "Preview", systemImage: "rectangle.on.rectangle") {
                vm.openDesktopPreview()
            }
            .frame(maxWidth: .infinity)
            .disabled(!vm.metrics.isOnline)

            OrbitLargeIconButton(title: "Power", systemImage: "power") {
                vm.powerSheet = OrbitPowerSheetRequest()
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Readings

    @ViewBuilder
    private func readings(dimmed: Bool, maxColumns: Int = 2) -> some View {
        let tiles = vm.dashboardConfiguration.orderedVisibleTiles
        VStack(alignment: .leading, spacing: OrbitSpacing.item) {
            VStack(alignment: .leading, spacing: 2) {
                OrbitSectionHeader("Readings", topPadding: 0) {
                    Button("Edit") { showsEditor = true }
                        .buttonStyle(OrbitTextButtonStyle())
                        .accessibilityLabel("Edit readings")
                }
                if dimmed, let seen = vm.lastUpdated {
                    Text("Last seen \(seen.formatted(date: Calendar.current.isDateInToday(seen) ? .omitted : .abbreviated, time: .shortened))")
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text3)
                }
            }
            if tiles.isEmpty {
                OrbitListGroup {
                    Button { showsEditor = true } label: {
                        OrbitListRow("Choose readings", systemImage: "square.grid.2x2", subtitle: "Temperatures, power draw, storage and more.")
                    }
                    .buttonStyle(OrbitRowButtonStyle())
                }
            } else {
                PCReadingsGrid(vm: vm, tiles: tiles, dimmed: dimmed, maxColumns: maxColumns) { detail = .tile($0) }
            }
        }
    }

    // MARK: Lists

    /// The PC and Insights lists. The first one keeps its 32 pt top space unless it heads a column.
    @ViewBuilder
    private var lists: some View {
        listSection("PC", pages: OrbitPCPage.pcSection)
            .padding(.top, OrbitSpacing.xxl)
        listSection("Insights", pages: OrbitPCPage.insightsSection)
            .padding(.top, OrbitSpacing.xxl)
    }

    private func listSection(_ title: String, pages: [OrbitPCPage]) -> some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.item) {
            OrbitSectionHeader(title, topPadding: 0)
            OrbitListGroup {
                ForEach(Array(pages.enumerated()), id: \.element) { index, page in
                    if index > 0 { OrbitListDivider() }
                    link(page)
                }
            }
        }
    }

    private func link(_ page: OrbitPCPage) -> some View {
        NavigationLink {
            PCPageView(vm: vm, page: page)
        } label: {
            OrbitListRow(page.title, systemImage: page.systemImage, value: value(for: page), numericValue: page == .runningApps) {
                if page.isPro && !pro.isProUnlocked { OrbitBadge(text: "PRO", isPro: true) }
            }
        }
        .buttonStyle(OrbitRowButtonStyle())
    }

    private func value(for page: OrbitPCPage) -> String? {
        switch page {
        case .runningApps: vm.processes.isEmpty ? nil : "\(vm.processes.count)"
        case .hardware: hardwareSummary
        default: nil
        }
    }

    /// The graphics card without the maker's prefix ("RTX 4070"), else the processor.
    private var hardwareSummary: String? {
        let gpu = vm.specs?.gpus.first?.name ?? (vm.metrics.gpuName == "Graphics" ? nil : vm.metrics.gpuName)
        guard let name = gpu ?? (vm.metrics.cpuName == "Processor" ? nil : vm.metrics.cpuName) else { return nil }
        var short = name
        for prefix in ["NVIDIA GeForce ", "NVIDIA ", "AMD Radeon ", "AMD ", "Intel(R) ", "Intel "] where short.hasPrefix(prefix) {
            short = String(short.dropFirst(prefix.count))
            break
        }
        return short
    }

    // MARK: Offline

    @ViewBuilder
    private var offline: some View {
        offlineHero

        if vm.lastUpdated != nil {
            readings(dimmed: true)
                .padding(.top, OrbitSpacing.xxxl)
        }

        lists
    }

    /// The asleep ring, Wake PC and Retry: the top of the offline page, and the left column on iPad.
    private var offlineHero: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle()
                    .stroke(palette.track, lineWidth: 10)
                    .padding(5)
                Image(systemName: "power")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(palette.text3)
            }
            .frame(width: 160, height: 160)
            .accessibilityHidden(true)

            Text(vm.isWakingUp ? "Waking \(pcName)…" : "\(pcName) is offline")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, OrbitSpacing.xl)
            Text(offlineMessage)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
                .padding(.top, OrbitSpacing.xs)

            Group {
                if vm.pcMAC.isEmpty && !vm.isDemoMode {
                    Button {
                        OrbitHaptics.tap()
                        Task { await vm.connect() }
                    } label: { Label("Retry connection", systemImage: "arrow.clockwise") }
                        .buttonStyle(OrbitPrimaryButtonStyle())
                } else {
                    Button {
                        Task { await vm.wakePC() }
                    } label: {
                        HStack(spacing: 8) {
                            if vm.isWakingUp { ProgressView().tint(palette.onPrimary) } else { Image(systemName: "power") }
                            Text(vm.isWakingUp ? "Waking…" : "Wake PC")
                        }
                    }
                    .buttonStyle(OrbitPrimaryButtonStyle())
                    .disabled(vm.isWakingUp)
                }
            }
            .frame(maxWidth: 360)
            .padding(.top, OrbitSpacing.xl)

            if !vm.isDemoMode {
                Button(vm.pcMAC.isEmpty ? "Find my PC" : "Retry connection") {
                    if vm.pcMAC.isEmpty {
                        showsDiscovery = true
                    } else {
                        OrbitHaptics.tap()
                        Task { await vm.connect() }
                    }
                }
                .buttonStyle(OrbitTextButtonStyle())
                .disabled(vm.isWakingUp)
                .padding(.top, OrbitSpacing.xxs)
            }

            if !vm.statusLog.isEmpty, !vm.isDemoMode {
                Text(vm.statusLog)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text3)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(maxWidth: 360)
                    .padding(.top, OrbitSpacing.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, OrbitSpacing.xxl)
    }

    private var offlineMessage: String {
        if vm.isWakingUp { return "Wake-on-LAN sent. This takes up to half a minute." }
        if vm.isDemoMode { return "The sample PC is asleep. Wake it to see the demo again." }
        if vm.pcMAC.isEmpty { return "Orbit can wake it once it has seen the PC on. Turn it on, then retry." }
        return "Wake it over your network."
    }

    // MARK: Not paired

    private var notPaired: some View {
        VStack(spacing: 0) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(palette.text3)
                .accessibilityHidden(true)
            Text("Pair your PC")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .padding(.top, OrbitSpacing.s)
            Text("Install Orbit PC Companion on Windows, then find the PC on your network with the 6-digit code it shows.")
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
                .padding(.top, OrbitSpacing.xs)
            Button { showsDiscovery = true } label: {
                Label("Find my PC", systemImage: "dot.radiowaves.left.and.right")
            }
            .buttonStyle(OrbitPrimaryButtonStyle())
            .frame(maxWidth: 360)
            .padding(.top, OrbitSpacing.l)
            ShareLink(
                item: URL(string: "https://github.com/AceDimi2005/Orbit")!,
                subject: Text("Orbit PC Companion for Windows"),
                message: Text("Download the Orbit PC Companion for Windows here: https://github.com/AceDimi2005/Orbit")
            ) {
                Text("Get the PC Companion")
            }
            .buttonStyle(OrbitTextButtonStyle())
            .padding(.top, OrbitSpacing.xxs)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Hides the inline title without changing it, so pages pushed from the PC tab still go "back to PC".
private struct PCHiddenBarTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.toolbar(removing: .title)
        } else {
            content.toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "").accessibilityHidden(true) }
            }
        }
    }
}

/// How wide the PC tab is laid out. Compact width, accessibility text sizes and anything under 700 pt keep the
/// iPhone's single column (at most 720 pt wide, centred); a regular-width iPad window of 700 pt or more gets two
/// columns in at most 1100 pt.
struct PCLayout {
    struct Columns {
        var leading: CGFloat
        var spacing: CGFloat
        /// Readings tiles per row in the right column: three when each still gets 140 pt, else two.
        var readingColumns: Int
    }

    static let wideThreshold: CGFloat = 700
    static let wideMaxWidth: CGFloat = 1100

    var columns: Columns?
    var maxContentWidth: CGFloat

    init(width: CGFloat, gutter: CGFloat, isRegular: Bool, isAccessibilitySize: Bool) {
        guard isRegular, !isAccessibilitySize, width >= Self.wideThreshold else {
            columns = nil
            maxContentWidth = 720
            return
        }
        let spacing = OrbitSpacing.xl
        let inner = min(width, Self.wideMaxWidth) - 2 * gutter
        let leading = ((inner - spacing) * 5 / 12).rounded(.down)
        let trailing = inner - spacing - leading
        let tileGap = OrbitSpacing.item
        columns = Columns(leading: leading, spacing: spacing,
                          readingColumns: (trailing - 2 * tileGap) / 3 >= 140 ? 3 : 2)
        maxContentWidth = Self.wideMaxWidth
    }
}
