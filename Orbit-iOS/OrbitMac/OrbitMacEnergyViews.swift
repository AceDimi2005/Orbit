import Charts
import SwiftUI

// Electricity cost and the monthly summary on the Mac: a compact "This Month" card in Sessions (which is
// already behind Orbit Pro) and a Monthly Summary sheet. Models, formatting and demo data are shared with
// the iPhone (`Shared/OrbitEnergy.swift`); the share picture too (`Shared/OrbitSummaryShareCard.swift`).

private struct MacEnergyCapabilities: Decodable {
    var features: [String]?
}

/// An error in plain words: the PC's own sentence, or what to check when it didn't answer. Nil for a
/// cancelled request (the card's task restarted): what's on screen stays.
private func macEnergyErrorText(_ error: Error, pcName: String) -> String? {
    if error is CancellationError { return nil }
    if let orbit = error as? OrbitError { return orbit.message }
    if let url = error as? URLError {
        switch url.code {
        case .cancelled: return nil
        case .timedOut, .cannotConnectToHost, .networkConnectionLost, .cannotFindHost, .notConnectedToInternet, .dnsLookupFailed:
            return "\(pcName) didn't answer. Check that it's awake, on the same network, and that Orbit PC Companion is running."
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .secureConnectionFailed:
            return "\(pcName)'s identity didn't match. Pair it again in My PCs."
        default: break
        }
    }
    if error is DecodingError { return "\(pcName) sent a reply Orbit doesn't understand. Update Orbit PC Companion and Orbit." }
    return error.localizedDescription
}

/// This month's estimate and summary for the selected PC.
@MainActor
final class MacThisMonthModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loading
        case ready
        case olderAgent
        case offline
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var energy: OrbitEnergyMonth?
    @Published private(set) var summary: OrbitMonthSummary?
    @Published private(set) var hasSummaryFeature = false
    @Published private(set) var hasEnergyFeature = false
    private var loadedKey: String?
    private var isLoading = false
    /// The PC's features for `loadedKey` (nil set: an agent older than `/api/capabilities`), read again
    /// after a few minutes or when the card's task restarts (a reconnect can bring a newer agent).
    private var features: (set: Set<String>?, checkedAt: Date)?
    private static let featuresMaxAge: TimeInterval = 300
    /// Failed reads in a row, for the retry backoff.
    private var failures = 0
    private var reloadRequested = false

    /// How long the card waits before reading the PC again.
    var retryDelay: Duration {
        switch phase {
        // The PC writes its energy ledger every minute; the month changes slowly.
        case .ready: return .seconds(120)
        // A newer agent comes with a reconnect, which restarts the card's task anyway.
        case .olderAgent: return .seconds(300)
        // 10, 20, 40, 80 s, then every two minutes.
        case .failed: return .seconds(min(120, 10 << min(4, max(0, failures - 1))))
        case .idle, .loading, .offline: return .seconds(10)
        }
    }

    /// Forgets the PC's features: the card's task restarted (another PC, or the PC came back online).
    func forgetFeatures() { features = nil }

    func load(_ vm: OrbitMacViewModel) async {
        let key = "\(vm.isDemoMode)|\(vm.selectedPCID)|\(vm.generation)"
        if key != loadedKey {
            loadedKey = key
            energy = nil
            summary = nil
            hasSummaryFeature = false
            hasEnergyFeature = false
            features = nil
            failures = 0
            phase = .idle
            isLoading = false
            reloadRequested = false
        }
        if vm.isDemoMode {
            // At the price entered in demo mode (see `OrbitEnergyDemoEdits`).
            energy = OrbitEnergyDemoEdits.energyMonth()
            summary = OrbitEnergyDemoEdits.summary()
            hasSummaryFeature = true
            hasEnergyFeature = true
            phase = .ready
            return
        }
        guard vm.currentPC != nil else { phase = .idle; return }
        guard vm.metrics.isOnline else {
            if energy == nil && summary == nil { phase = .offline }
            return
        }
        // A read already on its way reads once more when it's done (a price saved meanwhile shows at once).
        guard !isLoading else { reloadRequested = true; return }
        isLoading = true
        defer { if key == loadedKey { isLoading = false } }
        repeat {
            reloadRequested = false
            await read(vm, key: key)
        } while reloadRequested && key == loadedKey && !Task.isCancelled
    }

    private func read(_ vm: OrbitMacViewModel, key: String) async {
        if energy == nil && summary == nil { phase = .loading }
        do {
            let client = try vm.client()
            let known: Set<String>?
            if let cached = features, Date().timeIntervalSince(cached.checkedAt) < Self.featuresMaxAge {
                known = cached.set
            } else {
                do {
                    let reply: MacEnergyCapabilities = try await client.get("/api/capabilities")
                    known = Set(reply.features ?? [])
                } catch let error as OrbitError where error.statusCode == 404 {
                    known = nil
                }
                guard key == loadedKey, !Task.isCancelled else { return }
                features = (known, Date())
            }
            let hasEnergy = known?.contains(OrbitEnergyAPI.energyFeature) ?? false
            let hasSummary = known?.contains(OrbitEnergyAPI.summaryFeature) ?? false
            guard hasEnergy || hasSummary else { phase = .olderAgent; failures = 0; return }
            hasSummaryFeature = hasSummary
            hasEnergyFeature = hasEnergy
            async let energyReply = Self.fetch(OrbitEnergyMonth.self, from: client, OrbitEnergyAPI.energySummaryPath, when: hasEnergy)
            async let summaryReply = Self.fetch(OrbitMonthSummary.self, from: client, OrbitEnergyAPI.monthSummaryPath, when: hasSummary)
            let (newEnergy, newSummary) = try await (energyReply, summaryReply)
            guard key == loadedKey, !Task.isCancelled else { return }
            energy = newEnergy
            summary = newSummary
            failures = 0
            phase = .ready
        } catch {
            // Cancelled with the card's task (the PC went offline, another PC): the restarted task decides.
            guard key == loadedKey, !Task.isCancelled, let message = macEnergyErrorText(error, pcName: vm.selectedPCName) else { return }
            failures += 1
            if energy == nil && summary == nil { phase = .failed(message) }
        }
    }

    private nonisolated static func fetch<T: Decodable>(_ type: T.Type, from client: OrbitAPIClient, _ path: String, when enabled: Bool) async throws -> T? {
        guard enabled else { return nil }
        let value: T = try await client.get(path)
        return value
    }
}

