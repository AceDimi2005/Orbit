import SwiftUI
import TipKit

// The first-run tutorial: one TipKit tip per main area, shown once each and closed with ×. Settings › General ›
// Show tips again starts a new "generation": every tip gets a new id, so TipKit shows them all again.

enum OrbitTips {
    static let generationKey = "orbit.tips.generation"
    static var generation: Int { UserDefaults.standard.integer(forKey: generationKey) }

    /// Once per launch, before any tip view appears (OrbitApp).
    static func configure() {
        try? Tips.configure([.displayFrequency(.immediate)])
    }

    /// Settings › General › Show tips again.
    static func showAgain() {
        UserDefaults.standard.set(generation + 1, forKey: generationKey)
    }
}

struct PCOverviewTip: Tip {
    var id: String { "orbit.tip.pc.\(OrbitTips.generation)" }
    var title: Text { Text("Your PC at a glance") }
    var message: Text? { Text("The rings show CPU, GPU and memory: tap one for its history, or touch and hold to choose others and their colours. Sleep, Restart and Shut down are under Power.") }
    var image: Image? { Image(systemName: "gauge.with.dots.needle.67percent") }
}

struct LiveActivityWidgetsTip: Tip {
    var id: String { "orbit.tip.liveActivity.\(OrbitTips.generation)" }
    var title: Text { Text("On your Lock Screen too") }
    var message: Text? { Text("The phone button at the top starts a Live Activity. For widgets, touch and hold the Home Screen, tap Edit › Add Widget and search for Orbit.") }
    var image: Image? { Image(systemName: "platter.filled.top.iphone") }
}

struct PlayTip: Tip {
    var id: String { "orbit.tip.play.\(OrbitTips.generation)" }
    var title: Text { Text("Every game on your PC") }
    var message: Text? { Text("Steam, Epic, Xbox and more in one library. Launch a game on the PC, or stream it here with sound and controls.") }
    var image: Image? { Image(systemName: "play.rectangle") }
}

struct RemoteModesTip: Tip {
    var id: String { "orbit.tip.remote.\(OrbitTips.generation)" }
    var title: Text { Text("One remote, four modes") }
    var message: Text? { Text("Trackpad, Keyboard, Media and Gamepad. Swipe the modes above to switch; Buttons holds your one-tap shortcuts.") }
    var image: Image? { Image(systemName: "computermouse") }
}

struct FilesTip: Tip {
    var id: String { "orbit.tip.files.\(OrbitTips.generation)" }
    var title: Text { Text("Your PC's files") }
    var message: Text? { Text("Browse folders and drives, open or share a file, and upload photos or whole folders to the PC.") }
    var image: Image? { Image(systemName: "folder") }
}

struct DeckTip: Tip {
    var id: String { "orbit.tip.deck.\(OrbitTips.generation)" }
    var title: Text { Text("Your Buttons deck") }
    var message: Text? { Text("Shortcuts, apps, websites and OBS actions, one tap each. Edit to add your own; they also work from widgets and Apple Watch.") }
    var image: Image? { Image(systemName: "square.grid.3x2") }
}

/// Shows the first of `tips` that is still open, inline, in the app's card style. Closing it moves on to the next.
struct OrbitTipSequence: View {
    let tips: [any Tip]
    @AppStorage(OrbitTips.generationKey) private var generation = 0
    @State private var closed: Set<String> = []
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Group {
            if let tip = tips.first(where: { !closed.contains($0.id) }) {
                tipView(tip)
            }
        }
        .task(id: generation) {
            closed = []
            await withTaskGroup(of: Void.self) { group in
                for tip in tips {
                    let id = tip.id
                    let updates = tip.statusUpdates
                    group.addTask { @MainActor in
                        for await status in updates {
                            if case .invalidated = status { closed.insert(id) }
                        }
                    }
                }
            }
        }
    }

    private func tipView(_ tip: some Tip) -> AnyView {
        AnyView(
            TipView(tip)
                .tipBackground(palette.surface1)
                .tint(palette.accentText)
                .padTarget { tip.invalidate(reason: .tipClosed) }
        )
    }
}

