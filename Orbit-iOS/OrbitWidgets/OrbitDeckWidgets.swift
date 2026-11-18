import AppIntents
import SwiftUI
import WidgetKit

// The Buttons widget (small: 4 buttons, medium: 8) and the Buttons control for Control Center.
// Both draw the deck Orbit cached for the PC; a tap runs `RunDeckButtonFromWidgetIntent` in the
// background, which checks the PC's current copy of the button first. Buttons that need a confirmation
// (sleep, restart, shut down, "Ask before running") open Orbit, which asks; buttons beyond the free six
// open the Orbit Pro sheet for free users.

struct OrbitDeckWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Buttons"
    static var description = IntentDescription("Choose the PC whose buttons the widget shows.")

    @Parameter(title: "PC")
    var pc: OrbitDeckPCEntity?

    init() {}
}

private struct OrbitDeckEntry: TimelineEntry {
    enum State { case ready, noPC, noButtons }

    var date: Date
    var state: State
    var pcID: String?
    var pcName: String
    var buttons: [OrbitDeckButtonEntity] = []
    var isPro = false
    var feedback: String?
    var feedbackIsSuccess = true
    var isPreview = false

    static func sample(date: Date = Date()) -> OrbitDeckEntry {
        let buttons = OrbitDeckSamples.demoDeck.buttons.enumerated().map {
            OrbitDeckButtonEntity(button: $0.element, index: $0.offset, pcID: "", pcName: "Your PC")
        }
        return OrbitDeckEntry(date: date, state: .ready, pcID: nil, pcName: "Gaming PC", buttons: buttons, isPro: true, isPreview: true)
    }
}

private struct OrbitDeckProvider: AppIntentTimelineProvider {
    typealias Intent = OrbitDeckWidgetIntent
    typealias Entry = OrbitDeckEntry

    func placeholder(in context: Context) -> Entry { .sample() }

    func snapshot(for configuration: Intent, in context: Context) async -> Entry {
        let entry = load(configuration)
        if context.isPreview && entry.state != .ready { return .sample() }
        return entry
    }

    func timeline(for configuration: Intent, in context: Context) async -> Timeline<Entry> {
        let now = Date()
        var entry = load(configuration, date: now)
        // Only results from this widget's PC: a widget set to another PC keeps its own header.
        if let recent = OrbitDeckCache.recentFeedback(for: entry.pcID) {
            // The result line, then the plain widget again once the line expires.
            var later = entry
            later.date = recent.expires
            entry.feedback = recent.message
            entry.feedbackIsSuccess = recent.success
            return Timeline(entries: [entry, later], policy: .after(now.addingTimeInterval(60 * 60)))
        }
        return Timeline(entries: [entry], policy: .after(now.addingTimeInterval(60 * 60)))
    }

    private func load(_ configuration: Intent, date: Date = Date()) -> Entry {
        #if DEBUG
        if OrbitWidgetConnectionStore.debugWidgetDemo != nil { return .sample(date: date) }
        #endif
        let connections = OrbitWidgetConnectionStore.connections()
        let connection = configuration.pc.flatMap { pc in connections.first { $0.id == pc.id } } ?? OrbitWidgetConnectionStore.defaultConnection()
        guard let connection else {
            return Entry(date: date, state: .noPC, pcID: nil, pcName: "Orbit")
        }
        let buttons = OrbitDeckEntities.buttons(pcID: connection.id)
        return Entry(date: date, state: buttons.isEmpty ? .noButtons : .ready, pcID: connection.id, pcName: connection.name,
                     buttons: buttons, isPro: OrbitProEntitlement.cachedIsUnlocked)
    }
}

