import MoonlightCore
import SwiftUI

// The PC page (§5.1 adapted to the Mac), laid out as a console: one wide panel with what runs on the PC (its art, frame
// rate and the Stream button) beside the CPU, GPU and memory rings · a strip with the volume, Lock, Preview and Power ·
// the Readings tiles. Offline it becomes one Wake block; without a PC, one "Pair your PC" empty state. The toolbar
// shows the PC's name and status; the iPhone's PC and Insights lists are the sidebar's sections here.

struct MacOverviewView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @State private var showsCustomizer = false
    @Environment(\.orbitPalette) private var palette

    private var isLive: Bool { vm.metrics.isOnline || vm.isDemoMode }

    var body: some View {
        MacPage {
            VStack(alignment: .leading, spacing: MacLayout.section) {
                if vm.currentPC == nil && !vm.isDemoMode {
                    unpairedState
                } else if !isLive {
                    offlineState
                    if vm.lastUpdated != nil { readings }
                } else {
                    VStack(alignment: .leading, spacing: MacLayout.card) {
                        if vm.metrics.telemetryAvailable == false && !vm.isDemoMode {
                            MacNotice(title: "Collecting the first readings", message: "Rings and readings appear as soon as \(vm.selectedPCName) reports them.", icon: "waveform.path.ecg")
                        }
                        MacStagePanel(rings: ringItems)
                        controlStrip
                    }
                    readings
                }
            }
        }
        .sheet(isPresented: $showsCustomizer) { MacDashboardCustomizer().environmentObject(vm).macAppearance() }
    }

    // MARK: Volume, Lock, Preview, Power

    private var controlStrip: some View {
        HStack(spacing: MacLayout.card) {
            MacVolumeCard()
            MacStripButton(title: "Lock", systemImage: "lock.fill") { Task { await vm.sendAction("lock") } }
                .help("Lock the PC (⇧⌘L)")
            MacStripButton(title: "Preview", systemImage: "eye.fill", isActive: vm.isStreaming) { vm.selectedSection = .preview }
                .help("Watch the PC's screen")
            MacStripButton(title: "Power", systemImage: "power") { vm.showPower() }
                .help("Sleep, restart or shut down")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Rings

    private var ringItems: [OrbitRingItem] {
        let m = vm.metrics
        let live = m.hasTelemetry
        func percent(_ fraction: Double?) -> String? { live ? fraction.map { "\(Int(($0 * 100).rounded()))" } : nil }
        let cpu = m.cpuUsage / 100
        let gpu = m.gpuUsage.map { $0 / 100 }
        let memory = m.ramTotalGB > 0 ? m.ramUsedGB / m.ramTotalGB : nil
        func item(_ id: String, _ label: String, _ fraction: Double?, _ caption: String?) -> OrbitRingItem {
            let value = percent(fraction)
            return OrbitRingItem(id: id, value: value ?? "—", unit: value == nil ? nil : "%", label: label,
                                 caption: live ? caption : nil, progress: live ? fraction : nil)
        }
        return [
            item("cpu", "CPU", cpu, m.cpuTemp.map { "\(Int($0.rounded()))°" }
                ?? m.cpuClockMHz.map { "\(MacFormat.decimal($0 / 1000, digits: 2)) GHz" }),
            item("gpu", "GPU", gpu, m.gpuTemp.map { "\(Int($0.rounded()))°" }),
            item("memory", "Memory", memory, m.ramTotalGB > 0 ? "\(MacFormat.decimal(m.ramUsedGB)) of \(Int(m.ramTotalGB.rounded())) GB" : nil)
        ]
    }

    // MARK: Readings

    private var readings: some View {
        VStack(alignment: .leading, spacing: 12) {
            OrbitSectionHeader("Readings", topPadding: 0) {
                Button("Edit") { showsCustomizer = true }
                    .buttonStyle(OrbitTextButtonStyle())
            }
            if !isLive, let last = vm.lastUpdated {
                Text("Last seen \(last.formatted(date: .omitted, time: .shortened))")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text3)
            }
            MacBalancedGrid {
                ForEach(MacReadingTile.tiles(for: vm.dashboardMetrics)) { tile in
                    tileView(tile)
                }
            }
            .opacity(isLive ? 1 : 0.6)
        }
    }

    @ViewBuilder
    private func tileView(_ tile: MacReadingTile) -> some View {
        let m = vm.metrics
        let series = vm.history.values(for: tile.metrics[0])
        switch tile {
        case .temperatures:
            MacMetricCard(title: "Temperatures", subtitle: "CPU · GPU",
                          valueText: [m.cpuTemp, m.gpuTemp].map { $0.map { "\(Int($0.rounded()))°" } ?? "—" }.joined(separator: " · "),
                          progress: nil, icon: "", accent: .clear,
                          detail: "CPU · GPU" + (vm.peaks.gpuTemp.map { " · peak \(Int($0))°" } ?? ""), history: series)
        case .powerDraw:
            MacMetricCard(title: "Power draw", subtitle: "CPU · GPU",
                          valueText: MacFormat.whole(m.totalPowerWatts, unit: "W"), progress: nil, icon: "", accent: .clear,
                          detail: [m.cpuPowerWatts.map { "CPU \(Int($0)) W" }, m.gpuPowerWatts.map { "GPU \(Int($0)) W" }].compactMap { $0 }.joined(separator: " · "),
                          history: vm.history.values(for: .gpuPower))
        case .fans:
            MacMetricCard(title: "Fans", subtitle: "CPU · GPU",
                          valueText: MacFormat.whole(m.cpuFanRPM, unit: "RPM"), progress: nil, icon: "", accent: .clear,
                          detail: m.gpuFanPercent.map { "CPU · GPU \(Int($0))%" } ?? "CPU", history: series)
        case .single(let metric):
            singleTile(metric, history: series)
        }
    }

    @ViewBuilder
    private func singleTile(_ metric: MacMetric, history series: [Double]) -> some View {
        let m = vm.metrics
        switch metric {
        case .vram:
            MacMetricCard(title: metric.title, subtitle: m.gpuName, valueText: m.vramUsedGB.map { "\(MacFormat.decimal($0)) GB" } ?? "—",
                          progress: m.vramUsagePercent.map { $0 / 100 }, icon: "", accent: .clear,
                          detail: m.vramTotalGB.map { "of \(MacFormat.decimal($0)) GB" })
        case .storage:
            MacMetricCard(title: metric.title, subtitle: vm.specs?.disks.first?.name ?? "System drive",
                          valueText: m.ssdTotalTB > 0 ? "\(MacFormat.decimal(max(0, m.ssdTotalTB - m.ssdUsedTB), digits: 2)) TB" : "—",
                          progress: m.ssdUsagePercent.map { $0 / 100 }, icon: "", accent: .clear,
                          detail: m.ssdTotalTB > 0 ? "free of \(MacFormat.decimal(m.ssdTotalTB, digits: 2)) TB" : nil)
        case .coolantTemperature:
            MacMetricCard(title: metric.title, subtitle: m.coolerName, valueText: MacFormat.whole(m.liquidTemp, unit: "°C"), progress: nil,
                          icon: "", accent: .clear, detail: m.coolerName, history: series)
        case .cpuClock:
            MacMetricCard(title: metric.title, subtitle: m.cpuName, valueText: m.cpuClockMHz.map { "\(MacFormat.decimal($0 / 1000, digits: 2)) GHz" } ?? "—",
                          progress: nil, icon: "", accent: .clear, detail: m.cpuClockSource, history: series)
        case .network:
            MacMetricCard(title: metric.title, subtitle: m.networkInterface ?? "Network",
                          valueText: MacFormat.transferRate(m.networkDownloadMBps), progress: nil, icon: "", accent: .clear,
                          detail: ["Download", m.networkUploadMBps.map { "↑ \(MacFormat.transferRate($0))" }].compactMap { $0 }.joined(separator: " · "),
                          history: series)
        case .diskActivity:
            MacMetricCard(title: metric.title, subtitle: "Disk throughput", valueText: MacFormat.transferRate(m.diskReadMBps), progress: nil,
                          icon: "", accent: .clear, detail: m.diskWriteMBps.map { "Write \(MacFormat.transferRate($0))" }, history: series)
        case .uptime:
            MacMetricCard(title: metric.title, subtitle: "Since Windows started", valueText: m.formattedUptime, progress: nil, icon: "", accent: .clear,
                          detail: "Since Windows started")
        case .fps:
            MacMetricCard(title: metric.title, subtitle: m.activeGame ?? "No game running",
                          valueText: m.fps.flatMap { $0 > 0 ? "\(Int($0.rounded())) fps" : nil } ?? "—", progress: nil, icon: "", accent: .clear,
                          detail: m.fps.flatMap { $0 > 0 ? "\(MacFormat.decimal(1000 / $0, digits: 1)) ms · \(m.activeGame ?? "")" : nil } ?? (m.activeGame ?? "No game running"),
                          history: series)
        default:
            // CPU, GPU and memory load are the rings; power, temperatures and fans come in pairs.
            EmptyView()
        }
    }

    // MARK: Offline and unpaired

    private var offlineState: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().stroke(palette.surface2, lineWidth: 8).frame(width: 112, height: 112)
                if vm.isWaking {
                    ProgressView().controlSize(.large)
                } else {
                    Image(systemName: "power")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(palette.text2)
                }
            }
            .accessibilityHidden(true)
            Text(vm.isWaking ? "Waking \(vm.selectedPCName)…" : "\(vm.selectedPCName) is asleep")
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 20)
            Text(offlineMessage)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
                .padding(.top, 6)
            Button {
                Task { await vm.wakePC() }
            } label: {
                Label(vm.isWaking ? "Waking…" : "Wake PC", systemImage: "power")
            }
            .buttonStyle(OrbitPrimaryButtonStyle(size: .compact, fullWidth: false))
            .disabled(vm.isWaking || vm.currentPC?.macAddress.isEmpty == true)
            .padding(.top, 20)
            Button("Retry connection") { Task { await vm.refreshMetrics() } }
                .buttonStyle(OrbitTextButtonStyle())
            if let error = vm.connectionError {
                Text(error)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 460)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .orbitCard()
    }

    private var offlineMessage: String {
        if vm.currentPC?.macAddress.isEmpty == true {
            return "Connect once while the PC is on so Orbit can save its MAC address for waking."
        }
        return "Wake it over your network."
    }

    private var unpairedState: some View {
        VStack(spacing: 0) {
            OrbitEmptyState(icon: "desktopcomputer", title: "Pair your PC",
                            message: "Install Orbit PC Companion on Windows, then pair with its 6-digit code or import the PC from your iPhone.",
                            actionTitle: "Find my PC", actionIsPrimary: true) { vm.showSettings(.pcs) }
            HStack(spacing: 16) {
                Button("Get the PC Companion") {
                    if let url = URL(string: "https://github.com/AceDimi2005/Orbit/raw/main/Orbit-Windows-Agent.zip") { NSWorkspace.shared.open(url) }
                }
                Button("Try demo mode") { vm.setDemoMode(true) }
            }
            .buttonStyle(OrbitTextButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }
}

// MARK: - Readings tiles

/// A Readings tile: pairs (Temperatures, Power draw, Fans) or one reading. CPU, GPU and memory load are the rings.
enum MacReadingTile: Identifiable, Hashable {
    case temperatures, powerDraw, fans
    case single(MacMetric)

    var id: String {
        switch self {
        case .temperatures: "temperatures"
        case .powerDraw: "powerDraw"
        case .fans: "fans"
        case .single(let metric): metric.rawValue
        }
    }

    var metrics: [MacMetric] {
        switch self {
        case .temperatures: [.cpuTemperature, .gpuTemperature]
        case .powerDraw: [.cpuPower, .gpuPower]
        case .fans: [.cpuFan, .gpuFan]
        case .single(let metric): [metric]
        }
    }

    static let ringMetrics: Set<MacMetric> = [.cpuLoad, .gpuLoad, .memory]

    /// The chosen cards in their order, with each pair shown once where its first half is.
    static func tiles(for chosen: [MacMetric]) -> [MacReadingTile] {
        var result: [MacReadingTile] = []
        for metric in chosen where !ringMetrics.contains(metric) {
            let tile: MacReadingTile
            switch metric {
            case .cpuTemperature, .gpuTemperature: tile = .temperatures
            case .cpuPower, .gpuPower: tile = .powerDraw
            case .cpuFan, .gpuFan: tile = .fans
            default: tile = .single(metric)
            }
            if !result.contains(tile) { result.append(tile) }
        }
        return result
    }
}

// MARK: - Verdict

/// One short line built from simple rules: what is working hard, or hot, or that all is calm. The game and its frame
/// rate are next to it in the panel, so they are not repeated here.
enum MacPCVerdict {
    @MainActor
    static func text(vm: OrbitMacViewModel) -> String {
        let m = vm.metrics
        guard m.hasTelemetry else { return "Collecting the first readings…" }
        let loads: [(String, Double?, Double?)] = [
            ("GPU", m.gpuUsage.map { $0 / 100 }, m.gpuTemp),
            ("CPU", m.cpuUsage / 100, m.cpuTemp),
            ("Memory", m.ramTotalGB > 0 ? m.ramUsedGB / m.ramTotalGB : nil, nil),
        ]
        if let busy = loads.filter({ ($0.1 ?? 0) >= 0.85 }).max(by: { ($0.1 ?? 0) < ($1.1 ?? 0) }) {
            if busy.0 == "Memory" { return "Memory is almost full — \(MacFormat.percent((busy.1 ?? 0) * 100))" }
            return busy.2.map { "\(busy.0) is working hard — \(Int($0.rounded())) °C" } ?? "\(busy.0) is working hard"
        }
        if let hot = [("GPU", m.gpuTemp), ("CPU", m.cpuTemp)].filter({ ($0.1 ?? 0) >= 85 }).max(by: { ($0.1 ?? 0) < ($1.1 ?? 0) }),
           let temperature = hot.1 {
            return "\(hot.0) is hot — \(Int(temperature.rounded())) °C"
        }
        let busiest = max(m.cpuUsage, m.gpuUsage ?? 0)
        let hottest = [m.cpuTemp, m.gpuTemp].compactMap { $0 }.max()
        if busiest < 15 {
            return hottest.map { $0 < 70 } ?? true ? "Idle and running cool" : "Idle, but warm — \(Int((hottest ?? 0).rounded())) °C"
        }
        if let hottest, hottest >= 75 { return "Busy and warm — \(Int(hottest.rounded())) °C" }
        return "Running cool"
    }
}

// MARK: - The panel

/// The PC page's one wide panel: what to stream (what runs on the PC, the last game, or the desktop) with the page's one
/// prominent button on the left, the three rings on the right, over the game's own art blurred into the surface.
/// Streaming itself happens on the Play page, which this hands the request to (`pendingStreamAction`).
struct MacStagePanel: View {
    var rings: [OrbitRingItem]
    @EnvironmentObject var vm: OrbitMacViewModel
    @StateObject private var library = OrbitGameLibraryController()
    @StateObject private var covers = OrbitGameCoverStore()
    @ObservedObject private var stream = MoonlightStreamController.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.orbitPalette) private var palette
    @State private var confirmsQuit = false

    private enum Mode: Equatable {
        case playing(String, OrbitLibraryGame?)
        case recent(String, Date, OrbitLibraryGame?)
        case desktop
    }

    private var games: [OrbitLibraryGame] { MacPlayLibrary.libraryGames(library.games, sunshineRunningTitle: nil) }

    private var mode: Mode {
        if let active = vm.metrics.activeGame, !active.isEmpty {
            let match = games.first { $0.title.caseInsensitiveCompare(active) == .orderedSame }
            return .playing(match?.title ?? active, match)
        }
        if let running = games.first(where: \.isRunning) { return .playing(running.title, running) }
        if let last = games.filter({ $0.lastPlayed != nil }).max(by: { ($0.lastPlayed ?? .distantPast) < ($1.lastPlayed ?? .distantPast) }),
           let date = last.lastPlayed {
            return .recent(last.title, date, last)
        }
        return .desktop
    }

    private var isReturning: Bool { stream.session?.isActive == true }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 32) {
                launch
                    .frame(minWidth: 380, maxWidth: .infinity, alignment: .leading)
                ringRow(diameter: 96)
                    .frame(width: 372)
            }
            VStack(alignment: .leading, spacing: 24) {
                launch
                ringRow(diameter: 96)
            }
        }
        .padding(24)
        .environment(\.orbitSurfaceLevel, 1)
        .background { backdrop }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1))
        .animation(OrbitMotion.state, value: mode)
        .task(id: "\(vm.selectedPCID)|\(vm.isDemoMode)|\(vm.metrics.isOnline)") { await loadLibrary() }
        .confirmationDialog("Quit \(vm.metrics.activeGame ?? "the game")?", isPresented: $confirmsQuit, titleVisibility: .visible) {
            Button("Quit Game", role: .destructive) {
                Task { await vm.sendAction("kill_game") }
                library.markStopped()
            }
            Button("Keep Playing", role: .cancel) {}
        } message: {
            Text("\(vm.selectedPCName) closes the game. Unsaved progress may be lost.")
        }
    }

    private func ringRow(diameter: CGFloat) -> some View {
        OrbitRingCluster(items: rings, maxDiameter: diameter) { item in
            vm.selectedSection = item.id == "memory" ? .processes : .sessions
        }
    }

    private var launch: some View {
        HStack(alignment: .center, spacing: 20) {
            thumbnail
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    if case .playing = mode { Circle().fill(palette.positive).frame(width: 7, height: 7).accessibilityHidden(true) }
                    Text(eyebrow)
                }
                .font(.orbitSubhead.weight(.medium))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                Text(title)
                    .font(.orbitDisplay)
                    .foregroundStyle(palette.text1)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                detailLine
                    .padding(.top, 6)
                HStack(spacing: 8) {
                    Button { primary() } label: {
                        Label(isReturning ? "Return to stream" : "Stream", systemImage: isReturning ? "arrow.up.forward.app" : "play.fill")
                    }
                    .buttonStyle(OrbitPrimaryButtonStyle(size: .large, fullWidth: false))
                    .accessibilityLabel(primaryTitle)
                    .help("Streams in Orbit's own window (⇧⌘S for the desktop)")
                    if mode != .desktop, !isReturning {
                        Button("Desktop") { handOff(.desktop) }
                            .buttonStyle(OrbitSecondaryButtonStyle(size: .large))
                            .accessibilityLabel("Stream desktop")
                            .help("Stream the desktop instead (⇧⌘S)")
                    }
                    if case .playing = mode { menu }
                }
                .padding(.top, 18)
            }
        }
    }

    private var title: String {
        switch mode {
        case .playing(let title, _), .recent(let title, _, _): title
        case .desktop: "Desktop"
        }
    }

    private var eyebrow: String {
        switch mode {
        case .playing(_, let game): game.map { "Playing now · \($0.source.title)" } ?? "Playing now"
        case .recent(_, let date, _): OrbitGameFormat.played(date).map { "Last \($0.prefix(1).lowercased() + $0.dropFirst())" } ?? "Played recently"
        case .desktop: "Ready to stream"
        }
    }

    /// The frame rate with its last minutes while a game runs, else how the PC is doing.
    @ViewBuilder
    private var detailLine: some View {
        if case .playing = mode, let fps = vm.metrics.fps, fps > 0 {
            HStack(alignment: .center, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(verbatim: "\(Int(fps.rounded()))")
                        .orbitNumberFont(.stat)
                        .foregroundStyle(palette.text1)
                        .contentTransition(.numericText())
                    Text("fps · \(MacFormat.decimal(1000 / fps, digits: 1)) ms")
                        .font(.orbitSubhead)
                        .foregroundStyle(palette.text2)
                }
                .fixedSize()
                let series = vm.history.values(for: .fps)
                if series.count >= 3 {
                    MacSparkline(values: series, tint: palette.accent)
                        .frame(minWidth: 60, maxWidth: 130)
                        .frame(height: 22)
                }
            }
        } else {
            Text(MacPCVerdict.text(vm: vm))
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .lineLimit(2)
                .contentTransition(.opacity)
                .animation(OrbitMotion.state, value: MacPCVerdict.text(vm: vm))
        }
    }

    private var artGame: OrbitLibraryGame? {
        switch mode {
        case .playing(_, let game?), .recent(_, _, let game?): game
        case .playing(let title, nil), .recent(let title, _, nil): OrbitLibraryGame(id: "title:\(title)", source: .sunshine, title: title)
        case .desktop: nil
        }
    }

    /// The game's art, blurred until only its colours are left and sunk into the surface so text keeps its contrast.
    private var backdrop: some View {
        ZStack {
            palette.surface1
            if let artGame {
                MacArtBackdrop(game: artGame, covers: covers, icons: vm.appIcons)
                    .saturation(1.3)
                    .opacity(0.6)
                    .id(artGame.id)
                    .transition(.opacity)
            }
            LinearGradient(colors: [palette.surface1.opacity(0.15), palette.surface1.opacity(0.75)], startPoint: .leading, endPoint: .trailing)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: OrbitRadius.cover, style: .continuous)
        Group {
            if let artGame {
                MacGameArtwork(game: artGame, covers: covers, icons: vm.appIcons)
            } else {
                Rectangle().fill(palette.surface2)
                    .overlay { Image(systemName: "display").font(.system(size: 32, weight: .light)).foregroundStyle(palette.text2) }
            }
        }
        .frame(width: 112, height: 150)
        .clipShape(shape)
        .overlay(shape.strokeBorder(palette.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }

    private var menu: some View {
        Menu {
            Button("Open Play") { vm.selectedSection = .library }
            Divider()
            Button("Quit Game…", role: .destructive) { confirmsQuit = true }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.text1)
                .frame(width: 36, height: 36)
                .background(palette.surface3, in: Circle())
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
    }

    private var primaryTitle: String {
        if isReturning { return "Return to stream" }
        switch mode {
        case .playing(let title, _), .recent(let title, _, _): return "Stream \(title)"
        case .desktop: return "Stream desktop"
        }
    }

    private func primary() {
        if isReturning { openWindow(id: "stream"); return }
        switch mode {
        case .playing(let title, let game), .recent(let title, _, let game):
            handOff(.game(game?.id ?? title))
        case .desktop:
            handOff(.desktop)
        }
    }

    private func handOff(_ action: MacStreamAction) {
        vm.selectedSection = .library
        vm.pendingStreamAction = action
    }

    private func loadLibrary() async {
        if vm.isDemoMode {
            library.showDemo()
            covers.configure(scope: "demo", makeClient: nil)
            return
        }
        library.select(pcID: vm.selectedPCID)
        covers.configure(scope: vm.selectedPCID, makeClient: vm.currentPC == nil ? nil : { [vm] in try vm.client() })
        guard vm.metrics.isOnline, vm.currentPC != nil else { return }
        await library.refresh { try vm.client() }
    }
}

// MARK: - Control strip

/// PC volume in one line: mute, the slider and its value.
struct MacVolumeCard: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette

    private var available: Bool { vm.metrics.volumeAvailable != false }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Task { await vm.sendAction("mute") }
            } label: {
                Image(systemName: vm.metrics.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .buttonStyle(OrbitIconButtonStyle(diameter: 30, isActive: vm.metrics.isMuted))
            .help(vm.metrics.isMuted ? "Unmute PC (⇧⌘M)" : "Mute PC (⇧⌘M)")
            .accessibilityLabel(vm.metrics.isMuted ? "Unmute" : "Mute")
            Text("Volume")
                .font(.body.weight(.medium))
                .foregroundStyle(palette.text1)
                .fixedSize()
            Slider(value: Binding(get: { vm.metrics.volume }, set: { vm.setVolume($0) }), in: 0...100) { editing in
                vm.isDraggingVolume = editing
            }
            .controlSize(.small)
            .labelsHidden()
            .accessibilityLabel("PC volume")
            Text(verbatim: !available ? "—" : (vm.metrics.isMuted ? "Muted" : "\(Int(vm.metrics.volume))%"))
                .orbitNumberFont(.row)
                .foregroundStyle(palette.text2)
                .contentTransition(.numericText())
                .frame(width: 46, alignment: .trailing)
        }
        .disabled(!available)
        .padding(.horizontal, 14)
        .frame(minHeight: 52, maxHeight: .infinity)
        .orbitCard()
    }
}