// MARK: - You're set

/// After the first PC is paired: three short steps that make Orbit useful away from the app. Each can be skipped.
struct YoureSetView: View {
    @ObservedObject var vm: OrbitViewModel
    var onDone: () -> Void
    @AppStorage("orbit.setup.widgetHelpSeen") private var widgetHelpSeen = false
    @AppStorage(OrbitNotificationPreferences.enabledKey) private var notificationsOn = false
    @State private var showsWidgetHelp = false
    @State private var showsNotifications = false
    @Environment(\.orbitPalette) private var palette

    static let shownKey = "orbit.setup.youreSetShown"
    /// Only after the first PC ever paired on this device.
    static var shouldShow: Bool { !UserDefaults.standard.bool(forKey: shownKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.xl) {
            VStack(alignment: .leading, spacing: OrbitSpacing.xs) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(palette.positive)
                    .accessibilityHidden(true)
                Text("You're set")
                    .font(.orbitDisplay)
                    .foregroundStyle(palette.text1)
                Text("\(vm.selectedPCName) is paired. Three quick extras, whenever you like:")
                    .font(.orbitSubhead)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            OrbitListGroup {
                step("Add a widget", detail: "Your PC's rings on the Home Screen.", icon: "square.grid.2x2",
                     done: widgetHelpSeen) { showsWidgetHelp = true }
                OrbitListDivider()
                step("Start a Live Activity", detail: "Live readings on the Lock Screen and in the Dynamic Island.",
                     icon: "platter.filled.top.iphone", done: vm.isDynamicIslandActive) {
                    if !vm.isDynamicIslandActive { vm.toggleDynamicIsland() }
                }
                OrbitListDivider()
                step("Turn on notifications", detail: "Know when the PC finishes a download, overheats or goes offline.",
                     icon: "bell.badge", done: notificationsOn) { showsNotifications = true }
            }
            Button("Done", action: onDone)
                .buttonStyle(OrbitPrimaryButtonStyle())
        }
        .padding(.vertical, OrbitSpacing.s)
        .onAppear { UserDefaults.standard.set(true, forKey: Self.shownKey) }
        .sheet(isPresented: $showsWidgetHelp) { widgetHelp }
        .sheet(isPresented: $showsNotifications) { NotificationSetupView() }
    }

    private func step(_ title: String, detail: String, icon: String, done: Bool, action: @escaping () -> Void) -> some View {
        Button {
            OrbitHaptics.tap()
            action()
        } label: {
            OrbitListRow(title, systemImage: icon, subtitle: detail, showsChevron: !done) {
                if done {
                    Image(systemName: "checkmark")
                        .font(.orbitSubheadStrong)
                        .foregroundStyle(palette.positive)
                        .accessibilityLabel("Done")
                }
            }
        }
        .buttonStyle(OrbitRowButtonStyle())
    }

    private var widgetHelp: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: OrbitSpacing.m) {
                ForEach(Array(["Go to the Home Screen and touch and hold an empty spot until the apps jiggle.",
                               "Tap Edit, then Add Widget.",
                               "Search for Orbit, pick a size and tap Add Widget.",
                               "Touch and hold the widget › Edit Widget to choose the PC and readings."].enumerated()), id: \.offset) { index, text in
                    HStack(alignment: .firstTextBaseline, spacing: OrbitSpacing.s) {
                        Text(verbatim: "\(index + 1)")
                            .font(.orbitFootnote.weight(.bold).monospacedDigit())
                            .foregroundStyle(palette.onPrimary)
                            .frame(width: 22, height: 22)
                            .background(palette.primaryFill, in: Circle())
                            .accessibilityHidden(true)
                        Text(LocalizedStringKey(text))
                            .font(.orbitSubhead)
                            .foregroundStyle(palette.text1)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
            }
            .padding(OrbitSpacing.xl)
            .orbitCanvas()
            .navigationTitle("Add a widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { widgetHelpSeen = true; showsWidgetHelp = false }.fontWeight(.semibold)
                }
            }
        }
        .orbitAppearance()
        .presentationDetents([.medium])
    }
}
