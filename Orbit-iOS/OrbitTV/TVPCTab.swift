import MoonlightCore
import SwiftUI
import UIKit

/// PC (§6.3): three rings with the verdict on the left, Now playing with ( Lock ) ( Power… ) on the right; then shelves:
/// Readings, Running apps, Display, Shortcuts and My Buttons. Power… is the only place for Sleep, Restart and Shut down.
struct TVPCTab: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @EnvironmentObject var sunshine: MoonlightHostCoordinator
    @EnvironmentObject var library: OrbitGameLibraryController
    @EnvironmentObject var covers: OrbitGameCoverStore
    @EnvironmentObject var router: TVRouter
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @Environment(\.orbitPalette) private var palette
    @State private var confirmQuit = false
    @State private var showsAllApps = false

    private var isLive: Bool { vm.metrics.isOnline || vm.isDemoMode }
    private var hasPC: Bool { vm.currentPC != nil || vm.isDemoMode }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVLayout.sectionSpacing) {
                header
                if !hasPC {
                    TVEmptyState(symbol: "desktopcomputer", title: "No PC yet",
                                 message: "Add your Windows PC in Settings to see how it's doing and control it from here.") {
                        Button("Add a PC") { vm.selectedTab = TVTab.settings.rawValue }
                            .tvPrimaryButton()
                    }
                } else if !isLive {
                    offlineHero
                } else {
                    hero
                    VStack(alignment: .leading, spacing: TVLayout.sectionSpacing - TVLayout.liftRoom) {
                        TVReadingsShelf()
                        TVRunningAppsSection(showsAll: $showsAllApps)
                        TVDisplayModeSection()
                        shortcuts
                        TVDeckSection()
                    }
                }
            }
            .padding(.top, 20)
            .padding(.bottom, 80)
        }
        .confirmationDialog("Quit \(vm.metrics.activeGame ?? "the game") on \(vm.metrics.hostname)?", isPresented: $confirmQuit, titleVisibility: .visible) {
            Button("Quit game", role: .destructive) {
                let title = vm.metrics.activeGame ?? "the game"
                let running = TVLibrary.runningGame(in: TVLibrary.games(vm: vm, library: library, sunshine: sunshine), vm: vm)
                router.quit(title, sunshineApp: running?.sunshineApp, vm: vm, sunshine: sunshine, library: library)
                if vm.isDemoMode { vm.metrics.activeGame = nil; vm.metrics.fps = nil }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Unsaved progress in the game may be lost.")
        }
        .fullScreenCover(isPresented: $showsAllApps) {
            TVRunningAppsPage { showsAllApps = false }.environmentObject(vm)
        }
    }

    // MARK: Header

    private var statusText: (String, Color, String?) {
        if vm.isDemoMode { return ("Demo", palette.text3, nil) }
        if vm.isWaking { return ("Waking…", palette.warning, nil) }
        if vm.metrics.isOnline, vm.metrics.sessionLocked == true { return ("Locked", palette.text2, "lock.fill") }
        if vm.metrics.isOnline { return (vm.usingSecondaryAddress ? "Online · remote" : "Online", palette.positive, nil) }
        return ("Offline", palette.text3, nil)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(hasPC ? vm.metrics.hostname : "PC")
                .font(.title2.bold())
                .foregroundStyle(palette.text1)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if hasPC {
                HStack(spacing: 20) {
                    let status = statusText
                    TVStatusLabel(text: status.0, tint: status.1, symbol: status.2)
                    if isLive {
                        Text(verbatim: "\(vm.metrics.cpuName) · \(vm.metrics.gpuName)")
                            .font(.callout)
                            .foregroundStyle(palette.text3)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    // MARK: Hero

    private var ringItems: [OrbitRingItem] {
        let m = vm.metrics
        let live = m.telemetryAvailable != false
        func percent(_ fraction: Double?) -> String? { live ? fraction.map { "\(Int(($0 * 100).rounded()))" } : nil }
        let cpu = m.cpuUsage / 100
        let gpu = m.gpuUsage.map { $0 / 100 }
        let memory = m.ramTotalGB > 0 ? m.ramUsedGB / m.ramTotalGB : nil
        return [
            OrbitRingItem(id: "cpu", value: percent(cpu) ?? "—", unit: percent(cpu) == nil ? nil : "%", label: "CPU",
                          caption: live ? (m.cpuTemp.map { "\(TVFormat.whole($0))°" } ?? m.cpuClockMHz.map { String(format: "%.2f GHz", $0 / 1000) }) : nil,
                          progress: live ? cpu : nil),
            OrbitRingItem(id: "gpu", value: percent(gpu) ?? "—", unit: percent(gpu) == nil ? nil : "%", label: "GPU",
                          caption: live ? m.gpuTemp.map { "\(TVFormat.whole($0))°" } : nil, progress: live ? gpu : nil),
            OrbitRingItem(id: "memory", value: percent(memory) ?? "—", unit: percent(memory) == nil ? nil : "%", label: "Memory",
                          caption: live && m.ramTotalGB > 0 ? "\(TVFormat.gigabytes(m.ramUsedGB)) of \(TVFormat.whole(m.ramTotalGB)) GB" : nil,
                          progress: live ? memory : nil),
        ]
    }

    private var hero: some View {
        HStack(alignment: .top, spacing: 64) {
            VStack(alignment: .leading, spacing: 32) {
                HStack(alignment: .top, spacing: 24) {
                    ForEach(ringItems) { TVRingStat(item: $0) }
                }
                Text(TVVerdict.text(vm: vm))
                    .font(.callout)
                    .foregroundStyle(palette.text2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 780, alignment: .leading)
                    .contentTransition(.opacity)
            }
            VStack(alignment: .leading, spacing: 32) {
                nowPlaying
                HStack(spacing: 32) {
                    Button { Task { await router.run("lock", done: "Locked \(vm.metrics.hostname)", vm: vm) } } label: {
                        Label("Lock", systemImage: "lock")
                    }
                    .buttonStyle(.bordered)
                    Button { router.showsPower = true } label: {
                        Label("Power…", systemImage: "power")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
        }
    }

    /// The running game (art, title, fps) with Stream and Quit game, or Stream desktop when nothing runs.
    private var nowPlaying: some View {
        let games = TVLibrary.games(vm: vm, library: library, sunshine: sunshine)
        let title = vm.metrics.activeGame.flatMap { $0.isEmpty ? nil : $0 }
        let game = TVLibrary.runningGame(in: games, vm: vm)
        return VStack(alignment: .leading, spacing: 24) {
            Text("Now playing")
                .font(.callout.weight(.semibold))
                .foregroundStyle(palette.text2)
            HStack(spacing: 28) {
                Group {
                    if let game {
                        TVGameArt(game: game, covers: covers, icons: vm.appIcons,
                                  sunshineArt: TVLibrary.sunshineArt(for: game, sunshine: sunshine, pcID: vm.selectedPCID), shape: .landscape)
                    } else {
                        Rectangle().fill(palette.surface2)
                            .overlay {
                                Image(systemName: title == nil ? "display" : "gamecontroller")
                                    .font(.system(size: 44))
                                    .foregroundStyle(palette.text3)
                            }
                    }
                }
                .frame(width: 240, height: 135)
                .clipShape(RoundedRectangle(cornerRadius: OrbitRadius.coverWide, style: .continuous))
                VStack(alignment: .leading, spacing: 8) {
                    Text(title ?? "Nothing is playing")
                        .font(.headline)
                        .foregroundStyle(palette.text1)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if title != nil {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            if let fps = vm.metrics.fps, fps > 0 {
                                TVValueText(value: TVFormat.whole(fps), unit: "fps", font: .headline)
                                Text(String(format: "· %.1f ms", 1000 / max(1, fps)))
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(palette.text2)
                            } else {
                                Text("Running on PC").font(.callout).foregroundStyle(palette.text2)
                            }
                        }
                    } else {
                        Text("Stream the desktop, or pick a game in Play.")
                            .font(.callout)
                            .foregroundStyle(palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(spacing: 32) {
                Button {
                    if let game {
                        router.streamGame(game, vm: vm, sunshine: sunshine, library: library, streamSettings: streamSettings)
                    } else {
                        router.streamDesktop(vm: vm, sunshine: sunshine, streamSettings: streamSettings)
                    }
                } label: {
                    Label(title == nil ? "Stream desktop" : "Stream", systemImage: "play.fill")
                }
                .tvPrimaryButton()
                if title != nil {
                    Button { confirmQuit = true } label: { Label("Quit game", systemImage: "xmark") }
                        .buttonStyle(.bordered)
                }
            }
        }
        .tvSurface()
    }

    /// Offline: what to do, with Wake PC.
    private var offlineHero: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("\(vm.metrics.hostname) is offline")
                .font(.headline)
                .foregroundStyle(palette.text1)
            Text(vm.statusBanner)
                .font(.callout)
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 32) {
                Button { Task { await vm.wakePC(); router.show(vm.statusBanner) } } label: {
                    Label(vm.isWaking ? "Waking…" : "Wake PC", systemImage: "power")
                }
                .tvPrimaryButton()
                Button("PCs in Settings") { vm.selectedTab = TVTab.settings.rawValue }
                    .buttonStyle(.bordered)
            }
            .focusSection()
        }
        .tvSurface()
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        TVShelf("Shortcuts", subtitle: "Keys pressed on \(vm.metrics.hostname)", spacing: 32) {
            shortcut("Show desktop", symbol: "menubar.dock.rectangle", action: "show_desktop", done: "Showed the desktop")
            shortcut("Task view", symbol: "rectangle.3.group", action: "task_view", done: "Opened Task view")
            shortcut("Switch window", symbol: "macwindow.on.rectangle", action: "alt_tab", done: "Switched window")
            shortcut("Full screen", symbol: "arrow.up.left.and.arrow.down.right", action: "fullscreen", done: "Pressed F11")
            shortcut("Screenshot", symbol: "camera.viewfinder", action: "screenshot", done: "Saved a screenshot on the PC")
        }
    }

    private func shortcut(_ title: String, symbol: String, action: String, done: String) -> some View {
        Button { Task { await router.run(action, done: done, vm: vm) } } label: {
            Label(title, systemImage: symbol)
        }
        .buttonStyle(.bordered)
    }
}

// MARK: - Verdict

/// One line, at most two, in words: what is working hard (or hot), what is playing, or that all is calm.
enum TVVerdict {
    @MainActor
    static func text(vm: OrbitTVViewModel) -> String {
        let m = vm.metrics
        guard m.telemetryAvailable != false else { return "Collecting the first readings from \(m.hostname)…" }
        var sentences: [String] = []
        let loads: [(String, Double?, Double?)] = [
            ("GPU", m.gpuUsage.map { $0 / 100 }, m.gpuTemp),
            ("CPU", m.cpuUsage / 100, m.cpuTemp),
            ("Memory", m.ramTotalGB > 0 ? m.ramUsedGB / m.ramTotalGB : nil, nil),
        ]
        if let busy = loads.filter({ ($0.1 ?? 0) >= 0.85 }).max(by: { ($0.1 ?? 0) < ($1.1 ?? 0) }) {
            if busy.0 == "Memory" {
                sentences.append("Memory is almost full — \(TVFormat.whole((busy.1 ?? 0) * 100)) %.")
            } else if let temperature = busy.2 {
                sentences.append("\(busy.0) is working hard — \(TVFormat.whole(temperature)) °C.")
            } else {
                sentences.append("\(busy.0) is working hard.")
            }
        } else if let hot = [("GPU", m.gpuTemp), ("CPU", m.cpuTemp)].filter({ ($0.1 ?? 0) >= 85 }).max(by: { ($0.1 ?? 0) < ($1.1 ?? 0) }),
                  let temperature = hot.1 {
            sentences.append("\(hot.0) is hot — \(TVFormat.whole(temperature)) °C.")
        }
        if let game = m.activeGame, !game.isEmpty {
            if let fps = m.fps, fps > 0 {
                sentences.append("\(game) at \(TVFormat.whole(fps)) fps.")
            } else {
                sentences.append("Playing \(game).")
            }
        }
        if sentences.isEmpty {
            let busiest = max(m.cpuUsage, m.gpuUsage ?? 0)
            let hottest = [m.cpuTemp, m.gpuTemp].compactMap { $0 }.max()
            if busiest < 15 {
                sentences.append(hottest.map { $0 < 70 } ?? true ? "Idle and running cool." : "Idle, but warm — \(TVFormat.whole(hottest ?? 0)) °C.")
            } else if let hottest, hottest >= 75 {
                sentences.append("Busy and warm — \(TVFormat.whole(hottest)) °C.")
            } else {
                sentences.append("Running cool.")
            }
        }
        return sentences.joined(separator: " ")
    }
}

// MARK: - Readings

/// The readings the rings don't show, as focusable tiles (so the remote can move along them).
struct TVReadingsShelf: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @Environment(\.orbitPalette) private var palette

    private struct Reading: Identifiable {
        var id: String
        var label: String
        var value: String
        var unit: String?
        var line: String?
        var heat: Double? = nil
    }

    private var readings: [Reading] {
        let m = vm.metrics
        guard m.telemetryAvailable != false else { return [] }
        var list: [Reading] = []
        if m.cpuTemp != nil || m.gpuTemp != nil {
            let cpu = m.cpuTemp.map { "\(TVFormat.whole($0))°" } ?? "—"
            let gpu = m.gpuTemp.map { "\(TVFormat.whole($0))°" } ?? "—"
            list.append(Reading(id: "temps", label: "Temperatures", value: "\(cpu) · \(gpu)", line: "CPU · GPU",
                                heat: [m.cpuTemp, m.gpuTemp].compactMap { $0 }.max().map { $0 / 100 }))
        }
        if let fps = m.fps, fps > 0 {
            list.append(Reading(id: "fps", label: "Frame rate", value: TVFormat.whole(fps), unit: "fps",
                                line: [String(format: "%.1f ms", 1000 / max(1, fps)), m.fpsSource].compactMap { $0 }.joined(separator: " · ")))
        }
        if m.cpuPowerWatts != nil || m.gpuPowerWatts != nil {
            let total = (m.cpuPowerWatts ?? 0) + (m.gpuPowerWatts ?? 0)
            let cpu = m.cpuPowerWatts.map { TVFormat.whole($0) } ?? "—", gpu = m.gpuPowerWatts.map { TVFormat.whole($0) } ?? "—"
            list.append(Reading(id: "power", label: "Power draw", value: TVFormat.whole(total), unit: "W", line: "CPU \(cpu) W · GPU \(gpu) W"))
        }
        if let used = m.vramUsedGB, let total = m.vramTotalGB, total > 0 {
            list.append(Reading(id: "vram", label: "Video memory", value: TVFormat.gigabytes(used), unit: "GB",
                                line: "of \(TVFormat.whole(total)) GB", heat: used / total))
        }
        if m.ssdTotalTB > 0 {
            let free = max(0, m.ssdTotalTB - m.ssdUsedTB)
            list.append(Reading(id: "storage", label: "Storage", value: free >= 1 ? String(format: "%.2f", free) : TVFormat.whole(free * 1000),
                                unit: free >= 1 ? "TB" : "GB", line: "free of \(String(format: "%.1f", m.ssdTotalTB)) TB"))
        }
        if let down = m.networkDownloadMBps {
            list.append(Reading(id: "network", label: "Network", value: String(format: "%.1f", down), unit: "MB/s",
                                line: m.networkUploadMBps.map { String(format: "Down · up %.1f MB/s", $0) } ?? "Download"))
        }
        if let read = m.diskReadMBps {
            list.append(Reading(id: "disk", label: "Disk activity", value: String(format: "%.0f", read), unit: "MB/s",
                                line: m.diskWriteMBps.map { String(format: "Read · write %.0f MB/s", $0) } ?? "Read"))
        }
        if m.cpuFanRPM != nil || m.gpuFanPercent != nil {
            list.append(Reading(id: "fans", label: "Fans", value: m.cpuFanRPM.map { TVFormat.whole($0) } ?? "—", unit: m.cpuFanRPM == nil ? nil : "rpm",
                                line: m.gpuFanPercent.map { "CPU · GPU \(TVFormat.whole($0)) %" } ?? "CPU"))
        }
        if let liquid = m.liquidTemp {
            list.append(Reading(id: "coolant", label: "Coolant", value: String(format: "%.1f°", liquid), line: "Liquid temperature"))
        }
        if m.uptimeSeconds > 0 {
            list.append(Reading(id: "uptime", label: "Uptime", value: m.formattedUptime,
                                line: vm.isDemoMode || vm.pingMs <= 0 ? nil : "Ping \(vm.pingMs) ms"))
        }
        return list
    }

    var body: some View {
        let readings = readings
        if !readings.isEmpty {
            TVShelf("Readings") {
                ForEach(readings) { reading in
                    // A tile does nothing when pressed; it takes focus so the remote can move along the shelf.
                    Button {} label: { tile(reading) }
                        .buttonStyle(.card)
                        .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func tile(_ reading: Reading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(reading.label)
                .font(.callout.weight(.semibold))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
            Spacer(minLength: 0)
            TVValueText(value: reading.value, unit: reading.unit, font: .title3, color: palette.valueColor(reading.heat))
            if let line = reading.line, !line.isEmpty {
                Text(verbatim: line)
                    .font(.callout)
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(28)
        .frame(width: TVLayout.tile.width, height: TVLayout.tile.height, alignment: .topLeading)
        .background(palette.surface1)
    }
}

// MARK: - Running apps

/// The busiest apps on the PC with End task; "Show all" opens the full list.
struct TVRunningAppsSection: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @Binding var showsAll: Bool
    @Environment(\.orbitPalette) private var palette

    private static let shown = 5

    var body: some View {
        let sorted = TVRunningApps.sorted(vm.processes)
        VStack(alignment: .leading, spacing: 24) {
            TVSectionTitle("Running apps", subtitle: vm.processStatusMessage ?? (sorted.isEmpty ? nil : "\(sorted.count) apps · busiest first"))
            if sorted.isEmpty {
                HStack(spacing: 24) {
                    if vm.isLoadingProcesses { ProgressView() }
                    Text(vm.isLoadingProcesses ? "Loading the apps on \(vm.metrics.hostname)…" : "No apps reported yet.")
                        .font(.callout)
                        .foregroundStyle(palette.text2)
                }
            } else {
                VStack(spacing: 16) {
                    ForEach(sorted.prefix(Self.shown)) { process in
                        TVProcessRow(process: process)
                    }
                }
                if sorted.count > Self.shown {
                    Button("Show all \(sorted.count) apps") { showsAll = true }
                        .buttonStyle(.bordered)
                }
            }
        }
        .padding(.top, TVLayout.liftRoom)
        .focusSection()
        .task(id: "\(vm.selectedPCID)|\(vm.metrics.isOnline)|\(vm.isDemoMode)") {
            while !Task.isCancelled {
                await vm.refreshProcesses()
                do { try await Task.sleep(for: .seconds(15)) } catch { break }
            }
        }
    }
}

enum TVRunningApps {
    static func sorted(_ processes: [TVProcessItem]) -> [TVProcessItem] {
        processes.sorted { ($0.cpuPercent ?? -1) > ($1.cpuPercent ?? -1) }
    }
}

/// One app: icon, name, its load in words, and End task (which asks first).
struct TVProcessRow: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    let process: TVProcessItem
    @Environment(\.orbitPalette) private var palette
    @State private var confirm = false

    private var detail: String {
        var parts: [String] = []
        if let cpu = process.cpuPercent { parts.append(String(format: "CPU %.0f %%", cpu)) }
        if let gpu = process.gpuPercent, gpu >= 0.5 { parts.append(String(format: "GPU %.0f %%", gpu)) }
        if let memory = process.memoryMB { parts.append(memory >= 1024 ? String(format: "%.1f GB", memory / 1024) : String(format: "%.0f MB", memory)) }
        if !process.canTerminate { parts.append("Protected") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 28) {
            OrbitAppIconView(store: vm.appIcons, iconID: process.iconID, size: 64) {
                Image(systemName: process.canTerminate ? "app" : "lock.shield")
                    .font(.system(size: 34))
                    .foregroundStyle(palette.text3)
                    .frame(width: 64, height: 64)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(process.name)
                    .font(.headline)
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: detail)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("End task") { confirm = true }
                .buttonStyle(.bordered)
                .disabled(!process.canTerminate)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(palette.surface1, in: RoundedRectangle(cornerRadius: OrbitRadius.tile, style: .continuous))
        .confirmationDialog("End \(process.name)?", isPresented: $confirm, titleVisibility: .visible) {
            Button("End task", role: .destructive) { Task { await vm.terminateProcess(process) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Unsaved work in it may be lost.")
        }
    }
}

/// Every running app, full screen.
struct TVRunningAppsPage: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    var onDone: () -> Void
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        ZStack {
            palette.bg0.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center) {
                        TVSectionTitle("Running apps on \(vm.metrics.hostname)", subtitle: vm.processStatusMessage)
                        Button("Done", action: onDone)
                            .buttonStyle(.bordered)
                    }
                    .focusSection()
                    .padding(.bottom, 20)
                    ForEach(TVRunningApps.sorted(vm.processes)) { process in
                        TVProcessRow(process: process)
                    }
                }
                .padding(.vertical, 60)
            }
        }
        .onExitCommand(perform: onDone)
    }
}

// MARK: - Power

/// The only place for Sleep, Restart and Shut down on Apple TV: a full-screen page with a confirmation step, Wake PC
/// while the PC is offline, and the countdown with Cancel while Windows warns.
struct TVPowerPage: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @EnvironmentObject var router: TVRouter
    @Environment(\.orbitPalette) private var palette
    @State private var confirming: Action?
    @FocusState private var focus: Focus?

    enum Focus: Hashable { case action(Action), back, wake }

    enum Action: String, CaseIterable, Identifiable {
        case sleep, restart, shutdown
        var id: String { rawValue }

        var title: String {
            switch self {
            case .sleep: "Sleep"
            case .restart: "Restart"
            case .shutdown: "Shut down"
            }
        }

        var symbol: String {
            switch self {
            case .sleep: "moon"
            case .restart: "arrow.clockwise"
            case .shutdown: "power"
            }
        }
    }

    private var isLive: Bool { vm.metrics.isOnline || vm.isDemoMode }
    private var canWake: Bool { vm.isDemoMode || (vm.currentPC?.macAddress.isEmpty == false) }

    var body: some View {
        ZStack {
            palette.bg0.ignoresSafeArea()
            VStack(spacing: 48) {
                if let action = confirming {
                    confirmation(action)
                } else {
                    VStack(spacing: 14) {
                        Text("Power")
                            .font(.title2.bold())
                            .foregroundStyle(palette.text1)
                        TVStatusLabel(text: "\(vm.metrics.hostname) · \(isLive ? (vm.isDemoMode ? "Demo" : "Online") : "Offline")",
                                      tint: isLive ? palette.positive : palette.text3)
                    }
                    if isLive { actions } else { offline }
                    Button("Cancel") { router.showsPower = false }
                        .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: 1000)
            .padding(80)
            .animation(OrbitMotion.state, value: confirming)
        }
        .onExitCommand {
            if confirming != nil { confirming = nil } else { router.showsPower = false }
        }
    }

    private func subtitle(_ action: Action) -> String {
        switch action {
        case .sleep: canWake ? "Wake it again from Orbit." : "Wake-on-LAN isn't set up yet, so wake it at the PC."
        case .restart, .shutdown: "Windows warns for 30 seconds first. You can cancel."
        }
    }

    private var actions: some View {
        VStack(spacing: 24) {
            ForEach(Action.allCases) { action in
                Button {
                    confirming = action
                    focus = .back
                } label: {
                    HStack(spacing: 32) {
                        Image(systemName: action.symbol)
                            .font(.title3)
                            .frame(width: 60)
                        VStack(alignment: .leading, spacing: 4) {
                            // Hierarchical styles, not palette colours: a focused bordered button turns white and
                            // inverts .primary/.secondary, while a fixed light colour would vanish on it.
                            Text(action.title)
                                .font(.headline)
                                .foregroundStyle(action == .shutdown ? AnyShapeStyle(palette.danger) : AnyShapeStyle(.primary))
                            Text(subtitle(action))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .focused($focus, equals: .action(action))
            }
        }
        .focusSection()
        .defaultFocus($focus, .action(.sleep))
    }

    private var offline: some View {
        VStack(spacing: 28) {
            Text(vm.isDemoMode ? "The sample PC wakes right away." :
                    (canWake ? "MAC address saved. Orbit wakes it over your network." :
                        "No MAC address saved yet. Connect once while the PC is on, and Orbit saves it for waking."))
                .font(.callout)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task {
                    await vm.wakePC()
                    router.show(vm.statusBanner)
                    router.showsPower = false
                }
            } label: {
                Label(vm.isWaking ? "Waking…" : "Wake PC", systemImage: "power")
            }
            .tvPrimaryButton()
            .disabled(!canWake && !vm.isDemoMode)
            .focused($focus, equals: .wake)
        }
    }

    private func confirmation(_ action: Action) -> some View {
        VStack(spacing: 36) {
            Image(systemName: action.symbol)
                .font(.system(size: 88, weight: .light))
                .foregroundStyle(action == .shutdown ? palette.danger : palette.text1)
            Text(question(action))
                .font(.title3.bold())
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(warning(action))
                .font(.callout)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 40) {
                Button(action.title) {
                    router.showsPower = false
                    Task {
                        await vm.sendAction(action.rawValue)
                        if vm.powerCountdown.running() == nil { router.show(vm.statusBanner) }
                    }
                }
                .tvDestructiveButton()
                .focused($focus, equals: .action(action))
                Button("Back") {
                    confirming = nil
                    focus = .action(action)
                }
                .buttonStyle(.bordered)
                .focused($focus, equals: .back)
            }
            .focusSection()
        }
        .transition(.opacity)
        // Back has the focus: one press never shuts the PC down by accident.
        .onAppear { focus = .back }
    }

    private func question(_ action: Action) -> String {
        switch action {
        case .sleep: "Put \(vm.metrics.hostname) to sleep?"
        case .restart: "Restart \(vm.metrics.hostname)?"
        case .shutdown: "Shut down \(vm.metrics.hostname)?"
        }
    }

    private func warning(_ action: Action) -> String {
        switch action {
        case .sleep: canWake ? "Open apps stay as they are. Wake it again from Orbit." :
            "Open apps stay as they are. Wake-on-LAN isn't set up, so you'll need to wake it at the PC."
        case .restart, .shutdown: "Save your open work. Windows shows a warning you can cancel."
        }
    }
}

// MARK: - Display mode (PC Companion 4.6.0+, Shared/OrbitPCDisplayAudio.swift)

/// Win+P from the Siri Remote (PC screen only, Duplicate, Extend, Second screen only) and HDR.
struct TVDisplayModeSection: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @EnvironmentObject var router: TVRouter
    @StateObject private var model = OrbitDisplayModeController()

    private var isLive: Bool { vm.metrics.isOnline && !vm.isDemoMode }

    private var subtitle: String {
        if let error = model.error { return error }
        if let message = model.message { return message }
        if model.olderAgent { return "Update the PC Companion to 4.6.0 or later to choose the display mode here." }
        if let status = model.status, !status.available { return status.reason ?? "Windows didn't report its displays." }
        guard let status = model.status else { return "Like Win+P on the PC." }
        let names = status.displays.map { "\($0.name) (\($0.active ? "on" : "off"))" }.joined(separator: " · ")
        return names.isEmpty ? "Like Win+P on the PC." : names
    }

    var body: some View {
        TVShelf("Display", subtitle: subtitle, spacing: 32) {
            if !model.olderAgent, model.status?.available != false {
                ForEach(OrbitDisplayMode.allCases) { mode in
                    let current = model.status?.currentMode == mode
                    Button {
                        if vm.isDemoMode { model.selectDemo(mode); return }
                        Task { await model.select(mode, { try vm.client() }) }
                    } label: {
                        Label(mode.title, systemImage: current ? "checkmark" : mode.symbol)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.switching != nil || model.status?.refusal(for: mode) != nil || model.status == nil || (!isLive && !vm.isDemoMode))
                    .accessibilityAddTraits(current ? .isSelected : [])
                }
            } else if model.olderAgent {
                // The older companion's own "extend" action.
                Button { Task { await router.run("restore_display", done: "Extended the displays", vm: vm) } } label: {
                    Label("Extend displays", systemImage: "display.2")
                }
                .buttonStyle(.bordered)
            }
            Button { Task { await router.run("toggle_hdr", done: "Switched HDR", vm: vm) } } label: {
                Label("Turn HDR on or off", systemImage: "sparkles.tv")
            }
            .buttonStyle(.bordered)
        }
        // Another PC or demo mode turning on or off starts over.
        .task(id: "\(vm.selectedPCID)|\(vm.isDemoMode)") {
            model.reset()
            while !Task.isCancelled {
                if vm.isDemoMode { model.showDemo() }
                else if vm.metrics.isOnline { await model.refresh({ try vm.client() }) }
                do { try await Task.sleep(for: .seconds(10)) } catch { break }
            }
        }
    }
}