struct OrbitDeckWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: OrbitDeckSurfaces.widgetKind, intent: OrbitDeckWidgetIntent.self, provider: OrbitDeckProvider()) { entry in
            OrbitDeckWidgetView(entry: entry)
                .orbitWidgetAppearance()
        }
        .configurationDisplayName("Buttons")
        .description("Run your Orbit buttons on the PC: Discord mute, clips, OBS, media and more.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct OrbitDeckWidgetView: View {
    var entry: OrbitDeckEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.orbitPalette) private var palette

    private var isMedium: Bool { family == .systemMedium }
    private var slots: Int { isMedium ? 8 : 4 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            switch entry.state {
            case .ready:
                grid
            case .noPC:
                OrbitWidgetEmptyState(systemImage: "desktopcomputer", title: String(localized: "Pair your PC in Orbit"),
                                      message: String(localized: "Your buttons show up here."))
            case .noButtons:
                OrbitWidgetEmptyState(systemImage: "square.grid.2x2", title: String(localized: "No buttons yet"),
                                      message: String(localized: "Make one in Orbit › Remote › Buttons."))
            }
        }
        .widgetURL(OrbitDeckSurfaces.deckURL(pcID: entry.pcID))
    }

    /// Two rows that share the height: 2 × 2 tiles (small) or 4 × 2 (medium), then a "+" where a slot is free.
    private var grid: some View {
        let shown = Array(entry.buttons.prefix(slots))
        let columns = isMedium ? 4 : 2
        let cells: [OrbitDeckButtonEntity?] = shown.map { $0 } + (shown.count < slots ? [nil] : [])
        let rows = stride(from: 0, to: cells.count, by: columns).map { Array(cells[$0..<min($0 + columns, cells.count)]) }
        return VStack(spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 8) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        if let button = cell {
                            tile(button)
                        } else {
                            Link(destination: OrbitDeckSurfaces.deckURL(pcID: entry.pcID)) { addTile }
                        }
                    }
                    // Keep a short row's tiles the same width as a full row's.
                    ForEach(0..<(columns - row.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            if rows.count < 2 {
                Color.clear.frame(maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// The PC name; for half a minute after a tap, the result of that tap instead.
    @ViewBuilder
    private var header: some View {
        if let feedback = entry.feedback {
            HStack(spacing: 5) {
                Image(systemName: entry.feedbackIsSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(entry.feedbackIsSuccess ? palette.positive : palette.warning)
                    .widgetAccentable()
                Text(feedback)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        } else {
            OrbitWidgetHeader(title: entry.pcName)
        }
    }

    @ViewBuilder
    private func tile(_ button: OrbitDeckButtonEntity) -> some View {
        let locked = !entry.isPro && !OrbitDeckLimits.isIncludedForFree(index: button.index)
        if entry.isPreview {
            tileLabel(button, locked: false)
        } else if locked {
            Link(destination: OrbitProEntitlement.upgradeURL) { tileLabel(button, locked: true) }
        } else if button.needsConfirmation {
            // Widgets cannot ask "Are you sure?", so Orbit opens and asks.
            Link(destination: OrbitDeckSurfaces.deckURL(buttonID: button.buttonID, pcID: button.pcID)) { tileLabel(button, locked: false) }
        } else {
            Button(intent: RunDeckButtonFromWidgetIntent(button: button)) { tileLabel(button, locked: false) }
                .buttonStyle(.plain)
        }
    }

    /// A `surface2` tile: the button's glyph in the colour its owner chose (the tint on tinted Home Screens), the
    /// title under it. A lock marks a button beyond the free six; a shield one that Orbit asks about first.
    private func tileLabel(_ button: OrbitDeckButtonEntity, locked: Bool) -> some View {
        OrbitWidgetTileLabel(title: button.title, systemImage: button.symbol,
                             glyphColor: OrbitDeckColor.color(button.color), locked: locked,
                             badge: locked ? "lock.fill" : (button.needsConfirmation ? "exclamationmark.shield.fill" : nil),
                             badgeColor: locked ? palette.text2 : palette.warning,
                             titleLines: isMedium ? 1 : 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(locked ? "\(button.title), needs Orbit Pro" : (button.needsConfirmation ? "\(button.title), asks first" : button.title))
    }

    private var addTile: some View {
        Image(systemName: "plus")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(palette.text2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.separator, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityLabel("Add a button in Orbit")
    }
}

// MARK: - Control Center (iOS 18+)

@available(iOSApplicationExtension 18.0, *)
struct OrbitDeckControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: OrbitDeckSurfaces.controlKind, provider: OrbitDeckControlProvider()) { value in
            // Control Center can't ask "Are you sure?": a button that needs a confirmation opens Orbit
            // to ask (iOS 18.2+; on 18.0/18.1 it isn't run and the widget shows why).
            ControlWidgetButton(action: RunDeckButtonFromWidgetIntent(button: value.button)) {
                Label(value.title, systemImage: value.symbol)
            }
        }
        .displayName("Orbit Button")
        .description("Runs one of your Orbit buttons on your PC. Make buttons in Orbit → Buttons.")
        .promptsForUserConfiguration()
    }
}

@available(iOSApplicationExtension 18.0, *)
struct OrbitDeckControlProvider: AppIntentControlValueProvider {
    struct Value {
        var button: OrbitDeckButtonEntity?
        var title: String
        var symbol: String
    }

    func previewValue(configuration: OrbitDeckControlIntent) -> Value {
        guard let button = configuration.button else { return Value(button: nil, title: "Orbit Button", symbol: "square.grid.3x2.fill") }
        return Value(button: button, title: button.title, symbol: button.symbol)
    }

    func currentValue(configuration: OrbitDeckControlIntent) async throws -> Value {
        guard let chosen = configuration.button else { return Value(button: nil, title: "Choose a button", symbol: "square.grid.3x2.fill") }
        // The cache has the button's current name and symbol if it was edited since.
        let fresh = OrbitDeckEntities.buttons(pcID: chosen.pcID).first { $0.buttonID == chosen.buttonID } ?? chosen
        return Value(button: fresh, title: fresh.title, symbol: fresh.symbol)
    }
}

// MARK: - Previews

#if DEBUG
private extension OrbitDeckEntry {
    static func previewState(_ state: State, buttons: Int = 6, isPro: Bool = true, feedback: String? = nil) -> OrbitDeckEntry {
        var entry = OrbitDeckEntry.sample()
        entry.state = state
        entry.buttons = Array(entry.buttons.prefix(buttons))
        entry.isPro = isPro
        entry.isPreview = false
        entry.feedback = feedback
        return entry
    }
}

#Preview("Buttons · small", as: .systemSmall) {
    OrbitDeckWidget()
} timeline: {
    OrbitDeckEntry.sample()
    OrbitDeckEntry.previewState(.ready, buttons: 3)
    OrbitDeckEntry.previewState(.ready, feedback: "Discord muted")
    OrbitDeckEntry.previewState(.noButtons, buttons: 0)
    OrbitDeckEntry.previewState(.noPC, buttons: 0)
}

#Preview("Buttons · medium", as: .systemMedium) {
    OrbitDeckWidget()
} timeline: {
    OrbitDeckEntry.sample()
    OrbitDeckEntry.previewState(.ready, buttons: 8, isPro: false)
    OrbitDeckEntry.previewState(.ready, buttons: 5)
    OrbitDeckEntry.previewState(.noButtons, buttons: 0)
}
#endif