/// One action of the strip: glyph and name side by side on its own card. `isActive` inverts it for an on/off state.
struct MacStripButton: View {
    var title: String
    var systemImage: String
    var isActive = false
    var action: () -> Void
    @State private var hovered = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isActive ? palette.onPrimary : palette.text2)
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isActive ? palette.onPrimary : palette.text1)
                    .lineLimit(1)
            }
            .frame(minWidth: 104, minHeight: 52, maxHeight: .infinity)
            .background(isActive ? palette.primaryFill : (hovered ? palette.surface2 : palette.surface1),
                        in: RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous))
        }
        .buttonStyle(OrbitPlainPressStyle())
        .animation(.easeOut(duration: 0.12), value: hovered)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

// MARK: - Readings editor

/// Choose and order the Readings tiles, with presets. The rings stay CPU, GPU and memory.
struct MacDashboardCustomizer: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette
    @State private var draft: [MacMetric] = []

    private static let choices: [MacMetric] = MacMetric.allCases.filter { !MacReadingTile.ringMetrics.contains($0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Readings").font(.orbitTitle).foregroundStyle(palette.text1)
                Spacer()
                Menu("Presets") {
                    Button("Balanced") { draft = MacMetric.defaultDashboard }
                    Button("Gaming") { draft = [.fps, .vram, .gpuPower, .cpuPower, .gpuTemperature, .cpuTemperature, .network] }
                    Button("Cooling") { draft = [.cpuTemperature, .gpuTemperature, .coolantTemperature, .cpuFan, .gpuFan] }
                    Button("All") { draft = MacMetric.allCases }
                }
                .fixedSize()
            }
            Text("Temperatures, power and fans show CPU and GPU together in one tile. Readings your PC doesn't report show “—”.")
                .font(.orbitFootnote)
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(Self.choices) { metric in
                    Toggle(metric.title, isOn: Binding(get: { draft.contains(metric) }, set: { on in
                        if on { if !draft.contains(metric) { draft.append(metric) } } else { draft.removeAll { $0 == metric } }
                    }))
                    .toggleStyle(.switch)
                }
            }
            .frame(minHeight: 320)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") { vm.dashboardMetrics = orderedDraft; dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440, height: 560)
        .onAppear { draft = vm.dashboardMetrics }
    }

    /// Keeps the existing order; the rings' metrics stay so other Macs and older versions keep their cards.
    private var orderedDraft: [MacMetric] {
        let rings = vm.dashboardMetrics.filter { MacReadingTile.ringMetrics.contains($0) }
        let existing = vm.dashboardMetrics.filter { draft.contains($0) && !rings.contains($0) }
        let added = draft.filter { !vm.dashboardMetrics.contains($0) }
        return rings + existing + added
    }
}
