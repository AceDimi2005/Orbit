import SwiftUI

// PC › Insights › Summary (and a tapped first-day / weekly digest): Day / Week / Month with time on, gaming, top
// games, energy, temperatures, alerts and a timeline. Day and Week are free; Month and the electricity cost are
// Orbit Pro, shown to free users as a blurred preview with the unlock button.

// MARK: - Model

@MainActor
final class OrbitRangeSummaryModel: ObservableObject {
    enum Phase: Equatable {
        case idle, loading, ready, olderAgent, unreachable
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var summary: OrbitRangeSummary?
    @Published private(set) var pcName = ""
    private var link: OrbitPCLink?
    private var isDemo = false
    private var generation = 0
    private var configuredFor: String?

    func configure(_ vm: OrbitViewModel, pcID: String?) {
        let key = "\(vm.isDemoMode)|\(pcID ?? vm.selectedPCID)|\(vm.connectionID)"
        guard key != configuredFor else { return }
        configuredFor = key
        generation += 1
        summary = nil
        phase = .idle
        isDemo = vm.isDemoMode
        if isDemo {
            link = nil
            pcName = vm.metrics.hostname
        } else if let pcID, pcID != vm.selectedPCID {
            link = OrbitPCLink.link(for: pcID)
            pcName = link?.name ?? vm.savedPCs.first { $0.id == pcID }?.name ?? OrbitPushStore.pcName(for: pcID) ?? ""
        } else {
            link = OrbitPCLink.current(vm)
            pcName = vm.selectedPCName
        }
    }

    func load(range: OrbitSummaryRange, anchor: Date) async {
        if isDemo {
            summary = OrbitSummaryDemo.summary(range: range, anchor: anchor)
            phase = .ready
            return
        }
        guard let link else { phase = .unreachable; return }
        generation += 1
        let version = generation
        if summary == nil { phase = .loading }
        do {
            let features = try await OrbitFeatureStore.shared.features(for: link)
            guard version == generation else { return }
            guard features.has(OrbitSummaryAPI.feature) else { phase = .olderAgent; return }
            let reply: OrbitRangeSummary = try await link.client.get(OrbitSummaryAPI.path,
                                                                    query: OrbitSummaryAPI.query(range: range, date: anchor))
            guard version == generation else { return }
            summary = reply
            phase = .ready
        } catch {
            guard version == generation else { return }
            phase = .failed(OrbitPlainError.describe(error))
        }
    }
}

// MARK: - Sheet (from a digest)

struct SummaryDashboardSheet: View {
    @ObservedObject var vm: OrbitViewModel
    let request: OrbitDigestRequest
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SummaryDashboardView(vm: vm, pcID: request.pcID, initialRange: request.range, initialDate: request.date)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                }
        }
        .orbitAppearance()
    }
}

// MARK: - Page

struct SummaryDashboardView: View {
    @ObservedObject var vm: OrbitViewModel
    var pcID: String? = nil
    @StateObject private var model = OrbitRangeSummaryModel()
    @ObservedObject private var pro = OrbitProStore.shared
    @State private var range: OrbitSummaryRange
    @State private var anchor: Date
    @State private var showsPaywall = false
    @Environment(\.orbitPalette) private var palette
    @Environment(\.scenePhase) private var scenePhase

    init(vm: OrbitViewModel, pcID: String? = nil, initialRange: OrbitSummaryRange = .day, initialDate: Date? = nil) {
        self.vm = vm
        self.pcID = pcID
        _range = State(initialValue: initialRange)
        _anchor = State(initialValue: initialDate ?? Date())
    }

    private var isLocked: Bool { range.isPro && !pro.isProUnlocked }