// MARK: - Electricity page

/// Insights › Electricity: what the month cost with a bar per day, the figures behind it, and where the energy went
/// (by game and by part of the PC). All of it is the PC's own report (`GET /api/energy/summary`).
struct MacElectricityReport: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette
    @StateObject private var model = MacThisMonthModel()
    /// The price the editor opened with (kept while the page reads the PC again behind it).
    @State private var editingPrice: OrbitEnergyPrice?
    @State private var hoveredDate: Date?

    private var pcName: String { vm.selectedPCName }
    /// The PC's price, from this month's report (the same object as `GET /api/energy/price`).
    private var price: OrbitEnergyPrice? { model.energy?.price }
    private var canSetPrice: Bool { model.phase == .ready && model.hasEnergyFeature && price != nil && (vm.isDemoMode || vm.metrics.isOnline) }

    var body: some View {
        VStack(alignment: .leading, spacing: MacLayout.section) {
            if let energy = model.energy {
                VStack(alignment: .leading, spacing: MacLayout.card) {
                    monthPanel(energy)
                    facts(energy)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: MacLayout.section) {
                        games(energy).frame(minWidth: 340, maxWidth: .infinity)
                        if energy.breakdown != nil { parts(energy).frame(minWidth: 340, maxWidth: .infinity) }
                    }
                    VStack(alignment: .leading, spacing: MacLayout.section) {
                        games(energy)
                        if energy.breakdown != nil { parts(energy) }
                    }
                }
                Text("Estimated from the CPU and GPU power \(pcName) reports, plus the rest of the PC and the power supply's losses. Monitors, other devices and standby are not counted, so your bill is higher.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                emptyState
            }
        }
        .task(id: "\(vm.selectedPCID)|\(vm.metrics.isOnline)|\(vm.isDemoMode)") {
            // Another PC, or the PC came back (perhaps with a newer agent): read its features again.
            model.forgetFeatures()
            while !Task.isCancelled {
                await model.load(vm)
                do { try await Task.sleep(for: model.retryDelay) } catch { break }
            }
        }
        .sheet(isPresented: Binding(get: { editingPrice != nil }, set: { if !$0 { editingPrice = nil } })) {
            if let editingPrice {
                MacEnergyPriceSheet(price: editingPrice) {
                    // Costs follow the new price (a new currency re-prices the month), so read it again.
                    await model.load(vm)
                }
                .environmentObject(vm)
                .macAppearance()
            }
        }
    }

    // MARK: States without a report

    @ViewBuilder
    private var emptyState: some View {
        switch model.phase {
        case .idle, .loading:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Reading this month from \(pcName)…").font(.orbitSubhead).foregroundStyle(palette.text2)
            }
        case .olderAgent, .ready:
            OrbitEmptyState(icon: "bolt", title: "Update Orbit PC Companion", message: "A newer version on \(pcName) measures what the PC draws and what it costs.")
        case .offline:
            OrbitEmptyState(icon: "bolt", title: "\(pcName) is offline", message: "Connect to it to see what this month cost.")
        case .failed(let message):
            OrbitEmptyState(icon: "exclamationmark.triangle", title: "Couldn't read this month", message: message, actionTitle: "Try again") { Task { await model.load(vm) } }
        }
    }

    // MARK: The month

    private func cost(_ amount: Double?, kWh: Double, in energy: OrbitEnergyMonth) -> String? {
        guard amount != nil, energy.currency != nil else { return nil }
        return OrbitEnergyFormat.cost(amount, currency: energy.currency, kWh: kWh, pricePerKWh: energy.price?.pricePerKWh)
    }

    private func amount(_ kWh: Double, _ amount: Double?, in energy: OrbitEnergyMonth) -> String {
        [OrbitEnergyFormat.energy(kWh), cost(amount, kWh: kWh, in: energy)].compactMap { $0 }.joined(separator: " · ")
    }

    private func monthPanel(_ energy: OrbitEnergyMonth) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(energy.monthID?.title() ?? energy.month) · estimate")
                        .font(.orbitSubhead.weight(.medium))
                        .foregroundStyle(palette.text2)
                    Text(cost(energy.cost, kWh: energy.kWh, in: energy) ?? OrbitEnergyFormat.energy(energy.kWh))
                        .orbitNumberFont(.hero)
                        .foregroundStyle(palette.text1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                    Text(headline(energy))
                        .font(.orbitSubhead)
                        .foregroundStyle(palette.text2)
                }
                Spacer(minLength: 8)
                if canSetPrice {
                    Button(price?.hasPrice == true ? "Change price…" : "Set price…") { editingPrice = price }
                        .buttonStyle(MacHoverButtonStyle())
                        .help(price?.hasPrice == true ? "Change the electricity price Orbit uses for \(pcName)" : "Enter your electricity price to see what \(pcName) costs to run")
                }
            }
            chart(energy)
        }
        .padding(20)
        .orbitCard(radius: 20)
    }

    private func headline(_ energy: OrbitEnergyMonth) -> String {
        var parts: [String] = []
        if energy.cost != nil, energy.currency != nil { parts.append(OrbitEnergyFormat.energy(energy.kWh)) }
        if let hours = energy.trackedHours, hours > 0 { parts.append("\(OrbitEnergyFormat.hours(hours)) of use") }
        return parts.isEmpty ? "No use recorded yet" : parts.joined(separator: " · ")
    }

    private func chart(_ energy: OrbitEnergyMonth) -> some View {
        let hasCost = energy.cost != nil && energy.currency != nil
        let days = energy.days.compactMap { day in OrbitEnergyFormat.date(fromDay: day.day).map { (day: day, date: $0, value: hasCost ? day.cost ?? 0 : day.kWh) } }
        let hovered = hoveredDate.flatMap { date in days.last { $0.date <= date } }
        let first = days.first?.date ?? Date(), last = days.last?.date ?? Date()
        return Chart {
            ForEach(days, id: \.day.id) { item in
                BarMark(x: .value("Day", item.date, unit: .day), y: .value(hasCost ? "Cost" : "Energy", item.value), width: .ratio(0.62))
                    .foregroundStyle(palette.accent.opacity(hovered == nil || hovered?.day.id == item.day.id ? 1 : 0.35))
                    .cornerRadius(3)
                    .accessibilityLabel(OrbitEnergyFormat.longDay(item.day.day))
                    .accessibilityValue(amount(item.day.kWh, item.day.cost, in: energy))
            }
            if let hovered {
                RuleMark(x: .value("Selected day", hovered.date, unit: .day))
                    .foregroundStyle(.clear)
                    .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(OrbitEnergyFormat.longDay(hovered.day.day)).font(.orbitFootnote).foregroundStyle(palette.text2)
                            Text(amount(hovered.day.kWh, hovered.day.cost, in: energy)).font(.orbitSubheadStrong.monospacedDigit()).foregroundStyle(palette.text1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(palette.surface3, in: RoundedRectangle(cornerRadius: OrbitRadius.control, style: .continuous))
                    }
            }
        }
        // The whole month, so the 2nd's two bars are as wide as the 30th's thirty.
        .chartXScale(domain: energy.chartDomain() ?? first.addingTimeInterval(-43_200)...last.addingTimeInterval(43_200))
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(palette.text3)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(palette.separator)
                AxisValueLabel().foregroundStyle(palette.text3)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            guard let plot = proxy.plotFrame else { return }
                            hoveredDate = proxy.value(atX: point.x - geometry[plot].origin.x)
                        case .ended: hoveredDate = nil
                        }
                    }
            }
        }
        .frame(height: 190)
        .accessibilityLabel("Daily \(hasCost ? "cost" : "energy") for \(energy.monthID?.title() ?? energy.month)")
    }

    // MARK: Figures

    private func facts(_ energy: OrbitEnergyMonth) -> some View {
        MacBalancedGrid(minTileWidth: 180) {
            if let today = energy.today {
                MacFactTile(title: "Today", value: cost(today.cost, kWh: today.kWh, in: energy) ?? OrbitEnergyFormat.energy(today.kWh),
                            caption: cost(today.cost, kWh: today.kWh, in: energy) == nil ? nil : OrbitEnergyFormat.energy(today.kWh))
            }
            if let average = energy.averageDailyKWh, energy.days.count > 1 {
                MacFactTile(title: "Average day", value: OrbitEnergyFormat.energy(average), caption: "over \(energy.days.count) days")
            }
            if energy.gamingHours > 0 {
                MacFactTile(title: "Gaming", value: OrbitEnergyFormat.hours(energy.gamingHours),
                            caption: "\(energy.games.count) \(energy.games.count == 1 ? "game" : "games")")
            }
            if let price, let unit = price.pricePerKWh, let currency = price.currency {
                MacFactTile(title: "Price per kWh", value: OrbitEnergyFormat.unitPrice(unit, currency: currency),
                            caption: price.isOverride ? "Your own price" : "Published average")
            }
        }
    }

    // MARK: Where it went

    private func games(_ energy: OrbitEnergyMonth) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            OrbitSectionHeader("By game", topPadding: 0)
            OrbitListGroup {
                ForEach(energy.games.prefix(6)) { game in
                    MacShareRow(title: game.name, detail: OrbitEnergyFormat.hours(game.hours), value: amount(game.kWh, game.cost, in: energy),
                                share: energy.kWh > 0 ? game.kWh / energy.kWh : 0)
                }
                MacShareRow(title: "Everything else", detail: "Desktop, videos, idle", value: amount(energy.otherKWh, energy.otherCost, in: energy),
                            share: energy.kWh > 0 ? energy.otherKWh / energy.kWh : 0, isRest: true)
            }
        }
    }

    private func parts(_ energy: OrbitEnergyMonth) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            OrbitSectionHeader("By part", topPadding: 0)
            if let breakdown = energy.breakdown {
                let total = max(breakdown.total, 0.0001)
                OrbitListGroup {
                    MacShareRow(title: "Graphics", detail: "Measured", value: OrbitEnergyFormat.energy(breakdown.gpuKWh), share: breakdown.gpuKWh / total)
                    MacShareRow(title: "Processor", detail: "Measured", value: OrbitEnergyFormat.energy(breakdown.cpuKWh), share: breakdown.cpuKWh / total)
                    MacShareRow(title: "Rest of the PC", detail: "Estimated", value: OrbitEnergyFormat.energy(breakdown.baseKWh), share: breakdown.baseKWh / total, isRest: true)
                    MacShareRow(title: "Power supply losses", detail: "Estimated", value: OrbitEnergyFormat.energy(breakdown.lossKWh), share: breakdown.lossKWh / total, isRest: true)
                }
            }
        }
    }
}

