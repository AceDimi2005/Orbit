import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

/// Sessions: start and stop telemetry recordings on the PC Companion and chart
/// the captured samples (frame rate, loads, temperatures, power, memory, network).
@MainActor
struct MacSessionsView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @Environment(\.orbitPalette) private var palette
    @State private var selectedID: String?
    @State private var newSessionName = ""
    @State private var pendingDelete: MacHistorySession?
    @State private var detail: MacHistoryDetail?
    @State private var detailError: String?
    @State private var isLoadingDetail = false
    @State private var loadToken = UUID()
    @State private var selectedMetric: MacHistoryMetric = .fps
    @State private var hoveredDate: Date?
    @State private var exportMessage: String?

    // MARK: Derived state

    private var canRecord: Bool { vm.metrics.isOnline && !vm.isDemoMode && !vm.isHistoryActing }
    private var activeSession: MacHistorySession? { vm.historyList?.activeSession }

    /// Newest first; the active recording is included even if the list omits it.
    private var sortedSessions: [MacHistorySession] {
        guard let list = vm.historyList else { return [] }
        var all = list.sessions
        if let active = list.activeSession, !all.contains(where: { $0.id == active.id }) { all.append(active) }
        return all.sorted { $0.startedAt > $1.startedAt }
    }
    private var selectedSession: MacHistorySession? {
        guard let selectedID else { return nil }
        return sortedSessions.first { $0.id == selectedID }
    }
    /// Pinned to `String` so `confirmationDialog` resolves its `StringProtocol` overload instead of
    /// inferring the literal as `LocalizedStringKey`.
    private var deleteDialogTitle: String {
        pendingDelete.map { "Delete “\($0.name)”?" } ?? "Delete recording?"
    }

    // MARK: Body

    var body: some View {
        Group {
            if vm.currentPC == nil && !vm.isDemoMode {
                MacPage { unpairedState }
            } else {
                pageLayout
            }
        }
        .task {
            await vm.refreshHistory()
            selectNewestIfNeeded()
        }
        .onChange(of: vm.selectedPCID) { _, _ in
            selectedID = nil
            detail = nil
            detailError = nil
            Task {
                await vm.refreshHistory()
                selectNewestIfNeeded()
            }
        }
        .onChange(of: vm.metrics.isOnline) { _, online in
            guard online else { return }
            Task {
                await vm.refreshHistory()
                selectNewestIfNeeded()
                // The detail could not load while offline; fetch it now that the PC is reachable again.
                if let selectedID, detail?.session.id != selectedID { await loadSelectedDetail() }
            }
        }
        .onChange(of: sortedSessions.map(\.id)) { _, ids in
            if let current = selectedID, !ids.contains(current) { selectedID = nil }
            selectNewestIfNeeded()
        }
        .task(id: vm.historyList?.activeSession?.id) { await pollWhileRecording() }
        .task(id: selectedID) { await loadSelectedDetail() }
        .confirmationDialog(
            deleteDialogTitle,
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            if let session = pendingDelete {
                Button("Delete Recording", role: .destructive) {
                    pendingDelete = nil
                    if selectedID == session.id {
                        selectedID = nil
                        detail = nil
                        detailError = nil
                    }
                    Task { await vm.deleteSession(session) }
                }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("The recorded samples are removed from the PC. This cannot be undone.")
        }
    }

    private var pageLayout: some View {
        VStack(alignment: .leading, spacing: MacLayout.gutter) {
            recordingCard
            if let error = vm.historyError {
                MacNotice(title: "Session history problem", message: error, icon: "exclamationmark.triangle.fill", tint: .orange)
            }
            content
        }
        .frame(maxWidth: MacLayout.contentWidth, alignment: .leading)
        .padding(.horizontal, MacLayout.gutter)
        .padding(.top, 12)
        .padding(.bottom, MacLayout.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: States

    private var unpairedState: some View {
        MacEmptyState(
            icon: "desktopcomputer",
            title: "Pair your PC",
            message: "Recordings are captured and stored by the PC Companion. Pair a PC, or import the one from your iPhone, to record and browse sessions.",
            tint: theme.accent,
            actionTitle: "Pair or import a PC",
            action: { vm.showSettings(.pcs) }
        )
        .padding(.top, 40)
    }

    @ViewBuilder
    private var content: some View {
        if vm.historyList != nil {
            if sortedSessions.isEmpty {
                stateCard {
                    MacEmptyState(
                        icon: "record.circle",
                        title: "No recordings yet",
                        message: "Start one while gaming to capture FPS and temperatures.",
                        tint: theme.accent,
                        actionTitle: canRecord ? "Start recording" : nil,
                        action: { startRecording() }
                    )
                }
            } else {
                splitView
            }
        } else if vm.isDemoMode {
            stateCard {
                MacEmptyState(
                    icon: "record.circle",
                    title: "Recordings need a paired PC",
                    message: "Demo mode simulates live telemetry only. Pair a PC to record sessions and chart FPS, loads, temperatures and power over time.",
                    tint: .orange,
                    actionTitle: "Pair a PC",
                    action: { vm.setDemoMode(false); vm.showSettings(.pcs) }
                )
            }
        } else if vm.isLoadingHistory {
            stateCard { loadingView }
        } else if !vm.metrics.isOnline {
            stateCard {
                MacEmptyState(
                    icon: "wifi.slash",
                    title: "\(vm.currentPC?.name ?? "Your PC") is offline",
                    message: "Recordings are stored on the PC. Power it on to browse past sessions or start a new one.",
                    tint: .orange,
                    actionTitle: vm.isWaking ? "Waking…" : "Power On",
                    action: { Task { await vm.wakePC() } }
                )
            }
        } else if vm.historyError != nil {
            stateCard {
                MacEmptyState(
                    icon: "exclamationmark.triangle",
                    title: "Could not load recordings",
                    message: "Check that the PC Companion is up to date, then try again.",
                    tint: .orange,
                    actionTitle: "Try again",
                    action: { Task { await vm.refreshHistory() } }
                )
            }
        } else {
            stateCard { loadingView }
        }
    }

    private func stateCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity)
            .orbitCard()
    }

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Loading recordings…").font(.orbitSubhead).foregroundStyle(.secondary)
        }
        .padding(.vertical, 44)
        .frame(maxWidth: .infinity)
    }

    // MARK: Recording strip

    private var recordHint: String {
        if vm.isDemoMode { return "Pair your PC to record." }
        if !vm.metrics.isOnline { return "Connect to your PC to record." }
        return "Frame rate, loads, temperatures, power, memory and network, until you stop."
    }

    /// One strip at the top: start a recording, or the one that's running with its clock.
    private var recordingCard: some View {
        HStack(spacing: 16) {
            if let active = activeSession { activeRecordingContent(active) } else { idleRecordingContent }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(minHeight: 64)
        .orbitCard()
    }

    private func activeRecordingContent(_ active: MacHistorySession) -> some View {
        Group {
            Circle().fill(palette.danger).frame(width: 10, height: 10).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(active.name.isEmpty ? "Recording" : active.name).font(.orbitHeadline).foregroundStyle(palette.text1).lineLimit(1)
                Text(activeDetail(active)).font(.orbitFootnote.monospacedDigit()).foregroundStyle(palette.text2).lineLimit(1)
            }
            Spacer(minLength: 8)
            TimelineView(.periodic(from: Date(), by: 1)) { context in
                OrbitValueText(Self.elapsed(from: active.startedDate, to: context.date), style: .stat)
            }
            .accessibilityLabel("Elapsed")
            if vm.isHistoryActing { ProgressView().controlSize(.small) }
            Button("Stop") { Task { await vm.stopRecording() } }
                .buttonStyle(MacHoverButtonStyle(prominent: true))
                .disabled(!canRecord)
                .keyboardShortcut("r", modifiers: [.command, .option])
                .help("Stop recording (⌥⌘R)")
        }
    }

    private func activeDetail(_ active: MacHistorySession) -> String {
        var parts = ["Recording since \(active.startedDate.formatted(date: .omitted, time: .shortened))"]
        if active.sampleCount > 0 { parts.append("\(active.sampleCount) readings") }
        if let process = active.gameProcess, !process.isEmpty { parts.append(process) }
        return parts.joined(separator: " · ")
    }

    private var idleRecordingContent: some View {
        Group {
            VStack(alignment: .leading, spacing: 2) {
                Text("Record a session").font(.orbitHeadline).foregroundStyle(palette.text1)
                Text(recordHint).font(.orbitFootnote).foregroundStyle(palette.text2).lineLimit(2)
            }
            Spacer(minLength: 8)
            TextField("Name (optional)", text: $newSessionName)
                .textFieldStyle(.plain)
                .font(.body)
                .padding(.horizontal, 10)
                .frame(width: 200, height: 28)
                .background(palette.surface3, in: RoundedRectangle(cornerRadius: OrbitRadius.control, style: .continuous))
                .onSubmit { startRecording() }
                .disabled(!canRecord)
                .opacity(canRecord ? 1 : OrbitMotion.disabledOpacity)
                .accessibilityLabel("Session name")
            if vm.isHistoryActing { ProgressView().controlSize(.small) }
            Button("Record") { startRecording() }
                .buttonStyle(MacHoverButtonStyle(prominent: true))
                .disabled(!canRecord)
                .keyboardShortcut("r", modifiers: [.command, .option])
                .help("Start recording (⌥⌘R)")
        }
    }

    // MARK: Split view

    private var splitView: some View {
        HStack(alignment: .top, spacing: MacLayout.gutter) {
            sessionsColumn.frame(width: 220)
            detailColumn
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var sessionsColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(sortedSessions.count) recording\(sortedSessions.count == 1 ? "" : "s")")
                    .font(.orbitFootnote.weight(.semibold))
                    .foregroundStyle(palette.text2)
                Spacer(minLength: 0)
                if vm.isLoadingHistory {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        Task { await vm.refreshHistory() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(MacIconButtonStyle(size: 24))
                    .disabled(!vm.metrics.isOnline)
                    .help("Refresh recordings")
                    .accessibilityLabel("Refresh recordings")
                }
            }
            .padding(.leading, 10)
            .frame(minHeight: 28)
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 2) {
                    ForEach(sortedSessions) { session in
                        Button {
                            selectedID = session.id
                        } label: {
                            MacSessionsRow(session: session, isSelected: session.id == selectedID)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Delete…", role: .destructive) { pendingDelete = session }
                                .disabled(!canRecord)
                        }
                        .accessibilityLabel("\(session.name), \(session.statusLabel), \(session.durationLabel)")
                        .accessibilityAddTraits(session.id == selectedID ? .isSelected : [])
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var detailColumn: some View {
        if let session = selectedSession {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    detailHeader(session)
                    if let detailError {
                        MacNotice(title: "Could not load the readings", message: detailError, icon: "exclamationmark.triangle.fill", tint: .orange)
                    }
                    if let detail {
                        if detail.samples.isEmpty {
                            MacEmptyState(
                                icon: "waveform.path.ecg",
                                title: "No readings yet",
                                message: detail.session.isRecording ? "The chart appears as soon as the first readings arrive." : "This recording ended before anything was captured.",
                                tint: theme.accent
                            )
                            .frame(maxWidth: .infinity)
                            .orbitCard()
                        } else {
                            chartCard(detail)
                            metricTiles(detail)
                        }
                    } else if isLoadingDetail {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Loading the readings…").font(.orbitSubhead).foregroundStyle(palette.text2)
                        }
                        .padding(.vertical, 30)
                        .frame(maxWidth: .infinity)
                    }
                    if let exportMessage {
                        Text(exportMessage).font(.orbitFootnote).foregroundStyle(palette.text2).textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            MacEmptyState(
                icon: "chart.xyaxis.line",
                title: "Select a recording",
                message: "Pick one on the left to see its frame rate, loads, temperatures, power, memory and network over time.",
                tint: theme.accent
            )
            .frame(maxWidth: .infinity)
            .orbitCard()
        }
    }

    // MARK: Detail

    private func detailHeader(_ selected: MacHistorySession) -> some View {
        let session = detail?.session.id == selected.id ? (detail?.session ?? selected) : selected
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name.isEmpty ? "Untitled session" : session.name)
                    .font(.orbitTitle)
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                Text(detailLine(session))
                    .font(.orbitSubhead.monospacedDigit())
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            detailActions(session)
        }
    }

    /// "20 Dec 2026 at 21:14 · 1h 24m · NeonDrift.exe · a reading every 2 s", with the status when it isn't a normal end.
    private func detailLine(_ session: MacHistorySession) -> String {
        var parts = [session.startedDate.formatted(.dateTime.day().month().year().hour().minute())]
        if session.durationSeconds > 0 { parts.append(session.durationLabel) }
        if session.isRecording || session.status == "interrupted" { parts.append(session.statusLabel) }
        if let process = session.gameProcess, !process.isEmpty { parts.append(process) }
        if let detail, detail.session.id == session.id, detail.sampleIntervalSeconds > 0 {
            parts.append("every \(Self.intervalLabel(detail.sampleIntervalSeconds))")
        }
        return parts.joined(separator: " · ")
    }

    private static func intervalLabel(_ seconds: Double) -> String {
        let digits = seconds < 10 && seconds.rounded() != seconds ? 1 : 0
        return "\(MacFormat.decimal(seconds, digits: digits)) s"
    }

    private func detailActions(_ session: MacHistorySession) -> some View {
        HStack(spacing: 8) {
            if isLoadingDetail {
                ProgressView().controlSize(.small).frame(width: 28, height: 28)
            } else {
                Button {
                    Task { await loadSelectedDetail() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(MacIconButtonStyle(size: 28))
                .disabled(!vm.metrics.isOnline)
                .help("Reload the readings")
                .accessibilityLabel("Reload the readings")
            }
            Button(role: .destructive) {
                pendingDelete = session
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(MacIconButtonStyle(size: 28))
            .disabled(!canRecord)
            .keyboardShortcut(.delete, modifiers: .command)
            .help("Delete recording… (⌘⌫)")
            .accessibilityLabel("Delete recording")
            Button("Export CSV…") { exportCSV() }
                .buttonStyle(MacHoverButtonStyle())
                .disabled(detail == nil || detail?.samples.isEmpty == true)
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .help("Export every reading (⇧⌘E)")
        }
    }

    /// One tile per reading with its average; the chosen one is on the chart.
    private func metricTiles(_ detail: MacHistoryDetail) -> some View {
        MacBalancedGrid(minTileWidth: 128, spacing: 10) {
            ForEach(MacHistoryMetric.allCases) { metric in
                MacSessionsMetricTile(metric: metric, average: average(metric, in: detail), isSelected: metric == selectedMetric) {
                    selectedMetric = metric
                    hoveredDate = nil
                }
            }
        }
    }

    /// The PC's own average over every reading; else the average of the plotted ones.
    private func average(_ metric: MacHistoryMetric, in detail: MacHistoryDetail) -> Double? {
        if let value = detail.session.statistics[metric.rawValue]?.average { return value }
        return MacSessionsStats(values: detail.samples.compactMap { $0.value(for: metric) }).average
    }

    private func chartCard(_ detail: MacHistoryDetail) -> some View {
        let points = chartPoints(for: detail)
        let hovered = hoveredPoint(in: points)
        let stats = MacSessionsStats(values: points.map(\.value))
        let reported = detail.session.statistics[selectedMetric.rawValue]
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedMetric.title).font(.orbitSubhead.weight(.medium)).foregroundStyle(palette.text2)
                    OrbitValueText(selectedMetric.number(hovered?.value ?? reported?.average ?? stats.average),
                                   unit: selectedMetric.displayUnit, style: .stat)
                    Text(hovered.map { "at \($0.date.formatted(date: .omitted, time: .standard))" } ?? "Average")
                        .font(.orbitFootnote.monospacedDigit())
                        .foregroundStyle(palette.text2)
                }
                Spacer(minLength: 8)
                if !points.isEmpty {
                    fact("Lowest", "\(selectedMetric.number(stats.minimum)) \(selectedMetric.displayUnit)")
                    fact("Highest", "\(selectedMetric.number(reported?.peak ?? stats.maximum)) \(selectedMetric.displayUnit)")
                    fact("Readings", "\(reported?.count ?? stats.count)")
                }
            }
            if points.isEmpty {
                MacEmptyState(
                    icon: "waveform.path.ecg",
                    title: "No \(selectedMetric.title.lowercasedFirst) readings",
                    message: "The PC didn't report this sensor during the recording. Pick another one below.",
                    tint: theme.accent
                )
                .frame(maxWidth: .infinity)
            } else {
                chart(points, hovered: hovered)
            }
        }
        .padding(18)
        .orbitCard()
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(title).font(.orbitFootnote).foregroundStyle(palette.text2)
            Text(value).font(.orbitSubheadStrong.monospacedDigit()).foregroundStyle(palette.text1)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private func chart(_ points: [MacSessionsChartPoint], hovered: MacSessionsChartPoint?) -> some View {
        let metric = selectedMetric
        let areaFill = LinearGradient(colors: [palette.accent.opacity(0.22), palette.accent.opacity(0)], startPoint: .top, endPoint: .bottom)
        let strokeStyle = StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
        let domain = metric.chartDomain(points.map(\.value))
        return Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Time", point.date), yStart: .value("Floor", domain.lowerBound), yEnd: .value(metric.title, point.value), series: .value("Segment", point.segment))
                    .foregroundStyle(areaFill)
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", point.date), y: .value(metric.title, point.value), series: .value("Segment", point.segment))
                    .foregroundStyle(palette.accent)
                    .lineStyle(strokeStyle)
                    .interpolationMethod(.monotone)
            }
            if let hovered {
                RuleMark(x: .value("Hovered time", hovered.date))
                    .foregroundStyle(palette.text3)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Hovered time", hovered.date), y: .value(metric.title, hovered.value))
                    .foregroundStyle(palette.accent)
                    .symbolSize(60)
            }
        }
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(palette.text2)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(palette.separator)
                AxisValueLabel().foregroundStyle(palette.text2)
            }
        }
        .chartYScale(domain: domain)
        .chartOverlay { proxy in hoverOverlay(proxy: proxy) }
        .frame(height: 240)
        .accessibilityLabel("\(metric.title) over time in \(metric.displayUnit)")
    }

    private func hoverOverlay(proxy: ChartProxy) -> some View {
        GeometryReader { geometry in
            let plotRect: CGRect = proxy.plotFrame.map { geometry[$0] } ?? CGRect(origin: .zero, size: geometry.size)
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let location) = phase, plotRect.contains(location) {
                        hoveredDate = proxy.value(atX: location.x - plotRect.minX, as: Date.self)
                    } else {
                        hoveredDate = nil
                    }
                }
        }
    }

    // MARK: Data helpers

    private func chartPoints(for detail: MacHistoryDetail) -> [MacSessionsChartPoint] {
        var points: [MacSessionsChartPoint] = []
        points.reserveCapacity(detail.samples.count)
        var lineSegment = 0
        var previousSource: Int?
        var gap = false
        for (index, sample) in detail.samples.enumerated() {
            guard let value = sample.value(for: selectedMetric), value.isFinite else {
                gap = true
                continue
            }
            let source = sample.metricSegments?[selectedMetric.rawValue] ?? sample.segment
            if gap || previousSource != source { lineSegment += 1 }
            points.append(MacSessionsChartPoint(id: index, date: Date(timeIntervalSince1970: sample.timestamp), value: value, segment: lineSegment))
            previousSource = source
            gap = false
        }
        return points
    }

    private func hoveredPoint(in points: [MacSessionsChartPoint]) -> MacSessionsChartPoint? {
        guard let hoveredDate, !points.isEmpty else { return nil }
        return points.min { abs($0.date.timeIntervalSince(hoveredDate)) < abs($1.date.timeIntervalSince(hoveredDate)) }
    }

    private static func elapsed(from start: Date, to now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(start)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0 ? String(format: "%ld:%02ld:%02ld", hours, minutes, seconds) : String(format: "%02ld:%02ld", minutes, seconds)
    }

    // MARK: Actions

    private func selectNewestIfNeeded() {
        if selectedID == nil, let first = sortedSessions.first { selectedID = first.id }
    }

    private func startRecording() {
        guard canRecord else { return }
        let trimmed = newSessionName.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            await vm.startRecording(name: trimmed.isEmpty ? nil : trimmed)
            if let active = vm.historyList?.activeSession {
                newSessionName = ""
                selectedID = active.id
            }
        }
    }

    private func loadSelectedDetail(showsSpinner: Bool = true) async {
        if showsSpinner {
            // Silent refreshes (recording poll) keep the hover reading and the last export note in place.
            hoveredDate = nil
            exportMessage = nil
        }
        guard let session = selectedSession else {
            detail = nil
            detailError = nil
            return
        }
        if detail?.session.id != session.id { detail = nil }
        #if DEBUG
        if macShowsSamples { detail = MacSnapshot.sampleDetail(session); return }
        #endif
        guard !vm.isDemoMode else {
            detailError = "Demo mode has no recordings. Pair a PC to record sessions."
            return
        }
        guard vm.metrics.isOnline else {
            detailError = "Connect to \(vm.currentPC?.name ?? "your PC") to load the samples for this recording."
            return
        }
        let token = UUID()
        loadToken = token
        if showsSpinner { isLoadingDetail = true }
        detailError = nil
        // Whichever load is the latest clears the spinner, so a silent refresh that supersedes a
        // spinner load (recording just ended) cannot leave `isLoadingDetail` stuck at true.
        defer { if loadToken == token { isLoadingDetail = false } }
        do {
            let loaded = try await vm.loadSessionDetail(session)
            guard loadToken == token, !Task.isCancelled else { return }
            detail = loaded
        } catch {
            guard loadToken == token, !Task.isCancelled else { return }
            detailError = (error as? OrbitError)?.message ?? error.localizedDescription
        }
    }

    private func pollWhileRecording() async {
        guard vm.historyList?.activeSession != nil else {
            // A recording just ended: a loaded detail still says "recording", so refresh it once for the final status and stats.
            if detail?.session.isRecording == true, selectedSession != nil { await loadSelectedDetail(showsSpinner: false) }
            return
        }
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard !Task.isCancelled, vm.metrics.isOnline, !vm.isDemoMode else { continue }
            await vm.refreshHistory()
            if !Task.isCancelled, !isLoadingDetail, selectedSession?.isRecording == true {
                await loadSelectedDetail(showsSpinner: false)
            }
        }
    }

    // MARK: CSV export

    private func exportCSV() {
        guard let detail, !detail.samples.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.title = "Export Recording"
        panel.prompt = "Export"
        panel.nameFieldStringValue = Self.exportFileName(for: detail.session)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.csv(for: detail).write(to: url, atomically: true, encoding: .utf8)
            exportMessage = "Exported \(detail.samples.count) samples to \(url.lastPathComponent)"
        } catch {
            exportMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    private static func exportFileName(for session: MacHistorySession) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let base = session.name.components(separatedBy: forbidden).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        let stamp = formatter.string(from: session.startedDate)
        return "\(base.isEmpty ? "Orbit session" : base) \(stamp).csv"
    }

    /// One row per sample: timestamp, ISO time, segment, telemetry flag, then every metric column.
    private static func csv(for detail: MacHistoryDetail) -> String {
        let iso = ISO8601DateFormatter()
        let metrics = MacHistoryMetric.allCases
        var lines: [String] = []
        lines.reserveCapacity(detail.samples.count + 1)
        lines.append((["timestamp", "time_iso8601", "segment", "telemetry_available"] + metrics.map(\.rawValue)).joined(separator: ","))
        for sample in detail.samples {
            var fields: [String] = [
                String(sample.timestamp),
                iso.string(from: Date(timeIntervalSince1970: sample.timestamp)),
                String(sample.segment),
                sample.telemetryAvailable ? "1" : "0"
            ]
            for metric in metrics {
                if let value = sample.value(for: metric), value.isFinite {
                    fields.append(String(value))
                } else {
                    fields.append("")
                }
            }
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - Rows & chart helpers

private struct MacSessionsRow: View {
    let session: MacHistorySession
    let isSelected: Bool
    @State private var hovered = false
    @Environment(\.orbitPalette) private var palette

    private var detail: String {
        let started = session.startedDate.formatted(.dateTime.day().month().hour().minute())
        if session.isRecording { return "Recording · \(started)" }
        return session.durationSeconds > 0 ? "\(started) · \(session.durationLabel)" : started
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(session.name.isEmpty ? "Untitled session" : session.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(palette.text1)
                        .lineLimit(1)
                    if session.isRecording {
                        Circle().fill(palette.danger).frame(width: 7, height: 7)
                    } else if session.status == "interrupted" {
                        Image(systemName: "exclamationmark.circle").font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.warning)
                            .help("The recording was interrupted")
                    }
                }
                Text(detail).font(.orbitFootnote.monospacedDigit()).foregroundStyle(palette.text2).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(isSelected ? palette.surface3 : (hovered ? palette.surface2 : Color.clear), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovered = $0 }
    }
}

/// A reading of the recording with its average. Choosing it puts it on the chart.
private struct MacSessionsMetricTile: View {
    let metric: MacHistoryMetric
    let average: Double?
    let isSelected: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(metric.title).font(.orbitFootnote).foregroundStyle(palette.text2).lineLimit(1)
                OrbitValueText(metric.number(average), unit: average == nil ? nil : metric.displayUnit, style: .inline,
                               color: average == nil ? palette.text3 : nil)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(isSelected || hovered ? palette.surface2 : palette.surface1, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isSelected ? palette.accent : Color.clear, lineWidth: 1.5) }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(OrbitPlainPressStyle())
        .onHover { hovered = $0 }
        .help("Show \(metric.title.lowercasedFirst) on the chart")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct MacSessionsChartPoint: Identifiable {
    let id: Int
    let date: Date
    let value: Double
    let segment: Int
}

private struct MacSessionsStats {
    let minimum: Double?
    let average: Double?
    let maximum: Double?
    let count: Int

    init(values: [Double]) {
        let finite = values.filter { $0.isFinite }
        count = finite.count
        minimum = finite.min()
        maximum = finite.max()
        average = finite.isEmpty ? nil : finite.reduce(0, +) / Double(finite.count)
    }
}

private extension MacHistoryMetric {
    var displayUnit: String { self == .fps ? "fps" : unit }

    /// The value without its unit: "98", "61.4", "0.42".
    func number(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        switch self {
        case .fps, .cpuUsage, .gpuUsage, .cpuTemp, .gpuTemp, .cpuPowerWatts, .gpuPowerWatts: return "\(Int(value.rounded()))"
        case .ramUsedGB, .vramUsedGB: return MacFormat.decimal(value, digits: 1)
        case .networkDownloadMBps, .networkUploadMBps: return MacFormat.decimal(value, digits: value < 10 ? 2 : 0)
        }
    }

    /// Loads always run from 0 to 100; everything else from a little under its lowest reading, or from zero when it's close.
    func chartDomain(_ values: [Double]) -> ClosedRange<Double> {
        if self == .cpuUsage || self == .gpuUsage { return 0...100 }
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let room = max((high - low) * 0.15, high * 0.05, 0.1)
        let floor = low - room
        return (floor < high * 0.3 ? 0 : floor)...(high + room)
    }
}

private extension String {
    /// "Frame rate" → "frame rate", but "CPU load" stays.
    var lowercasedFirst: String {
        guard let first, dropFirst().first?.isLowercase == true else { return self }
        return first.lowercased() + dropFirst()
    }
}