    /// A locked month shows Demo Mode's sample month behind the blur, never the PC's real numbers.
    private var shown: OrbitRangeSummary? {
        isLocked ? OrbitSummaryDemo.summary(range: .month, anchor: anchor) : model.summary
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OrbitSpacing.xl) {
                rangePicker
                periodHeader
                content
            }
            .padding(.horizontal, OrbitSpacing.m)
            .padding(.bottom, OrbitSpacing.xxxl)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .orbitCanvas()
        .navigationTitle("Summary")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(range.rawValue)|\(OrbitSummaryAPI.dayText(anchor))|\(vm.connectionID)|\(vm.isDemoMode)|\(pro.isProUnlocked)") {
            model.configure(vm, pcID: pcID)
            guard !isLocked else { return }
            await model.load(range: range, anchor: anchor)
            // Today's numbers still grow: read them again every minute while the page is open.
            while !Task.isCancelled, model.summary?.isCurrent == true {
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
                if scenePhase == .active { await model.load(range: range, anchor: anchor) }
            }
        }
        .sheet(isPresented: $showsPaywall) { OrbitProPaywallView() }
    }

    // MARK: Header

    private var rangePicker: some View {
        Picker("Period", selection: $range) {
            ForEach(OrbitSummaryRange.allCases) { item in
                // A segmented picker drops images: the lock is spelled out.
                Text(item.isPro && !pro.isProUnlocked ? "\(item.title) · Pro" : item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .padding(.top, OrbitSpacing.s)
        .onChange(of: range) { _, _ in OrbitHaptics.selection() }
    }

    private var periodHeader: some View {
        HStack(spacing: OrbitSpacing.s) {
            Button { move(-1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(OrbitIconButtonStyle())
                .accessibilityLabel("Previous \(range.title.lowercased())")
            VStack(spacing: 2) {
                Text(periodTitle)
                    .font(.orbitHeadline)
                    .foregroundStyle(palette.text1)
                if !model.pcName.isEmpty {
                    Text(model.pcName)
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                }
            }
            .frame(maxWidth: .infinity)
            Button { move(1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(OrbitIconButtonStyle())
                .disabled(isAtPresent)
                .opacity(isAtPresent ? OrbitMotion.disabledOpacity : 1)
                .accessibilityLabel("Next \(range.title.lowercased())")
        }
    }

    private var isAtPresent: Bool {
        let (_, last) = OrbitSummaryDemo.period(range, anchor: anchor)
        return last >= Calendar.current.startOfDay(for: Date())
    }

    private func move(_ step: Int) {
        let component: Calendar.Component = range == .day ? .day : range == .week ? .weekOfYear : .month
        if let date = Calendar.current.date(byAdding: component, value: step, to: anchor) {
            OrbitHaptics.selection()
            anchor = min(date, Date())
        }
    }

    private var periodTitle: String {
        let calendar = Calendar.current
        let (first, last) = OrbitSummaryDemo.period(range, anchor: anchor)
        switch range {
        case .day:
            if calendar.isDateInToday(first) { return "Today" }
            if calendar.isDateInYesterday(first) { return "Yesterday" }
            return first.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .week:
            // The PC's weeks run Monday to Sunday whatever the locale's first weekday, so compare days, not weeks.
            let today = calendar.startOfDay(for: Date())
            if calendar.startOfDay(for: first) <= today, today <= calendar.startOfDay(for: last) {
                return "This week"
            }
            return "\(first.formatted(.dateTime.day().month(.abbreviated))) – \(last.formatted(.dateTime.day().month(.abbreviated)))"
        case .month:
            return first.formatted(.dateTime.month(.wide).year())
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if isLocked {
            lockedMonth
        } else {
            switch model.phase {
            case .olderAgent:
                OrbitEmptyState(icon: "arrow.down.circle", title: "Update Orbit PC Companion",
                                message: "The Summary needs a newer PC Companion on \(model.pcName). Update it from Settings, then come back.")
            case .unreachable:
                OrbitEmptyState(icon: "lock.trianglebadge.exclamationmark", title: "Can't reach this PC",
                                message: "Pair it again in My PCs to see its summary.")
            case .failed(let message) where model.summary == nil:
                OrbitEmptyState(icon: "exclamationmark.triangle", title: "Couldn't read the summary", message: message)
            case .idle, .loading where model.summary == nil:
                ProgressView().frame(maxWidth: .infinity, minHeight: 240)
            default:
                if let summary = model.summary {
                    if summary.hasData {
                        dashboard(summary, locked: false)
                    } else {
                        OrbitEmptyState(icon: "moon.zzz", title: "Nothing recorded",
                                        message: "Orbit PC Companion wasn't running on \(model.pcName) during this \(range.title.lowercased()).")
                    }
                }
            }
        }
    }

    private var lockedMonth: some View {
        ZStack {
            if let shown {
                VStack(alignment: .leading, spacing: OrbitSpacing.xl) { dashboard(shown, locked: true) }
                    .blur(radius: 10)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            VStack(spacing: OrbitSpacing.s) {
                Image(systemName: "lock.fill").font(.system(size: 34, weight: .light)).foregroundStyle(palette.text2)
                Text("Monthly Summary").font(.orbitSection).foregroundStyle(palette.text1)
                Text("Your whole month at a glance: time on, every game, temperatures, alerts and what the electricity cost.")
                    .font(.orbitSubhead).foregroundStyle(palette.text2).multilineTextAlignment(.center)
                Button { showsPaywall = true } label: { Label("Unlock with Orbit Pro", systemImage: "crown.fill") }
                    .buttonStyle(OrbitPrimaryButtonStyle())
            }
            .padding(OrbitSpacing.xl)
            .orbitCard()
            .padding(.top, 80)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private func dashboard(_ summary: OrbitRangeSummary, locked: Bool) -> some View {
        rings(summary)
        timelineCard(summary)
        if !summary.games.isEmpty { gamesCard(summary) }
        temperaturesCard(summary)
        energyCard(summary, previewOnly: locked)
        alertsCard(summary)
    }

    // MARK: Rings

    private func rings(_ summary: OrbitRangeSummary) -> some View {
        let elapsed = summary.elapsedSeconds()
        let onFraction = Double(summary.timeOnSeconds) / elapsed
        let gamingFraction = summary.timeOnSeconds > 0 ? Double(summary.gamingSeconds) / Double(summary.timeOnSeconds) : nil
        let peakGPU = summary.temperatures.gpu.peak ?? summary.temperatures.cpu.peak
        return OrbitRingCluster(items: [
            OrbitRingItem(id: "on", value: Self.hours(summary.timeOnSeconds), unit: "h", label: "Time on",
                          caption: comparison(summary.timeOnSeconds, summary.previous?.timeOnSeconds), progress: onFraction, tint: palette.accent),
            OrbitRingItem(id: "gaming", value: Self.hours(summary.gamingSeconds), unit: "h", label: "Gaming",
                          caption: gamingFraction.map { "\(Int(($0 * 100).rounded())) % of time on" }, progress: gamingFraction, tint: palette.accent),
            OrbitRingItem(id: "temp", value: peakGPU.map { "\(Int($0.rounded()))" } ?? "–", unit: peakGPU == nil ? nil : "°",
                          label: summary.temperatures.gpu.peak != nil ? "Peak GPU" : "Peak CPU",
                          caption: summary.sessions > 0 ? "\(summary.sessions) session\(summary.sessions == 1 ? "" : "s")" : nil,
                          progress: peakGPU.map { $0 / 100 })
        ])
        .padding(.vertical, OrbitSpacing.s)
    }

    private func comparison(_ value: Int, _ previous: Int?) -> String? {
        guard let previous, previous > 0 || value > 0 else { return nil }
        let delta = value - previous
        let word = range == .day ? "yesterday" : range == .week ? "last week" : "last month"
        if abs(delta) < 300 { return "Same as \(word)" }
        // Short enough for a ring caption: minutes under an hour, else hours with one decimal.
        let amount = abs(delta) < 3600 ? "\(abs(delta) / 60) min" : String(format: "%.1f h", Double(abs(delta)) / 3600)
        return (delta > 0 ? "+" : "−") + amount + " vs \(word)"
    }

    // MARK: Timeline

    private func timelineCard(_ summary: OrbitRangeSummary) -> some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.item) {
            OrbitSectionHeader(range == .day ? "Timeline" : "Day by day", topPadding: 0)
            VStack(alignment: .leading, spacing: OrbitSpacing.s) {
                if range == .day {
                    DayTimeline(spans: summary.timeline, day: OrbitEventFeed.parseDay(summary.start) ?? Date())
                        .frame(height: 44)
                    HStack {
                        ForEach(["0", "6", "12", "18", "24"], id: \.self) { hour in
                            Text(hour).font(.orbitCaption2.monospacedDigit()).foregroundStyle(palette.text3)
                            if hour != "24" { Spacer() }
                        }
                    }
                } else {
                    DayBars(days: summary.days).frame(height: 120)
                }
                HStack(spacing: OrbitSpacing.m) {
                    legend(palette.accent.opacity(palette.isDark ? 0.30 : 0.22), "PC on")
                    legend(palette.accent, "Gaming")
                }
            }
            .padding(OrbitSpacing.cardPadding)
            .orbitCard()
        }
    }

    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 12, height: 12)
            Text(title).font(.orbitCaption).foregroundStyle(palette.text2)
        }
    }

    // MARK: Games

    private func gamesCard(_ summary: OrbitRangeSummary) -> some View {
        let top = Array(summary.games.prefix(5))
        let longest = Double(top.first?.playSeconds ?? 1)
        return VStack(alignment: .leading, spacing: OrbitSpacing.item) {
            OrbitSectionHeader("Top games", topPadding: 0)
            VStack(spacing: OrbitSpacing.m) {
                ForEach(top) { game in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(game.name).font(.orbitSubheadStrong).foregroundStyle(palette.text1).lineLimit(1)
                            Spacer()
                            Text(Self.duration(game.playSeconds)).font(.orbitSubhead.monospacedDigit()).foregroundStyle(palette.text2)
                        }
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Capsule().fill(palette.track)
                                Capsule().fill(palette.accent)
                                    .frame(width: max(6, geometry.size.width * Double(game.playSeconds) / max(1, longest)))
                            }
                        }
                        .frame(height: 6)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(OrbitSpacing.cardPadding)
            .orbitCard()
        }
    }

    // MARK: Temperatures

    private func temperaturesCard(_ summary: OrbitRangeSummary) -> some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.item) {
            OrbitSectionHeader("Temperatures", topPadding: 0)
            OrbitListGroup {
                temperatureRow("CPU", summary.temperatures.cpu, icon: "cpu")
                OrbitListDivider()
                temperatureRow("GPU", summary.temperatures.gpu, icon: "rectangle.3.group")
            }
        }
    }

    private func temperatureRow(_ title: String, _ reading: OrbitRangeSummary.Temperature, icon: String) -> some View {
        OrbitListRow(title, systemImage: icon, subtitle: reading.average.map { "Average \(Int($0.rounded())) °C" },
                     value: reading.peak.map { "Peak \(Int($0.rounded())) °C" } ?? "No readings", numericValue: true, showsChevron: false)
    }

    // MARK: Energy (Orbit Pro)

    private func energyCard(_ summary: OrbitRangeSummary, previewOnly: Bool) -> some View {
        let locked = !pro.isProUnlocked && !previewOnly
        let energy = locked ? OrbitSummaryDemo.summary(range: range, anchor: anchor).energy : summary.energy
        return VStack(alignment: .leading, spacing: OrbitSpacing.item) {
            OrbitSectionHeader("Electricity", topPadding: 0) {
                if locked { OrbitBadge(text: "PRO", isPro: true) }
            }
            HStack(alignment: .firstTextBaseline) {
                OrbitValueText(String(format: "%.1f", energy.kWh), unit: "kWh", style: .stat)
                Spacer()
                if let cost = energy.cost, let currency = energy.currency {
                    OrbitValueText(OrbitEnergyFormat.money(cost, currency: currency), style: .stat)
                } else {
                    Text("Set a price in Electricity").font(.orbitFootnote).foregroundStyle(palette.text2)
                }
            }
            .padding(OrbitSpacing.cardPadding)
            .blur(radius: locked ? 8 : 0)
            .overlay {
                if locked {
                    Button { showsPaywall = true } label: { Label("Unlock Electricity Cost", systemImage: "lock.fill") }
                        .buttonStyle(OrbitSecondaryButtonStyle(size: .compact))
                }
            }
            .orbitCard()
            Text("An estimate from the PC's power sensors and your electricity price.")
                .font(.orbitFootnote).foregroundStyle(palette.text3)
        }
    }

    // MARK: Alerts

    private func alertsCard(_ summary: OrbitRangeSummary) -> some View {
        OrbitListGroup {
            Button {
                OrbitNotificationRouter.shared.showsNotifications = true
            } label: {
                OrbitListRow("Alerts", systemImage: "bell.badge",
                             subtitle: summary.alerts == 0 ? "No heat, disk or crash alerts" : "Heat, disk space, crashes and failed downloads",
                             value: "\(summary.alerts)", numericValue: true)
            }
            .buttonStyle(OrbitRowButtonStyle())
        }
    }

    // MARK: Formatting

    static func hours(_ seconds: Int) -> String {
        let hours = Double(seconds) / 3600
        return hours < 10 ? String(format: "%.1f", hours) : "\(Int(hours.rounded()))"
    }

    static func duration(_ seconds: Int) -> String {
        let minutes = Int((Double(seconds) / 60).rounded())
        let (h, m) = (minutes / 60, minutes % 60)
        if h > 0 && m > 0 { return "\(h) h \(m) min" }
        return h > 0 ? "\(h) h" : "\(m) min"
    }
}

// MARK: - Charts

/// One day as a 24-hour bar: "on" spans in the faint accent, game spans in the accent on top.
private struct DayTimeline: View {
    let spans: [OrbitRangeSummary.Span]
    let day: Date
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8).fill(palette.surface3)
                ForEach(spans.filter { $0.kind == "on" }) { span in bar(span, width: width, color: palette.accent.opacity(palette.isDark ? 0.30 : 0.22), inset: 0) }
                ForEach(spans.filter { $0.kind == "game" }) { span in bar(span, width: width, color: palette.accent, inset: 10) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private func bar(_ span: OrbitRangeSummary.Span, width: CGFloat, color: Color, inset: CGFloat) -> some View {
        // The day's real length (23 or 25 hours on daylight-saving days), and spans clipped to it.
        let dayStart = Calendar.current.startOfDay(for: day)
        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        let length = dayEnd.timeIntervalSince(dayStart)
        if width > 0, let rawStart = span.startDate, let rawEnd = span.endDate {
            let start = max(rawStart, dayStart), end = min(rawEnd, dayEnd)
            if end > start {
                let x = min(width - 3, CGFloat(start.timeIntervalSince(dayStart) / length) * width)
                let w = min(width - x, max(3, CGFloat(end.timeIntervalSince(start) / length) * width))
                RoundedRectangle(cornerRadius: 4).fill(color)
                    .frame(width: w)
                    .padding(.vertical, inset)
                    .offset(x: x)
            }
        }
    }

    private var accessibilityText: String {
        let games = spans.filter { $0.kind == "game" }.compactMap { span -> String? in
            guard let start = span.startDate else { return nil }
            return "\(span.name ?? "A game") from \(start.formatted(date: .omitted, time: .shortened))"
        }
        return games.isEmpty ? "No games this day" : games.joined(separator: ", ")
    }
}

/// One bar per day: time on (faint) with the gaming part in the accent.
private struct DayBars: View {
    let days: [OrbitRangeSummary.Day]
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        let peak = Double(max(3600, days.map(\.onSeconds).max() ?? 0))
        HStack(alignment: .bottom, spacing: days.count > 10 ? 2 : 8) {
            ForEach(days) { day in
                VStack(spacing: 4) {
                    GeometryReader { geometry in
                        let height = geometry.size.height
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 3).fill(palette.accent.opacity(palette.isDark ? 0.30 : 0.22))
                                    .frame(height: max(2, height * Double(day.onSeconds) / peak))
                                RoundedRectangle(cornerRadius: 3).fill(palette.accent)
                                    .frame(height: day.gamingSeconds > 0 ? max(2, height * Double(day.gamingSeconds) / peak) : 0)
                            }
                        }
                    }
                    if days.count <= 7 {
                        Text(label(day.day)).font(.orbitCaption2).foregroundStyle(palette.text3)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(label(day.day))
                .accessibilityValue("On \(SummaryDashboardView.duration(day.onSeconds)), gaming \(SummaryDashboardView.duration(day.gamingSeconds))")
            }
        }
    }

    private func label(_ text: String) -> String {
        guard let date = OrbitEventFeed.parseDay(text) else { return text }
        return days.count <= 7 ? date.formatted(.dateTime.weekday(.narrow)) : date.formatted(.dateTime.day())
    }
}
