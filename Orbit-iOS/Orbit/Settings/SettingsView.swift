import MoonlightCore
import SwiftUI

/// A page inside Settings, for `orbit://settings/<page>` and for links from other screens (the Power sheet's
/// "Wake-on-LAN settings" opens the selected PC's page).
enum OrbitSettingsRoute: Hashable {
    case pc(String)
    case addPC
    /// Code-confirmed, encrypted copy of the saved PCs to an Apple TV or Mac nearby.
    case sendToAppleTV
    case appearance, notifications, liveActivity, widgets, watch, general

    /// `pc` (the selected PC), `appearance`, `notifications`, `live-activity`, `widgets`, `watch`, `general`.
    init?(linkPage page: String?, selectedPCID: String?) {
        switch page {
        case "pc", "pcs", "wake", "connection":
            guard let selectedPCID, !selectedPCID.isEmpty else { return nil }
            self = .pc(selectedPCID)
        case "appearance", "themes": self = .appearance
        case "notifications": self = .notifications
        case "live-activity", "liveactivity": self = .liveActivity
        case "widgets", "siri", "shortcuts": self = .widgets
        case "watch": self = .watch
        case "general", "icloud": self = .general
        default: return nil
        }
    }
}

/// Opens Settings on one of its pages: set `pending`, then present Settings (or leave it open); Settings takes it.
@MainActor
final class OrbitSettingsRouter: ObservableObject {
    static let shared = OrbitSettingsRouter()
    @Published var pending: OrbitSettingsRoute?
}