// MARK: - Electricity price sheet

/// The Mac's "Change price": the person's own price per kWh and its currency, or back to the published
/// average (`PUT /api/energy/price`, the same body as the iPhone's editor). Demo mode keeps it in memory.
struct MacEnergyPriceSheet: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.dismiss) private var dismiss
    let price: OrbitEnergyPrice
    let onSaved: () async -> Void
    @State private var text: String
    @State private var currency: String
    @State private var error: String?
    @State private var isSaving = false
    @FocusState private var priceFocused: Bool

    init(price: OrbitEnergyPrice, onSaved: @escaping () async -> Void) {
        self.price = price
        self.onSaved = onSaved
        _text = State(initialValue: price.pricePerKWh.map { $0.formatted(.number.precision(.fractionLength(0...4)).grouping(.never)) } ?? "")
        let fallback = Locale.current.currency?.identifier ?? "EUR"
        _currency = State(initialValue: (price.currency ?? price.defaultPrice?.currency ?? fallback).uppercased())
    }

    private var pcName: String { vm.selectedPCName }
    private var parsedPrice: Double? { OrbitEnergyPriceChange.parse(text) }
    private var isValid: Bool { parsedPrice.map { OrbitEnergyPriceChange.isValid(price: $0, currency: currency) } ?? false }

    /// Suggestions first (the PC's currency, its country's, this Mac's), then every other offered currency.
    private var suggested: [String] {
        var codes: [String] = []
        for code in [price.currency, price.defaultPrice?.currency, Locale.current.currency?.identifier, "EUR", "USD", "GBP"] {
            if let code = code?.uppercased(), code.count == 3, OrbitEnergyPriceChange.offeredCurrencies.contains(code), !codes.contains(code) { codes.append(code) }
        }
        if !codes.contains(currency) { codes.insert(currency, at: 0) }
        return codes
    }

    private static let all: [String] = OrbitEnergyPriceChange.offeredCurrencies
        .sorted { OrbitEnergyFormat.currencyName($0) < OrbitEnergyFormat.currencyName($1) }

    /// What Save would store, written out with the currency, so a mistyped mark shows before it's saved.
    private var preview: (text: String, isProblem: Bool)? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard let value = parsedPrice else { return ("Enter the price as a number, for example 1.07.", true) }
        guard OrbitEnergyPriceChange.priceRange.contains(value) else {
            return ("Orbit accepts prices up to \(OrbitEnergyPriceChange.priceRange.upperBound.formatted(.number.precision(.fractionLength(0)))) per kWh.", true)
        }
        return ("Saves as \(OrbitEnergyFormat.unitPrice(value, currency: currency)) per kWh.", false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                MacIconBadge(systemName: "bolt.fill", tint: .yellow, size: 36, filled: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Electricity Price").font(.orbitTitle)
                    Text(vm.isDemoMode ? "Demo mode · sample PC" : pcName).font(.orbitFootnote).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if let current = OrbitEnergyFormat.pricePerKWh(price) {
                    Text("Now: \(current)").font(.orbitSubheadStrong)
                }
                Text(OrbitEnergyFormat.sourceExplanation(price))
                    .font(.orbitFootnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Your price per kWh").font(.orbitHeadline)
                HStack(spacing: 10) {
                    TextField("Price", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3.monospacedDigit())
                        .frame(width: 150)
                        .focused($priceFocused)
                        .onSubmit { if isValid, !isSaving { save() } }
                        .accessibilityLabel("Price per kilowatt hour")
                    Picker("Currency", selection: $currency) {
                        Section("Suggested") {
                            ForEach(suggested, id: \.self) { Text(OrbitEnergyFormat.currencyName($0)).tag($0) }
                        }
                        Section("All currencies") {
                            ForEach(Self.all.filter { !suggested.contains($0) }, id: \.self) { Text(OrbitEnergyFormat.currencyName($0)).tag($0) }
                        }
                    }
                    .labelsHidden()
                    .frame(width: 250)
                    .accessibilityLabel("Currency")
                    Text("per kWh").foregroundStyle(.secondary)
                }
                if let preview {
                    Text(preview.text)
                        .font(.orbitFootnote.weight(.semibold))
                        .foregroundStyle(preview.isProblem ? Color.orange : Color.secondary)
                }
                Text("Use the price on your electricity bill, with taxes and fees included. The new price counts from now on: days already recorded keep their price, unless you pick another currency, which shows the whole history at this price.")
                    .font(.orbitFootnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if price.isOverride, let detected = price.detectedPrice, let value = detected.pricePerKWh, let detectedCurrency = detected.currency {
                HStack(spacing: 10) {
                    Button {
                        save(.resetToDetected)
                    } label: {
                        Label("Use the Published Average", systemImage: "arrow.uturn.backward.circle")
                    }
                    .buttonStyle(MacHoverButtonStyle(tint: .green))
                    .disabled(isSaving)
                    Text("\(OrbitEnergyFormat.unitPrice(value, currency: detectedCurrency)) per kWh · \(detected.source ?? "Published average")")
                        .font(.orbitFootnote).foregroundStyle(.secondary)
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.orbitFootnote).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if isSaving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(MacHoverButtonStyle(tint: .white))
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(MacHoverButtonStyle(tint: .yellow, prominent: true))
                    .disabled(!isValid || isSaving)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(MacAmbientBackground(isOnline: true))
        .onAppear { priceFocused = true }
        .interactiveDismissDisabled(isSaving)
    }

    private func save() {
        guard let value = parsedPrice else { return }
        save(.set(value, currency: currency))
    }

    private func save(_ change: OrbitEnergyPriceChange) {
        isSaving = true
        error = nil
        Task {
            defer { isSaving = false }
            if vm.isDemoMode {
                OrbitEnergyDemoEdits.apply(change)
            } else {
                do {
                    let _: OrbitEnergyPrice = try await vm.client().send(OrbitEnergyAPI.pricePath, method: "PUT", body: change)
                } catch {
                    self.error = macEnergyErrorText(error, pcName: pcName) ?? "Not saved. Try again."
                    return
                }
            }
            await onSaved()
            dismiss()
        }
    }
}

// MARK: - Monthly Summary sheet

struct MacMonthlySummarySheet: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @Environment(\.orbitPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    let initial: OrbitMonthSummary?
    /// Shown as the Insights › Monthly summary page: no Done button, the page's own size.
    var embedded = false
    @State private var summary: OrbitMonthSummary?
    @State private var error: String?
    @State private var isLoading = false
    @State private var picture: OrbitSummaryPicture?
    @State private var loadedInitial = false

    private var months: [OrbitMonthID] { OrbitMonthID.pickerMonths(available: summary?.available ?? [], including: summary?.monthID) }

    var body: some View {
        Group {
            if embedded {
                MacPage {
                    VStack(alignment: .leading, spacing: MacLayout.card) {
                        if months.count > 1 || picture != nil { header }
                        content
                    }
                }
            } else {
                VStack(spacing: 0) {
                    header.padding(.horizontal, 22).padding(.vertical, 16)
                    ScrollView { content.padding(.horizontal, 22).padding(.bottom, 22).frame(maxWidth: .infinity, alignment: .topLeading) }
                }
                .frame(minWidth: 780, idealWidth: 880, minHeight: 600, idealHeight: 720)
            }
        }
        .background(MacAmbientBackground(isOnline: true))
        .task {
            guard !loadedInitial else { return }
            loadedInitial = true
            if let initial { summary = initial } else { await load(nil) }
            // Early in a month there's little to show: open the newest month with play instead.
            if let shown = summary, !shown.hasPlay, let current = shown.monthID,
               let previous = shown.available.compactMap(OrbitMonthID.init).filter({ $0 < current }).max() {
                await load(previous)
            }
        }
        // Only a small preview is drawn here; the full picture is drawn when the person picks where it goes.
        .task(id: pictureKey) {
            guard let summary, summary.hasPlay else { picture = nil; return }
            picture = OrbitSummaryPicture.make(summary, accent: theme.accent, secondary: theme.secondary)
        }
    }

    private var pictureKey: String { "\(summary?.month ?? "")|\(summary?.playSeconds ?? 0)|\(theme.rawValue)" }

    private var header: some View {
        HStack(spacing: 12) {
            if !embedded {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Monthly summary").font(.orbitTitle)
                    Text(vm.isDemoMode ? "Demo mode · sample months" : vm.selectedPCName).font(.orbitFootnote).foregroundStyle(.secondary)
                }
                Spacer()
                if isLoading { ProgressView().controlSize(.small) }
            }
            if months.count > 1 {
                Menu {
                    Picker("Month", selection: Binding(get: { summary?.monthID ?? months.first! }, set: { month in Task { await load(month) } })) {
                        ForEach(months) { Text($0.title()).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    MacMenuLabel((summary?.monthID ?? months.first!).title())
                }
                .macCapsuleMenu()
                .disabled(isLoading)
                .accessibilityLabel("Month")
            }
            if embedded {
                if isLoading { ProgressView().controlSize(.small) }
                Spacer(minLength: 8)
            }
            if let picture, let summary, summary.hasPlay {
                ShareLink(item: picture, preview: SharePreview("\(summary.monthID?.title() ?? summary.month) in games", image: picture.preview)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(MacHoverButtonStyle(tint: theme.accent))
                .help("Share a picture of this month")
            }
            if !embedded {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(MacHoverButtonStyle(tint: .white))
            }
        }
    }

    private func load(_ month: OrbitMonthID?) async {
        if vm.isDemoMode {
            summary = OrbitEnergyDemoEdits.summary(month)
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let reply: OrbitMonthSummary = try await vm.client().get(OrbitEnergyAPI.monthSummaryPath, query: OrbitEnergyAPI.monthQuery(month))
            summary = reply
            error = nil
        } catch {
            self.error = macEnergyErrorText(error, pcName: vm.selectedPCName)
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if let error {
            MacNotice(title: "Couldn't read the summary", message: error, icon: "exclamationmark.triangle.fill", tint: .orange)
                .padding(.bottom, 14)
        }
        if let summary {
            if summary.hasPlay {
                filled(summary)
            } else {
                MacEmptyState(icon: summary.available.isEmpty ? "calendar" : "gamecontroller",
                              title: summary.available.isEmpty ? "Your first summary is on its way" : "No games recorded in \(summary.monthID?.name() ?? "this month")",
                              message: summary.available.isEmpty
                                ? "Play a game while Orbit PC Companion runs on \(vm.selectedPCName). Orbit counts play time, frame rates and temperatures, and your month appears here."
                                // The month picker is in the header only when there is another month to pick.
                                : "Orbit PC Companion counts play time while a game runs." + (months.count > 1 ? " Pick another month above." : " Come back after a gaming session."),
                              tint: .orange)
                    .macGlass(tint: .orange)
            }
        } else if isLoading {
            ProgressView("Putting the month together…").frame(maxWidth: .infinity).padding(.vertical, 80)
        }
    }

    private func filled(_ summary: OrbitMonthSummary) -> some View {
        VStack(alignment: .leading, spacing: MacLayout.card) {
            hero(summary)
            HStack(alignment: .top, spacing: MacLayout.card) {
                if let top = summary.topGame { topGameCard(top, summary: summary) }
                recordsCard(summary)
            }
            .fixedSize(horizontal: false, vertical: true)
            gamesTable(summary)
            HStack(alignment: .top, spacing: MacLayout.card) {
                if summary.peakCPUTemp != nil || summary.peakGPUTemp != nil { temperaturesCard(summary) }
                if let energy = summary.energy, energy.kWh > 0 { energyCard(energy, summary: summary) }
                if let previous = summary.previous { versusCard(summary, previous: previous) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func card<Content: View>(_ title: String, icon: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.orbitSubhead.weight(.medium))
                .foregroundStyle(palette.text2)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .macGlass()
    }

    /// The month's play time large, the counts beside it, over the top game's colours.
    private func hero(_ summary: OrbitMonthSummary) -> some View {
        HStack(alignment: .bottom, spacing: 32) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Played in \(summary.monthID?.title() ?? summary.month)")
                    .font(.orbitSubhead.weight(.medium))
                    .foregroundStyle(palette.text2)
                Text(OrbitEnergyFormat.duration(summary.playSeconds))
                    .orbitNumberFont(.hero)
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel(OrbitEnergyFormat.spokenDuration(summary.playSeconds))
            }
            Spacer(minLength: 8)
            heroStat("\(summary.daysPlayed)", summary.daysPlayed == 1 ? "day" : "days")
            heroStat("\(summary.sessions)", summary.sessions == 1 ? "session" : "sessions")
            heroStat("\(summary.games.count)", summary.games.count == 1 ? "game" : "games")
        }
        .padding(24)
        .background {
            let hue = MacDemoCoverArt.hue(for: summary.topGame?.name ?? summary.month)
            ZStack {
                palette.surface1
                LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.45).opacity(0.55), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1))
    }

    private func heroStat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).orbitNumberFont(.stat).foregroundStyle(palette.text1).lineLimit(1)
            Text(label).font(.orbitSubhead).foregroundStyle(palette.text2)
        }
        .accessibilityElement(children: .combine)
    }

    /// A small number under its name.
    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.orbitFootnote).foregroundStyle(palette.text2)
            Text(value).orbitNumberFont(.inline).foregroundStyle(palette.text1).lineLimit(1)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private func topGameCard(_ top: OrbitMonthSummary.Game, summary: OrbitMonthSummary) -> some View {
        card("Top game", icon: "crown.fill", tint: .orange) {
            VStack(alignment: .leading, spacing: 2) {
                Text(top.name).font(.orbitTitle).foregroundStyle(palette.text1).lineLimit(2)
                Text("\(OrbitEnergyFormat.duration(top.playSeconds))\(summary.topGameShare.map { " · \(OrbitEnergyFormat.percent($0)) of your play time" } ?? "")")
                    .font(.orbitSubhead).foregroundStyle(palette.text2)
            }
            Spacer(minLength: 0)
            HStack(spacing: 24) {
                fact("Days", "\(top.daysPlayed)")
                if top.averageFPS != nil { fact("Average", OrbitEnergyFormat.fps(top.averageFPS)) }
                if top.peakGPUTemp != nil { fact("GPU peak", OrbitEnergyFormat.temperature(top.peakGPUTemp)) }
            }
        }
    }

    private func recordsCard(_ summary: OrbitMonthSummary) -> some View {
        card("Records", icon: "trophy.fill", tint: .mint) {
            if let longest = summary.longestSession {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Longest session").font(.orbitFootnote).foregroundStyle(palette.text2)
                    Text(OrbitEnergyFormat.duration(longest.seconds)).orbitNumberFont(.inline).foregroundStyle(palette.text1)
                    Text("\(longest.name) · \(OrbitEnergyFormat.longDay(longest.date))").font(.orbitFootnote).foregroundStyle(.secondary)
                }
            }
            if let busiest = summary.busiestDay {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Busiest day").font(.orbitFootnote).foregroundStyle(palette.text2)
                    Text(OrbitEnergyFormat.longDay(busiest.day)).orbitNumberFont(.inline).foregroundStyle(palette.text1)
                    Text("\(OrbitEnergyFormat.duration(busiest.playSeconds)) of play").font(.orbitFootnote).foregroundStyle(.secondary)
                }
            }
            if summary.longestSession == nil && summary.busiestDay == nil {
                Text("No session lasted a minute yet.").font(.orbitFootnote).foregroundStyle(.secondary)
            }
        }
    }

    private func gamesTable(_ summary: OrbitMonthSummary) -> some View {
        let hasCost = summary.energy?.currency != nil && summary.games.contains { $0.cost != nil }
        return card("Every game", icon: "list.number", tint: .pink) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                GridRow {
                    // The name takes the free space, so the numbers end at the card's right edge.
                    Text("Game").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Play time").gridColumnAlignment(.trailing)
                    Text("Days").gridColumnAlignment(.trailing)
                    Text("Avg FPS").gridColumnAlignment(.trailing)
                    Text("GPU peak").gridColumnAlignment(.trailing)
                    Text("Energy").gridColumnAlignment(.trailing)
                    if hasCost { Text("Cost").gridColumnAlignment(.trailing) }
                }
                .font(.orbitFootnote.weight(.semibold))
                .foregroundStyle(.secondary)
                Rectangle().fill(palette.separator).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                ForEach(summary.games) { game in
                    GridRow {
                        Text(game.name).fontWeight(.medium).foregroundStyle(palette.text1).lineLimit(1)
                        Text(OrbitEnergyFormat.duration(game.playSeconds))
                        Text("\(game.daysPlayed)")
                        Text(game.averageFPS.map { "\(Int($0.rounded()))" } ?? "—")
                        Text(OrbitEnergyFormat.temperature(game.peakGPUTemp))
                        Text(OrbitEnergyFormat.energy(game.kWh))
                        if hasCost { Text(OrbitEnergyFormat.cost(game.cost, currency: summary.energy?.currency, kWh: game.kWh, pricePerKWh: summary.averagePricePerKWh)) }
                    }
                    .font(.body.monospacedDigit())
                    .foregroundStyle(palette.text2)
                }
            }
        }
    }

    private func temperaturesCard(_ summary: OrbitMonthSummary) -> some View {
        card("Temperatures", icon: "thermometer.medium", tint: .red) {
            HStack(spacing: 24) {
                if summary.peakCPUTemp != nil { fact("CPU peak", OrbitEnergyFormat.temperature(summary.peakCPUTemp)) }
                if summary.peakGPUTemp != nil { fact("GPU peak", OrbitEnergyFormat.temperature(summary.peakGPUTemp)) }
            }
            if let hottest = summary.hottestGame, let peak = hottest.peakGPUTemp {
                Text("\(hottest.name) pushed the GPU the hardest, up to \(OrbitEnergyFormat.temperature(peak)).")
                    .font(.orbitFootnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func energyCard(_ energy: OrbitMonthSummary.Energy, summary: OrbitMonthSummary) -> some View {
        card("Energy (estimate)", icon: "bolt.fill", tint: .yellow) {
            Text(OrbitEnergyFormat.energy(energy.kWh)).orbitNumberFont(.stat).foregroundStyle(palette.text1)
            if energy.cost != nil, energy.currency != nil {
                Text("\(OrbitEnergyFormat.approximateCost(energy.cost, currency: energy.currency, kWh: energy.kWh, pricePerKWh: summary.averagePricePerKWh)) of electricity")
                    .font(.orbitFootnote).foregroundStyle(.secondary)
            }
            if let gaming = energy.gamingKWh, energy.kWh > 0 {
                Text("\(OrbitEnergyFormat.energy(gaming)) while gaming (\(OrbitEnergyFormat.percent(min(1, gaming / energy.kWh))))")
                    .font(.orbitFootnote).foregroundStyle(.secondary)
            }
        }
    }

    private func versusCard(_ summary: OrbitMonthSummary, previous: OrbitMonthSummary.Previous) -> some View {
        let name = OrbitMonthID(previous.month)?.name() ?? "last month"
        return card("Versus \(name)", icon: "arrow.left.arrow.right", tint: .purple) {
            if let headline = summary.versusHeadline(previousName: name) {
                Text(headline).font(.orbitHeadline).fixedSize(horizontal: false, vertical: true)
            }
            Text("\(OrbitEnergyFormat.duration(previous.playSeconds)) of play in \(name)").font(.orbitFootnote).foregroundStyle(.secondary)
            if let change = summary.energyChange {
                Text("Energy: \(change.percentText())").font(.orbitFootnote).foregroundStyle(.secondary)
            }
        }
    }
}
