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
        return OrbitDeckEntry(date: date, state: .ready, pcID: nil, pcName: "Your PC", buttons: buttons, isPro: true, isPreview: true)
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
            let palette = OrbitWidgetStyle.palette()
            OrbitDeckWidgetView(entry: entry)
                .environment(\.orbitPalette, palette)
                .containerBackground(for: .widget) { palette.bg0 }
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

    private var slots: Int { family == .systemMedium ? 8 : 4 }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: family == .systemMedium ? 4 : 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            switch entry.state {
            case .ready:
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Array(entry.buttons.prefix(slots)), id: \.id) { button in
                        tile(button)
                    }
                    if entry.buttons.count < slots {
                        Link(destination: OrbitDeckSurfaces.deckURL(pcID: entry.pcID)) { addTile }
                    }
                }
                .frame(maxHeight: .infinity)
            case .noPC:
                message("Pair your PC in Orbit to use buttons here.", symbol: "desktopcomputer")
            case .noButtons:
                message("Open Buttons in Orbit to make your first button.", symbol: "square.grid.2x2")
            }
        }
        .widgetURL(OrbitDeckSurfaces.deckURL(pcID: entry.pcID))
    }

    /// The PC name; for half a minute after a tap, the result of that tap instead.
    @ViewBuilder
    private var header: some View {
        if let feedback = entry.feedback {
            HStack(spacing: 5) {
                Image(systemName: entry.feedbackIsSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(entry.feedbackIsSuccess ? palette.positive : palette.warning)
                Text(feedback)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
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

    /// A solid `surface2` tile: the button's glyph in the colour its owner chose, the title in `caption2`.
    private func tileLabel(_ button: OrbitDeckButtonEntity, locked: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: button.symbol)
                .font(.system(size: family == .systemMedium ? 17 : 19, weight: .semibold))
                .foregroundStyle(locked ? palette.text2 : OrbitDeckColor.color(button.color))
                .frame(height: 22)
            Text(button.title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(locked ? palette.text2 : palette.text1)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 4)
        .background(palette.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if locked {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.text2)
                    .padding(5)
            } else if button.needsConfirmation {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.warning)
                    .padding(5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locked ? "\(button.title), needs Orbit Pro" : button.title)
    }

    private var addTile: some View {
        Image(systemName: "plus")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(palette.text2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.separator, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .accessibilityLabel("Add a button in Orbit")
    }

    private func message(_ text: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer(minLength: 0)
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(palette.text3)
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.text1)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
