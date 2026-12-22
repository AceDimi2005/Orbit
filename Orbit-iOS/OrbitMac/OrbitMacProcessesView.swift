import AppKit
import SwiftUI

/// Task manager: searchable, sortable process table with auto-refresh and End Task.
/// Readings the agent does not report are shown as "—", never estimated.
struct MacProcessesView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @Environment(\.orbitPalette) private var palette
    @AppStorage("mac.processesAutoRefresh") private var autoRefresh = true
    @AppStorage("mac.processesInterval") private var interval = 5
    /// The columns get smaller widths when the card is too small for the comfortable ones.
    @State private var narrowTable = false
    @State private var query = ""
    @State private var selection = Set<MacProcess.ID>()
    @State private var sortOrder: [KeyPathComparator<MacProcess>] = [KeyPathComparator(\MacProcess.cpuSortValue, order: .reverse)]
    @State private var pendingEnd: [MacProcess] = []
    @State private var showsEndDialog = false

    private static let intervals = [2, 5, 10]

    var body: some View {
        Group {
            if vm.currentPC == nil && !vm.isDemoMode {
                MacPage { notPairedState }
            } else if !vm.metrics.isOnline {
                MacPage { offlineState }
            } else {
                content
            }
        }
        .task(id: refreshKey) { await runRefreshLoop() }
        .task(id: vm.processActionStatus) { await autoDismissActionStatus() }
        .onChange(of: vm.selectedPCID) { _, _ in
            selection = []
            query = ""
            pendingEnd = []
            showsEndDialog = false
            Task { await vm.refreshProcesses() }
        }
        .onChange(of: vm.processes) { _, processes in
            let ids = Set(processes.map(\.id))
            selection = selection.filter { ids.contains($0) }
        }
        .confirmationDialog(endDialogTitle, isPresented: $showsEndDialog, titleVisibility: .visible) {
            Button(endButtonTitle, role: .destructive) { confirmEnd() }
            Button("Cancel", role: .cancel) { pendingEnd = [] }
        } message: {
            Text(endDialogMessage)
        }
    }

    // MARK: - Derived state

    private var pcName: String { vm.isDemoMode ? "Example PC" : (vm.currentPC?.name ?? vm.metrics.hostname) }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// Processes matching the search box, unsorted.
    private var matching: [MacProcess] {
        let needle = trimmedQuery
        guard !needle.isEmpty else { return vm.processes }
        return vm.processes.filter { $0.name.lowercased().contains(needle) || String($0.pid).contains(needle) }
    }
    private var filtered: [MacProcess] { matching.sorted(using: sortOrder) }
    private var selectedProcesses: [MacProcess] { vm.processes.filter { selection.contains($0.id) } }
    private var canEndSelection: Bool {
        !selectedProcesses.isEmpty && selectedProcesses.allSatisfy(\.canTerminate) && vm.endingProcessID == nil
    }
    /// Demo mode simulates Wake-on-LAN in `vm.wakePC()`, so it can always "wake".
    private var canWake: Bool { vm.isDemoMode || !(vm.currentPC?.macAddress.isEmpty ?? true) }
    private var cpuTotal: Double? {
        let values = vm.processes.compactMap(\.cpuPercent).filter(\.isFinite)
        return values.isEmpty ? nil : values.reduce(0, +)
    }
    private var memoryTotalMB: Double? {
        let values = vm.processes.compactMap(\.memoryMB).filter(\.isFinite)
        return values.isEmpty ? nil : values.reduce(0, +)
    }
    private var topProcess: MacProcess? {
        vm.processes.filter { $0.cpuPercent != nil }.max { ($0.cpuPercent ?? 0) < ($1.cpuPercent ?? 0) }
    }
    private var refreshKey: MacProcessesRefreshKey {
        MacProcessesRefreshKey(enabled: autoRefresh, interval: interval, pcID: vm.selectedPCID, online: vm.metrics.isOnline, demo: vm.isDemoMode)
    }

    /// "Updated 21:54:56", in the table's status bar.
    private var statusText: String {
        let total = vm.processes.count
        var parts = [trimmedQuery.isEmpty ? "\(total) app\(total == 1 ? "" : "s")" : "\(matching.count) of \(total)"]
        if let captured = vm.processesCapturedAt { parts.append("updated \(captured.formatted(date: .omitted, time: .standard))") }
        return parts.joined(separator: " · ")
    }
    private var refreshTitle: String { autoRefresh ? "Every \(interval) s" : "Paused" }

    private var endDialogTitle: String {
        if pendingEnd.count == 1, let process = pendingEnd.first { return "End \(process.name)?" }
        return "End \(pendingEnd.count) tasks?"
    }
    private var endButtonTitle: String { pendingEnd.count == 1 ? "End Task" : "End \(pendingEnd.count) Tasks" }
    private var endDialogMessage: String {
        let names = pendingEnd.map { "\($0.name) (PID \($0.pid))" }.joined(separator: ", ")
        return "Orbit will terminate \(names) on \(pcName). Any unsaved work in the application will be lost."
    }
    private var endHelpText: String {
        if vm.endingProcessID != nil { return "Waiting for the previous End Task to finish" }
        if selectedProcesses.isEmpty { return "Select a process to end it (⌘⌫)" }
        if !selectedProcesses.allSatisfy(\.canTerminate) { return "The selection includes a protected process that cannot be ended" }
        return "End the selected task (⌘⌫)"
    }

    private var emptyMessage: String {
        vm.isDemoMode ? "The simulated process list is empty." : "The PC did not report any running applications. Refresh to ask again."
    }
    private var emptyActionTitle: String? { vm.isDemoMode ? nil : "Refresh" }

    private var offlineTitle: String { vm.isWaking ? "Waking \(pcName)…" : "\(pcName) is offline" }
    private var offlineMessage: String {
        if canWake { return "Send a Wake-on-LAN packet to see what is running on the PC, or retry the connection from the Overview." }
        return "Connect to your PC to see its running applications. Orbit saves the MAC address for Wake-on-LAN after the first connection."
    }
    private var offlineActionTitle: String? {
        if vm.isWaking { return nil }
        return canWake ? "Power On" : "Retry"
    }

    // MARK: - Async helpers

    @MainActor
    private func runRefreshLoop() async {
        await vm.refreshProcesses()
        guard autoRefresh, !vm.isDemoMode else { return }
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(max(1, interval))) } catch { return }
            guard vm.metrics.isOnline else { return }
            await vm.refreshProcesses()
        }
    }

    @MainActor
    private func autoDismissActionStatus() async {
        guard vm.processActionStatus != nil else { return }
        do { try await Task.sleep(for: .seconds(8)) } catch { return }
        vm.processActionStatus = nil
    }

    // MARK: - Actions

    private func requestEnd(_ processes: [MacProcess]) {
        let targets = processes.filter(\.canTerminate)
        guard !targets.isEmpty, vm.endingProcessID == nil else { return }
        pendingEnd = targets
        showsEndDialog = true
    }

    private func confirmEnd() {
        let targets = pendingEnd
        pendingEnd = []
        showsEndDialog = false
        guard !targets.isEmpty else { return }
        Task {
            for process in targets { await vm.endProcess(process) }
        }
    }

    private func performOfflineAction() {
        if canWake {
            Task { await vm.wakePC() }
        } else {
            Task { await vm.refreshMetrics() }
        }
    }

    private func copy(_ text: String) {
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: - Process helpers

    private static func normalized(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasSuffix(".exe") { value.removeLast(4) }
        return value
    }

    private func isActiveGame(_ process: MacProcess) -> Bool {
        let name = Self.normalized(process.name)
        guard !name.isEmpty else { return false }
        let candidates = [vm.metrics.activeGame, vm.metrics.activeGameProcess].compactMap { $0 }.map(Self.normalized).filter { !$0.isEmpty }
        return candidates.contains(name)
    }

    private func glyph(for process: MacProcess) -> String {
        if isActiveGame(process) { return "gamecontroller.fill" }
        return process.canTerminate ? "app.fill" : "lock.shield.fill"
    }

    private static func memoryLabel(_ megabytes: Double?) -> String {
        guard let megabytes, megabytes.isFinite, megabytes >= 0 else { return "—" }
        if megabytes >= 1024 { return "\(MacFormat.decimal(megabytes / 1024, digits: 1)) GB" }
        return "\(Int(megabytes.rounded())) MB"
    }

    private func detailLine(_ process: MacProcess) -> String {
        var parts = ["PID \(process.pid)", process.status.capitalized]
        if let started = process.startedDate { parts.append("since \(started.formatted(date: .abbreviated, time: .shortened))") }
        if let engine = process.gpuEngine, !engine.isEmpty { parts.append("GPU \(engine)") }
        if let vram = process.vramMB, vram.isFinite, vram > 0 { parts.append("VRAM \(Self.memoryLabel(vram))") }
        if let shared = process.sharedGpuMemoryMB, shared.isFinite, shared > 0 { parts.append("shared \(Self.memoryLabel(shared))") }
        if !process.canTerminate { parts.append("protected") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: - Happy path layout

    private var content: some View {
        VStack(alignment: .leading, spacing: MacLayout.card) {
            controls
            notices
            summaryRow
            tableCard
        }
        .frame(maxWidth: MacLayout.contentWidth, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, MacLayout.gutter)
        .padding(.top, 12)
        .padding(.bottom, MacLayout.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            MacSearchField(prompt: "Search by name or PID", text: $query)
                .frame(maxWidth: 280)
            Spacer(minLength: 8)
            Menu {
                Picker("Refresh the list", selection: Binding(get: { autoRefresh ? interval : 0 }, set: { seconds in
                    if seconds == 0 { autoRefresh = false } else { interval = seconds; autoRefresh = true }
                })) {
                    ForEach(Self.intervals, id: \.self) { seconds in Text("Every \(seconds) seconds").tag(seconds) }
                    Text("Only when I ask").tag(0)
                }
                .pickerStyle(.inline)
            } label: {
                MacMenuLabel(refreshTitle)
            }
            .macCapsuleMenu()
            .help("How often the list refreshes while this page is open")
            .accessibilityLabel("Refresh the list")
            .accessibilityValue(refreshTitle)
            refreshButton
        }
    }

    private var refreshButton: some View {
        Button {
            Task { await vm.refreshProcesses() }
        } label: {
            if vm.isLoadingProcesses {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .buttonStyle(MacIconButtonStyle(size: 28))
        .disabled(vm.isLoadingProcesses)
        .keyboardShortcut("r", modifiers: [.command, .shift])
        .help("Refresh now (⇧⌘R)")
        .accessibilityLabel("Refresh now")
    }

    @ViewBuilder
    private var notices: some View {
        if let error = vm.processesError {
            dismissible(MacNotice(title: "Processes unavailable", message: error, icon: "exclamationmark.triangle.fill", tint: .orange)) {
                vm.processesError = nil
            }
        }
        if let status = vm.processActionStatus {
            dismissible(MacNotice(title: "End Task", message: status, icon: "checkmark.circle.fill", tint: theme.accent)) {
                vm.processActionStatus = nil
            }
        }
    }

    private func dismissible<Content: View>(_ notice: Content, dismiss: @escaping () -> Void) -> some View {
        notice.overlay(alignment: .topTrailing) {
            Button(action: dismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(MacIconButtonStyle(size: 22))
            .padding(8)
            .help("Dismiss")
            .accessibilityLabel("Dismiss notice")
        }
    }

    /// What the listed apps use together, and the busiest one.
    private var summaryRow: some View {
        MacBalancedGrid(minTileWidth: 170) {
            MacFactTile(title: "CPU", value: number(cpuTotal), unit: cpuTotal == nil ? nil : "%", caption: togetherText)
            MacFactTile(title: "Memory", value: memoryParts(memoryTotalMB).value, unit: memoryParts(memoryTotalMB).unit, caption: togetherText)
            MacFactTile(title: "Busiest", value: topProcess.map { Self.displayName($0.name) } ?? "—",
                        caption: topProcess.map { "\(MacFormat.percent($0.cpuPercent)) CPU · \(Self.memoryLabel($0.memoryMB))" } ?? "No CPU readings")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var togetherText: String { vm.processes.count == 1 ? "1 app" : "\(vm.processes.count) apps together" }

    private func number(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))" } ?? "—" }

    private func memoryParts(_ megabytes: Double?) -> (value: String, unit: String?) {
        guard let megabytes else { return ("—", nil) }
        return megabytes >= 1024 ? (MacFormat.decimal(megabytes / 1024, digits: 1), "GB") : ("\(Int(megabytes.rounded()))", "MB")
    }

    /// "NeonDrift.exe" → "NeonDrift".
    private static func displayName(_ name: String) -> String {
        name.lowercased().hasSuffix(".exe") ? String(name.dropLast(4)) : name
    }

    // MARK: - Table card

    private var tableCard: some View {
        VStack(spacing: 0) {
            tableBody.frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: Bool.self) { $0.size.width < 850 } action: { narrowTable = $0 }
            Rectangle().fill(palette.separator).frame(height: 1)
            selectionBar
        }
        .orbitCard()
        .clipShape(RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The bottom of the table: how many apps there are, or the selected one with what you can do to it.
    private var selectionBar: some View {
        HStack(spacing: 8) {
            if selectedProcesses.count == 1, let process = selectedProcesses.first {
                selectionSummary(process)
            } else if selectedProcesses.count > 1 {
                Text("\(selectedProcesses.count) selected").font(.orbitSubhead.weight(.medium)).foregroundStyle(palette.text1)
            } else {
                Text(statusText).font(.orbitSubhead.monospacedDigit()).foregroundStyle(palette.text2).lineLimit(1)
                if !vm.isDemoMode, let status = vm.processGpuStatus, !status.isEmpty {
                    Text("· \(status)").font(.orbitSubhead).foregroundStyle(palette.text2).lineLimit(1).truncationMode(.tail).help(status)
                }
            }
            Spacer(minLength: 8)
            if vm.endingProcessID != nil {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Ending…").font(.orbitSubhead).foregroundStyle(palette.text2)
                }
            }
            if !selectedProcesses.isEmpty {
                Button {
                    copy(selectedProcesses.map(\.name).joined(separator: "\n"))
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(MacIconButtonStyle(size: 28))
                .help("Copy the name")
                .accessibilityLabel("Copy the name")
                Button("End Task…", role: .destructive) { requestEnd(selectedProcesses) }
                    .buttonStyle(MacHoverButtonStyle())
                    .disabled(!canEndSelection)
                    .keyboardShortcut(.delete, modifiers: .command)
                    .help(endHelpText)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
    }

    private func selectionSummary(_ process: MacProcess) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(process.name)
                .font(.orbitSubhead.weight(.medium))
                .foregroundStyle(palette.text1)
                .lineLimit(1)
                .layoutPriority(1)
            Text(detailLine(process))
                .font(.orbitFootnote.monospacedDigit())
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                .truncationMode(.tail)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var tableBody: some View {
        if vm.isLoadingProcesses && vm.processes.isEmpty {
            loadingState
        } else if vm.processes.isEmpty {
            MacEmptyState(
                icon: "list.bullet.rectangle.portrait",
                title: "No processes reported",
                message: emptyMessage,
                tint: theme.accent,
                actionTitle: emptyActionTitle
            ) {
                Task { await vm.refreshProcesses() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if matching.isEmpty {
            VStack(spacing: 8) {
                Text("No processes match “\(query)”.")
                    .font(.orbitSubhead)
                    .foregroundStyle(palette.text2)
                Button("Clear Search") { query = "" }
                    .buttonStyle(MacHoverButtonStyle(tint: theme.accent))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(30)
        } else {
            processTable
        }
    }

    private var loadingState: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("Reading processes from \(pcName)…")
                .font(.orbitSubhead)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    private var processTable: some View {
        Table(filtered, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { process in
                nameCell(process)
            }
            .width(min: 140, ideal: narrowTable ? 180 : 280)
            TableColumn("PID", value: \.pid) { process in
                Text(verbatim: String(process.pid))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(palette.text2)
            }
            .width(min: 50, ideal: narrowTable ? 52 : 72, max: 96)
            TableColumn("CPU", value: \.cpuSortValue) { process in
                cpuCell(process)
            }
            .width(min: 116, ideal: narrowTable ? 122 : 150, max: 220)
            TableColumn("Memory", value: \.memorySortValue) { process in
                Text(Self.memoryLabel(process.memoryMB))
                    .font(.callout.monospacedDigit())
            }
            .width(min: 72, ideal: narrowTable ? 78 : 104, max: 150)
            TableColumn("GPU", value: \.gpuSortValue) { process in
                gpuCell(process)
            }
            .width(min: 84, ideal: narrowTable ? 90 : 130, max: 200)
        }
        .id(narrowTable)
        .tableStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: MacProcess.ID.self) { ids in
            contextMenuItems(for: ids)
        }
    }

    private func nameCell(_ process: MacProcess) -> some View {
        let ending = vm.endingProcessID == process.pid
        return HStack(spacing: 10) {
            if ending {
                ProgressView().controlSize(.small).frame(width: 22, height: 22)
            } else {
                OrbitAppIconView(store: vm.appIcons, iconID: process.iconID, size: 22) {
                    Image(systemName: glyph(for: process))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isActiveGame(process) ? palette.accent : palette.text2)
                        .frame(width: 22, height: 22)
                }
            }
            Text(process.name).font(.body.weight(.medium)).foregroundStyle(palette.text1).lineLimit(1)
            if ending {
                Text("Ending…").font(.orbitFootnote).foregroundStyle(palette.warning)
            } else if isActiveGame(process) {
                Text("Playing now").font(.orbitFootnote).foregroundStyle(palette.accentText)
            } else if !process.canTerminate {
                Text("Protected").font(.orbitFootnote).foregroundStyle(palette.text2)
            }
        }
        .padding(.vertical, 4)
        .opacity(ending ? 0.75 : 1)
    }

    private func cpuCell(_ process: MacProcess) -> some View {
        HStack(spacing: 10) {
            Text(MacFormat.percent(process.cpuPercent))
                .font(.callout.monospacedDigit())
                .foregroundStyle(palette.text1)
                .frame(width: 44, alignment: .trailing)
            MacBar(progress: process.cpuFraction ?? 0).frame(width: 64).opacity(process.cpuFraction == nil ? 0.4 : 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("CPU \(MacFormat.percent(process.cpuPercent))")
    }

    private func gpuCell(_ process: MacProcess) -> some View {
        HStack(spacing: 8) {
            Text(MacFormat.percent(process.gpuPercent)).font(.callout.monospacedDigit()).foregroundStyle(palette.text1)
            if let vram = process.vramMB, vram.isFinite, vram > 0 {
                Text(Self.memoryLabel(vram)).font(.orbitFootnote.monospacedDigit()).foregroundStyle(palette.text2)
            }
        }
    }

    @ViewBuilder
    private func contextMenuItems(for ids: Set<MacProcess.ID>) -> some View {
        let targets = vm.processes.filter { ids.contains($0.id) }
        if targets.isEmpty {
            Button("Refresh") { Task { await vm.refreshProcesses() } }
        } else {
            Button(targets.count == 1 ? "End Task…" : "End \(targets.count) Tasks…", role: .destructive) {
                requestEnd(targets)
            }
            .disabled(!targets.allSatisfy(\.canTerminate) || vm.endingProcessID != nil)
            Divider()
            Button(targets.count == 1 ? "Copy Name" : "Copy Names") {
                copy(targets.map(\.name).joined(separator: "\n"))
            }
            Button(targets.count == 1 ? "Copy PID" : "Copy PIDs") {
                copy(targets.map { String($0.pid) }.joined(separator: "\n"))
            }
            if targets.count == 1, let process = targets.first {
                Button("Copy Details") { copy("\(process.name) · \(detailLine(process))") }
            }
        }
    }

    // MARK: - Not paired / offline

    private var notPairedState: some View {
        MacEmptyState(
            icon: "list.bullet.rectangle.portrait",
            title: "Pair your PC",
            message: "The apps running on your Windows PC appear here. Import the PC you paired on iPhone, or pair with the 6-digit code shown on the PC.",
            tint: theme.accent,
            actionTitle: "Pair or import a PC"
        ) {
            vm.showSettings(.pcs)
        }
        .frame(maxWidth: .infinity)
        .orbitCard()
    }

    private var offlineState: some View {
        VStack(spacing: 6) {
            MacEmptyState(
                icon: "power",
                title: offlineTitle,
                message: vm.connectionError ?? offlineMessage,
                tint: .orange,
                actionTitle: offlineActionTitle
            ) {
                performOfflineAction()
            }
            if vm.isWaking {
                ProgressView().controlSize(.small).padding(.bottom, 20)
            }
        }
        .frame(maxWidth: .infinity)
        .orbitCard()
    }
}

// MARK: - Helpers

/// Identity of the auto-refresh loop; any change restarts the `.task`.
private struct MacProcessesRefreshKey: Hashable {
    var enabled: Bool
    var interval: Int
    var pcID: String
    var online: Bool
    var demo: Bool
}

/// Non-optional sort keys for the table (unreported readings sort last) and
/// small presentation helpers. File-private so other pages are unaffected.
fileprivate extension MacProcess {
    var cpuSortValue: Double { cpuPercent.flatMap { $0.isFinite ? $0 : nil } ?? -1 }
    var memorySortValue: Double { memoryMB.flatMap { $0.isFinite ? $0 : nil } ?? -1 }
    var gpuSortValue: Double { gpuPercent.flatMap { $0.isFinite ? $0 : nil } ?? -1 }
    var cpuFraction: Double? { cpuPercent.flatMap { $0.isFinite ? min(1, max(0, $0 / 100)) : nil } }
    /// Start time is reported as Unix seconds; placeholder values (such as demo rows) stay "—".
    var startedDate: Date? { createTime.isFinite && createTime > 946_684_800 ? Date(timeIntervalSince1970: createTime) : nil }
}