/// Settings (design spec §4.4 and §5.7): one sheet, opened only from the PC tab's gear (and `orbit://settings`).
/// Orbit Pro · PCs · Streaming · App · About. Every setting has exactly one row here; features that are not settings
/// live on their tab (Insights and the PC's pages on the PC tab, Second display and Webcam on Play).
struct SettingsView: View {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject private var pro = OrbitProStore.shared
    @ObservedObject private var watch = OrbitWatchBridge.shared
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage(OrbitNotificationPreferences.enabledKey) private var notificationsOn = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.orbitPalette) private var palette
    @State private var path: [OrbitSettingsRoute] = []
    @State private var showsPaywall = false
    @State private var showsDiscovery = false
    @State private var showsStreamSettings = false
    @State private var showsPrivacy = false
    @State private var showsAcknowledgements = false
    @State private var showsDemoSensors = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                proSection
                pcsSection
                streamingSection
                appSection
                ClassicDesignFeedbackSection(style: .modern)
                aboutSection
            }
            .listStyle(.insetGrouped)
            .orbitListChrome()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                // A plain text button, not the accent-filled confirmation style: toolbars stay untinted.
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .orbitToolbarIcon()
                }
            }
            .navigationDestination(for: OrbitSettingsRoute.self) { route in
                destination(route)
            }
            .navigationDestination(isPresented: $showsDemoSensors) {
                MonitoringSourcesView(vm: vm)
            }
        }
        .sheet(isPresented: $showsPaywall) { OrbitProPaywallView() }
        .sheet(isPresented: $showsDiscovery) { PCDiscoveryView(vm: vm) }
        .sheet(isPresented: $showsPrivacy) { OrbitPrivacyPolicyView() }
        .sheet(isPresented: $showsAcknowledgements) { OrbitAcknowledgementsView(accent: palette.accent) }
        .sheet(isPresented: $showsStreamSettings) {
            // The same view as Play's toolbar opens, sized for the selected PC's codecs.
            MoonlightStreamSettingsView(store: streamSettings, accent: palette.accent,
                                        hostSupportsHEVC: MoonlightHostStore.record(for: vm.selectedPCID)?.supportsHEVC,
                                        displaySetup: vm.streamDisplayContext) { showsStreamSettings = false }
                .presentationBackground(palette.bg0)
        }
        .onReceive(OrbitSettingsRouter.shared.$pending) { route in
            guard let route else { return }
            path = [route]
            OrbitSettingsRouter.shared.pending = nil
        }
        .orbitAppearance()
    }

    // MARK: Orbit Pro

    private var proSection: some View {
        Section {
            Button { showsPaywall = true } label: {
                OrbitListRow(String(localized: "Orbit Pro"), systemImage: "crown.fill",
                             subtitle: pro.isProUnlocked ? String(localized: "Unlocked on all your devices")
                                : String(localized: "Second Screen, Webcam, Electricity Cost, Monthly Summary and more PCs"),
                             value: pro.isProUnlocked ? nil : pro.displayPrice,
                             numericValue: true, glyphStyle: .pro)
            }
            .orbitSettingsRow()
        } footer: {
            if let status = pro.statusMessage {
                Text(status)
            }
        }
        .orbitRow()
    }

    // MARK: PCs

    private var pcsSection: some View {
        Section {
            if vm.isDemoMode {
                Button { showsDemoSensors = true } label: {
                    OrbitListRow(vm.metrics.hostname, systemImage: "desktopcomputer",
                                 subtitle: String(localized: "Sensors & FPS"), glyphStyle: .settings) {
                        OrbitStatusPill(.demo, text: String(localized: "Demo")).fixedSize()
                    }
                }
                .orbitSettingsRow()
            }
            ForEach(vm.savedPCs) { pc in
                Button { path.append(.pc(pc.id)) } label: {
                    OrbitListRow(pc.name, systemImage: "desktopcomputer", glyphStyle: .settings) {
                        pcStatus(pc)
                    }
                }
                .orbitSettingsRow()
            }
            addPCRow
            if !vm.savedPCs.isEmpty {
                Button { path.append(.sendToAppleTV) } label: {
                    OrbitListRow(String(localized: "Send PCs to Apple TV"), systemImage: "appletv", glyphStyle: .settings)
                }
                .orbitSettingsRow()
            }
        } header: {
            OrbitSettingsHeader(String(localized: "PCs"))
        } footer: {
            if vm.isDemoMode {
                Text("The demo shows a sample PC until you pair yours. To leave it, choose Exit demo in the PC name's menu on the PC tab, or turn it off in General.")
            } else if !vm.canAddNewPC {
                Text("The free version keeps one PC. Orbit Pro saves as many as you like.")
            }
        }
        .orbitRow()
    }

    @ViewBuilder
    private func pcStatus(_ pc: SavedPC) -> some View {
        if pc.id == vm.selectedPCID, !vm.isDemoMode {
            if vm.isWakingUp {
                OrbitStatusPill(.waking, text: String(localized: "Waking…")).fixedSize()
            } else if vm.metrics.isOnline {
                if vm.metrics.sessionLocked == true {
                    OrbitStatusPill(.locked, text: String(localized: "Locked")).fixedSize()
                } else {
                    OrbitStatusPill(.online, text: String(localized: "Online")).fixedSize()
                }
            } else {
                OrbitStatusPill(.offline, text: String(localized: "Offline")).fixedSize()
            }
        }
    }

    /// "Add a PC" as a text button: find one on the network (the usual way) or enter its address.
    private var addPCRow: some View {
        Menu {
            Button("Find a PC nearby", systemImage: "dot.radiowaves.left.and.right") {
                showsDiscovery = true
            }
            Button("Enter its address", systemImage: "keyboard") {
                if vm.canAddNewPC { path.append(.addPC) } else { showsPaywall = true }
            }
        } label: {
            Text("Add a PC")
                .font(.orbitSubheadStrong)
                .foregroundStyle(palette.accentText)
                .frame(maxWidth: .infinity, minHeight: OrbitSpacing.minTapTarget, alignment: .leading)
                .padding(.leading, 58)
                .contentShape(Rectangle())
        }
        .listRowInsets(EdgeInsets())
        .alignmentGuide(.listRowSeparatorLeading) { _ in 58 }
    }

    // MARK: Streaming

    private var streamingSection: some View {
        Section {
            Button { showsStreamSettings = true } label: {
                OrbitListRow(String(localized: "Stream quality"), systemImage: "play.rectangle", value: streamSummary, glyphStyle: .settings)
            }
            .orbitSettingsRow()
        } header: {
            OrbitSettingsHeader(String(localized: "Streaming"))
        } footer: {
            Text("Streaming is built into Orbit: resolution, frame rate and bitrate for every stream from this device.")
        }
        .orbitRow()
    }

    /// "1080p · 60 · Auto": resolution, frame rate and bitrate of the next stream.
    private var streamSummary: String {
        let settings = streamSettings.settings
        let size = settings.pixelSize(hostSupportsHEVC: MoonlightHostStore.record(for: vm.selectedPCID)?.supportsHEVC)
        let bitrate = settings.usesRecommendedBitrate ? String(localized: "Auto") : "\(settings.customBitrateKbps / 1000) Mbps"
        return "\(size.height)p · \(settings.frameRate) · \(bitrate)"
    }

    // MARK: App

    private var appSection: some View {
        Section {
            pageRow(String(localized: "Appearance"), systemImage: "circle.lefthalf.filled", value: theme.title, to: .appearance)
            pageRow(String(localized: "Notifications"), systemImage: "bell", value: notificationsOn ? String(localized: "On") : String(localized: "Off"),
                    to: .notifications)
            pageRow(String(localized: "Live Activity"), systemImage: "platter.filled.top.iphone",
                    value: vm.isDynamicIslandActive ? String(localized: "On") : nil, to: .liveActivity)
            pageRow(String(localized: "Widgets & Siri"), systemImage: "square.grid.2x2", to: .widgets)
            pageRow(String(localized: "Apple Watch"), systemImage: "applewatch", value: watchStatus, to: .watch)
            pageRow(String(localized: "General"), systemImage: "gearshape", to: .general)
        } header: {
            OrbitSettingsHeader(String(localized: "App"))
        }
        .orbitRow()
    }

    private var watchStatus: String? {
        if watch.isWatchReachable { return String(localized: "Connected") }
        if watch.isWatchPaired { return String(localized: "Paired") }
        return nil
    }

    private func pageRow(_ title: String, systemImage: String, value: String? = nil, to route: OrbitSettingsRoute) -> some View {
        Button { path.append(route) } label: {
            OrbitListRow(title, systemImage: systemImage, value: value, glyphStyle: .settings)
        }
        .orbitSettingsRow()
    }

    // MARK: About

    private var aboutSection: some View {
        Section {
            Button { showsPrivacy = true } label: {
                OrbitListRow(String(localized: "Privacy"), systemImage: "hand.raised", glyphStyle: .settings)
            }
            .orbitSettingsRow()
            Button { showsAcknowledgements = true } label: {
                OrbitListRow(String(localized: "Acknowledgements"), systemImage: "doc.text", glyphStyle: .settings)
            }
            .orbitSettingsRow()
            Button {
                if let url = URL(string: "https://apps.apple.com/app/id6823919198?action=write-review") { openURL(url) }
            } label: {
                OrbitListRow(String(localized: "Rate Orbit"), systemImage: "star", showsChevron: false, glyphStyle: .settings) {
                    externalGlyph
                }
            }
            .orbitSettingsRow()
            companionMenu
        } header: {
            OrbitSettingsHeader(String(localized: "About"))
        } footer: {
            Text(verbatim: versionText)
        }
        .orbitRow()
    }

    /// Send the download link to the PC, download the zip, or open the project on GitHub.
    private var companionMenu: some View {
        Menu {
            ShareLink(
                item: URL(string: "https://github.com/AceDimi2005/Orbit")!,
                subject: Text("Orbit PC Companion for Windows"),
                message: Text("Download the Orbit PC Companion for Windows: https://github.com/AceDimi2005/Orbit (Direct ZIP: https://github.com/AceDimi2005/Orbit/raw/main/Orbit-Windows-Agent.zip)")
            ) {
                Label("Send the link to your PC", systemImage: "square.and.arrow.up")
            }
            Link(destination: URL(string: "https://github.com/AceDimi2005/Orbit/raw/main/Orbit-Windows-Agent.zip")!) {
                Label("Download for Windows (.zip)", systemImage: "arrow.down.circle")
            }
            Link(destination: URL(string: "https://github.com/AceDimi2005/Orbit")!) {
                Label("Open on GitHub", systemImage: "arrow.up.right.square")
            }
        } label: {
            OrbitListRow(String(localized: "Get the PC Companion"), systemImage: "arrow.down.circle", showsChevron: false, glyphStyle: .settings) {
                externalGlyph
            }
        }
        .listRowInsets(EdgeInsets())
        .alignmentGuide(.listRowSeparatorLeading) { _ in 58 }
    }

    private var externalGlyph: some View {
        Image(systemName: "arrow.up.forward")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(palette.glyph)
            .accessibilityHidden(true)
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? "Orbit \(version)" : "Orbit \(version) (\(build))"
    }

    // MARK: Pages

    @ViewBuilder
    private func destination(_ route: OrbitSettingsRoute) -> some View {
        switch route {
        case .pc(let id): PCDetailSettingsView(vm: vm, pcID: id)
        case .addPC: PCDetailSettingsView(vm: vm, pcID: nil)
        case .sendToAppleTV: SendPCsToAppleTVView()
        case .appearance: AppearanceSettingsView()
        case .notifications: NotificationsSettingsView(vm: vm)
        case .liveActivity: LiveActivitySettingsView(vm: vm)
        case .widgets: WidgetHelpView(vm: vm)
        case .watch: AppleWatchCompanionHelpView(vm: vm)
        case .general: GeneralSettingsView(vm: vm)
        }
    }
}
