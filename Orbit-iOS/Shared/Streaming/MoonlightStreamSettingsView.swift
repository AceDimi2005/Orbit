import MoonlightCore
import SwiftUI

// Stream quality: one view with the same sections and names everywhere (spec §5.8):
// Quality · Picture · Controls · Audio · On the PC · Network · Reset to recommended.
// Every row writes straight to `MoonlightStreamSettingsStore` (one JSON key in UserDefaults), and the in-stream
// overlay flips the same stored values; no setting appears twice.

/// Wording shared by the iPhone/iPad/Mac and Apple TV versions, so the two never drift apart.
enum MoonlightStreamSettingsCopy {
    static let unlockBitrate = "Unlock allows up to 500 Mbps. Use it only on Ethernet or Wi-Fi 6/7 close to the router: more than your network carries makes the picture stutter."
    static let onThePC = "Matching lets Sunshine switch the PC's display to the stream's resolution. Quitting closes the game when you end the stream, instead of leaving it running to resume later."
    static let network = "Away uses smaller packets, for streams over the internet or a VPN. Automatic decides from the PC's address."
    static let resetTitle = "Reset stream settings?"
    static let resetMessage = "Every stream setting goes back to Orbit's recommended value."

    /// "40 Mbps", "2.5 Mbps".
    static func bitrate(_ kbps: Int) -> String {
        kbps % 1000 == 0 ? "\(kbps / 1000) Mbps" : String(format: "%.1f Mbps", Double(kbps) / 1000)
    }

    /// "Recommended: 40 Mbps for 1080p at 60 fps."
    static func recommended(_ kbps: Int, size: MoonlightStreamSize, fps: Int) -> String {
        "Recommended: \(bitrate(kbps)) for \(size.shortTitle) at \(fps) fps."
    }

    /// The Resolution choice in a picker: "1080p · 1920 × 1080", "Match screen · 2556 × 1178".
    static func resolutionTitle(_ resolution: MoonlightStreamSettings.Resolution) -> String {
        resolution == .native ? "Match screen" : resolution.title
    }

    static func connectionTitle(_ size: MoonlightStreamSettings.PacketSize) -> String {
        switch size {
        case .auto: return "Automatic"
        case .home: return "Home"
        case .remote: return "Away"
        }
    }

    /// Fit (16:9, the whole PC picture) or Fill (this screen's shape).
    static func shapeTitle(_ aspect: MoonlightStreamSettings.AspectMode) -> String {
        aspect == .widescreen ? "Fit" : "Fill"
    }

    static func hdrNote(hostSupportsHEVC: Bool?, codec: MoonlightStreamSettings.Codec, device: String) -> String? {
        if !MoonlightDeviceCapabilities.supportsHEVC { return "This \(device) has no HEVC decoder, so streams use H.264 without HDR." }
        if !MoonlightDeviceCapabilities.supportsHDR { return "This \(device) can't show HDR." }
        if hostSupportsHEVC == false { return "The PC's encoder has no HEVC, so streams use H.264 without HDR." }
        if codec == .h264 { return "HDR needs the HEVC codec." }
        return nil
    }

    static let framePacing = "Frame pacing smooths jitter for a little more latency."

    /// The Controller section's note.
    static var controller: String {
        var text = "PlayStation features give the PC your controller's touchpad, motion and light. Turn them off for a game that only knows Xbox controllers."
        #if os(tvOS)
        text += " Adaptive triggers and DualSense haptics also need a driver on the PC: install it from Orbit on your iPhone, iPad or Mac, under Stream quality."
        #else
        text += " Adaptive triggers and DualSense haptics also need a driver on the PC: open DualSense on the PC to install it."
        #endif
        text += " DualSense only: once the PC has the driver, games never get a PS4 controller in place of your DualSense, not even while it can't be reached."
        text += " In Steam, turn Steam Input off for that game."
        #if os(macOS)
        text += " Controller (USB) plays the speaker's sounds on the DualSense itself, connected with a cable."
        #else
        text += " The controller's own speaker can't be reached from this device, so its sounds play with the stream."
        #endif
        return text
    }

    /// "Controller speaker sounds" where the only choice is whether they play.
    static func speakerSounds(_ settings: Binding<MoonlightStreamSettings>) -> Binding<Bool> {
        Binding(get: { settings.wrappedValue.effectiveControllerSpeaker != .off },
                set: { settings.wrappedValue.controllerSpeaker = $0 ? .device : .off })
    }
}

#if os(tvOS)
/// Apple TV: every choice is a focusable row that opens a list of options (Form pickers render as an empty panel
/// on tvOS), toggles stay inline. Same sections and names as on iPhone, with the Siri Remote note under Controls.
struct MoonlightStreamSettingsView: View {
    @ObservedObject var store: MoonlightStreamSettingsStore
    var accent: Color
    var hostSupportsHEVC: Bool? = nil
    var onDone: () -> Void

    private static let bitratePresetsKbps = [2_000, 5_000, 8_000, 10_000, 15_000, 20_000, 25_000, 30_000, 40_000, 50_000, 60_000, 80_000, 100_000, 120_000, 150_000]
    /// Offered on top with "Unlock bitrate limit".
    private static let unlockedBitratePresetsKbps = [200_000, 250_000, 300_000, 400_000, 500_000]

    enum Setting: String, Hashable, CaseIterable {
        case resolution, frameRate, bitrate, codec, audio, packetSize
    }
    @State private var path: [Setting] = []
    @State private var confirmReset = false

    private var settings: Binding<MoonlightStreamSettings> { $store.settings }
    private var unlockBitrate: Binding<Bool> {
        Binding(get: { store.settings.unlockBitrate }, set: { store.settings.setUnlockBitrate($0) })
    }
    /// Apple TV streams 16:9 at its output mode; there is no Fit/Fill choice here.
    private var pixelSize: MoonlightStreamSize { store.settings.pixelSize(hostSupportsHEVC: hostSupportsHEVC) }
    private var recommendedBitrateKbps: Int { store.settings.recommendedBitrateKbps(for: pixelSize) }

    private var bitrateOptions: [TVStreamOption<Int>] {
        var presets = Self.bitratePresetsKbps + (store.settings.unlockBitrate ? Self.unlockedBitratePresetsKbps : [])
        if !presets.contains(store.settings.customBitrateKbps) { presets.append(store.settings.customBitrateKbps); presets.sort() }
        return presets.map { TVStreamOption(value: $0, title: MoonlightStreamSettingsCopy.bitrate($0),
                                            detail: $0 == recommendedBitrateKbps ? "Recommended" : nil) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    optionRow("Resolution", value: resolutionText(store.settings.resolution), setting: .resolution)
                    optionRow("Frame rate", value: "\(store.settings.frameRate) fps", setting: .frameRate)
                    Toggle("Automatic bitrate", isOn: settings.usesRecommendedBitrate)
                    if !store.settings.usesRecommendedBitrate {
                        optionRow("Bitrate", value: MoonlightStreamSettingsCopy.bitrate(store.settings.bitrateKbps(for: pixelSize)), setting: .bitrate)
                        Toggle("Unlock bitrate limit", isOn: unlockBitrate)
                    }
                } header: {
                    Text("Quality")
                } footer: {
                    Text(MoonlightStreamSettingsCopy.recommended(recommendedBitrateKbps, size: pixelSize, fps: store.settings.frameRate)
                         + (store.settings.usesRecommendedBitrate ? "" : " " + MoonlightStreamSettingsCopy.unlockBitrate))
                }

                Section {
                    Toggle("HDR", isOn: settings.hdr)
                        .disabled(!MoonlightDeviceCapabilities.supportsHDR || store.settings.codec == .h264)
                    optionRow("Codec", value: store.settings.codec.title, setting: .codec)
                    Toggle("Frame pacing", isOn: settings.framePacing)
                } header: {
                    Text("Picture")
                } footer: {
                    Text([MoonlightStreamSettingsCopy.hdrNote(hostSupportsHEVC: hostSupportsHEVC, codec: store.settings.codec, device: "Apple TV"),
                          MoonlightStreamSettingsCopy.framePacing].compactMap { $0 }.joined(separator: " "))
                }

                Section {
                    Toggle("Statistics overlay", isOn: settings.showStatistics)
                } header: {
                    Text("Controls")
                } footer: {
                    Text("The Siri Remote's touch surface moves the PC's pointer and a click selects. Game controllers paired with Apple TV work in every game. Press Menu during a stream for the controls.")
                }

                Section {
                    Toggle("PlayStation features", isOn: settings.playStationFeatures)
                    Toggle("Vibration and haptics", isOn: settings.controllerVibration)
                    if store.settings.playStationFeatures {
                        Toggle("Adaptive triggers", isOn: settings.adaptiveTriggers)
                        Toggle("Controller speaker sounds", isOn: MoonlightStreamSettingsCopy.speakerSounds(settings))
                        Toggle("DualSense only", isOn: settings.dualSenseOnly)
                    }
                } header: {
                    Text("Game controller")
                } footer: {
                    Text(MoonlightStreamSettingsCopy.controller)
                }

                Section {
                    optionRow("Speakers", value: store.settings.audio.title, setting: .audio)
                    Toggle("Also play on the PC", isOn: settings.playAudioOnHost)
                } header: {
                    Text("Audio")
                }

                Section {
                    Toggle("Match the stream's resolution", isOn: settings.optimizeGameSettings)
                    Toggle("Quit the game when the stream ends", isOn: settings.quitAppOnDisconnect)
                } header: {
                    Text("On the PC")
                } footer: {
                    Text(MoonlightStreamSettingsCopy.onThePC)
                }

                Section {
                    optionRow("Connection", value: MoonlightStreamSettingsCopy.connectionTitle(store.settings.packetSize), setting: .packetSize)
                } header: {
                    Text("Network")
                } footer: {
                    Text(MoonlightStreamSettingsCopy.network)
                }

                Section {
                    Button("Reset to recommended") { confirmReset = true }
                }
            }
            .navigationTitle("Stream quality")
            .navigationDestination(for: Setting.self) { setting in optionList(for: setting) }
            .confirmationDialog(MoonlightStreamSettingsCopy.resetTitle, isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { store.resetToDefaults() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(MoonlightStreamSettingsCopy.resetMessage)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onDone() } }
            }
        }
        .tint(accent)
        .onAppear {
            #if DEBUG
            // `xcrun simctl launch <udid> com.dimitrie.orbit -orbitStreamSettings resolution` opens a list straight away (screenshots).
            if path.isEmpty, let raw = UserDefaults.standard.string(forKey: "orbitStreamSettings"), let setting = Setting(rawValue: raw) { path = [setting] }
            #endif
        }
    }

    private func optionRow(_ title: String, value: String, setting: Setting) -> some View {
        NavigationLink(value: setting) {
            HStack {
                Text(title)
                Spacer()
                Text(value).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func optionList(for setting: Setting) -> some View {
        switch setting {
        case .resolution:
            TVStreamOptionList(title: "Resolution",
                               options: MoonlightStreamSettings.Resolution.allCases.map {
                                   TVStreamOption(value: $0, title: MoonlightStreamSettingsCopy.resolutionTitle($0), detail: pixelSizeText($0))
                               },
                               selection: settings.resolution, accent: accent)
        case .frameRate:
            TVStreamOptionList(title: "Frame rate", options: MoonlightDeviceCapabilities.frameRateOptions(keeping: store.settings.frameRate).map { TVStreamOption(value: $0, title: "\($0) fps", detail: nil) },
                               selection: settings.frameRate, accent: accent)
        case .bitrate:
            TVStreamOptionList(title: "Bitrate", options: bitrateOptions, selection: settings.customBitrateKbps, accent: accent)
        case .codec:
            TVStreamOptionList(title: "Codec", options: MoonlightStreamSettings.Codec.allCases.map { TVStreamOption(value: $0, title: $0.title, detail: nil) },
                               selection: settings.codec, accent: accent)
        case .audio:
            TVStreamOptionList(title: "Speakers", options: MoonlightStreamSettings.AudioLayout.allCases.map { TVStreamOption(value: $0, title: $0.title, detail: nil) },
                               selection: settings.audio, accent: accent)
        case .packetSize:
            TVStreamOptionList(title: "Connection",
                               options: MoonlightStreamSettings.PacketSize.allCases.map {
                                   TVStreamOption(value: $0, title: MoonlightStreamSettingsCopy.connectionTitle($0), detail: $0.detail)
                               },
                               selection: settings.packetSize, accent: accent)
        }
    }

    private func resolutionText(_ resolution: MoonlightStreamSettings.Resolution) -> String {
        "\(MoonlightStreamSettingsCopy.resolutionTitle(resolution)) · \(pixelSizeText(resolution))"
    }

    private func pixelSizeText(_ resolution: MoonlightStreamSettings.Resolution) -> String {
        var candidate = store.settings
        candidate.resolution = resolution
        return candidate.pixelSize(hostSupportsHEVC: hostSupportsHEVC).description
    }
}

struct TVStreamOption<Value: Hashable>: Identifiable {
    var value: Value
    var title: String
    var detail: String?
    var id: Value { value }
}

/// One choice per row, the current one ticked; selecting returns to the settings list.
struct TVStreamOptionList<Value: Hashable>: View {
    let title: String
    let options: [TVStreamOption<Value>]
    @Binding var selection: Value
    var accent: Color
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(options) { option in
                Button {
                    selection = option.value
                    dismiss()
                } label: {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(option.title)
                            if let detail = option.detail {
                                Text(detail).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if option.value == selection {
                            Image(systemName: "checkmark").font(.body.weight(.semibold))
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
    }
}
#else
/// iPhone, iPad and Mac. The Mac keeps its native grouped form; iPhone and iPad use the Orbit surfaces.
struct MoonlightStreamSettingsView: View {
    @ObservedObject var store: MoonlightStreamSettingsStore
    var accent: Color
    var hostSupportsHEVC: Bool? = nil
    /// The selected PC: with it, Fill shows the PC's readiness and can set the PC up (agents with the
    /// `streamDisplay` feature). Without it, the setup page only lists the steps.
    var displaySetup: OrbitStreamDisplayContext? = nil
    /// False inside the Mac's Settings window (a tab, not a sheet): no Done button.
    var showsDone = true
    var onDone: () -> Void
    @StateObject private var fillSetup = OrbitFillScreenSetupModel()
    @StateObject private var dualSense = OrbitDualSenseSetupModel()
    /// The Fill setup page is open (its Sunshine login form takes Return on the Mac).
    @State private var fillPageOpen = false
    @State private var confirmReset = false
    @Environment(\.orbitPalette) private var palette

    private var settings: Binding<MoonlightStreamSettings> { $store.settings }
    private var pixelSize: MoonlightStreamSize { store.settings.pixelSize(hostSupportsHEVC: hostSupportsHEVC) }
    private var recommendedBitrateKbps: Int { store.settings.recommendedBitrateKbps(for: pixelSize) }
    private var bitrateMbps: Binding<Double> {
        Binding(get: { Double(store.settings.customBitrateKbps) / 1000 }, set: { store.settings.customBitrateKbps = Int(($0 * 1000).rounded()) })
    }
    private var unlockBitrate: Binding<Bool> {
        Binding(get: { store.settings.unlockBitrate }, set: { store.settings.setUnlockBitrate($0) })
    }
    /// The manual bitrate slider's range in Mbps: 0.5 to 150, or to 500 with "Unlock bitrate limit".
    private var bitrateRangeMbps: ClosedRange<Double> {
        let range = store.settings.bitrateRangeKbps
        return Double(range.lowerBound) / 1000...Double(range.upperBound) / 1000
    }

    private var deviceName: String {
        #if os(macOS)
        return "Mac"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    var body: some View {
        NavigationStack {
            Form {
                qualitySection
                pictureSection
                controlsSection
                controllerSection
                audioSection
                pcSection
                networkSection
                resetSection
            }
            #if os(macOS)
            .formStyle(.grouped)
            #else
            .scrollContentBackground(.hidden)
            .background(palette.bg0.ignoresSafeArea())
            #endif
            .navigationTitle("Stream quality")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .confirmationDialog(MoonlightStreamSettingsCopy.resetTitle, isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { store.resetToDefaults() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(MoonlightStreamSettingsCopy.resetMessage)
            }
            .toolbar {
                #if os(macOS)
                // A sheet's confirmation button takes Return before a text field does: on the Fill setup page,
                // Done steps aside so Return in the Sunshine login form saves the login instead of closing the sheet.
                if !showsDone {
                    ToolbarItem(placement: .automatic) { EmptyView() }
                } else if fillPageOpen {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { onDone() } }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { onDone() } }
                }
                #else
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onDone() } }
                #endif
            }
        }
        .tint(accent)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: showsDone ? 620 : 420)
        #endif
        .task(id: fillSetupKey) {
            // Read the PC's readiness once Fill is chosen (and again for another PC).
            fillSetup.configure(displaySetup)
            if store.settings.aspect == .native { await fillSetup.load() }
        }
        .task(id: dualSenseKey) {
            dualSense.configure(displaySetup)
            if store.settings.playStationFeatures { await dualSense.load() }
        }
    }

    // MARK: Quality

    private var qualitySection: some View {
        Section {
            Picker("Resolution", selection: settings.resolution) {
                ForEach(MoonlightStreamSettings.Resolution.allCases) { resolution in
                    Text("\(MoonlightStreamSettingsCopy.resolutionTitle(resolution)) · \(pixelSizeText(resolution))").tag(resolution)
                }
            }
            Picker("Frame rate", selection: settings.frameRate) {
                ForEach(MoonlightDeviceCapabilities.frameRateOptions(keeping: store.settings.frameRate), id: \.self) { fps in Text("\(fps) fps").tag(fps) }
            }
            Toggle("Automatic bitrate", isOn: settings.usesRecommendedBitrate)
            if !store.settings.usesRecommendedBitrate {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Bitrate")
                        Spacer(minLength: 8)
                        Text(verbatim: MoonlightStreamSettingsCopy.bitrate(store.settings.bitrateKbps(for: pixelSize)))
                            .orbitNumberFont(.row)
                            .foregroundStyle(palette.text1)
                            .contentTransition(.numericText())
                            .lineLimit(1)
                    }
                    Slider(value: bitrateMbps, in: bitrateRangeMbps, step: store.settings.unlockBitrate ? 1 : 0.5)
                        .accessibilityLabel("Bitrate")
                        .accessibilityValue(MoonlightStreamSettingsCopy.bitrate(store.settings.bitrateKbps(for: pixelSize)))
                }
                Toggle("Unlock bitrate limit", isOn: unlockBitrate)
            }
        } header: {
            sectionHeader("Quality")
        } footer: {
            footnote(MoonlightStreamSettingsCopy.recommended(recommendedBitrateKbps, size: pixelSize, fps: store.settings.frameRate)
                     + (store.settings.usesRecommendedBitrate ? "" : " " + MoonlightStreamSettingsCopy.unlockBitrate))
        }
        .modifier(OrbitStreamSettingsRowBackground())
    }

    // MARK: Picture

    private var pictureSection: some View {
        Section {
            if MoonlightDeviceCapabilities.offersAspectChoice {
                segmentedRow("Screen", selection: settings.aspect, options: MoonlightStreamSettings.AspectMode.allCases) {
                    MoonlightStreamSettingsCopy.shapeTitle($0)
                }
                if store.settings.aspect == .native { fillSetupRow }
            }
            Toggle("HDR", isOn: settings.hdr)
                .disabled(!MoonlightDeviceCapabilities.supportsHDR || store.settings.codec == .h264)
            Picker("Codec", selection: settings.codec) {
                ForEach(MoonlightStreamSettings.Codec.allCases) { codec in Text(codec.title).tag(codec) }
            }
            Toggle("Frame pacing", isOn: settings.framePacing)
        } header: {
            sectionHeader("Picture")
        } footer: {
            footnote(pictureFootnote)
        }
        .modifier(OrbitStreamSettingsRowBackground())
    }

    @ViewBuilder
    private var fillSetupRow: some View {
        if displaySetup?.hasPC == true, fillSetup.availability != .olderAgent {
            NavigationLink {
                MoonlightFillScreenSetupView(model: fillSetup, size: pixelSize, refreshRate: store.settings.frameRate,
                                             optimizeGameSettings: settings.optimizeGameSettings, accent: accent)
                    .onAppear { fillPageOpen = true }
                    .onDisappear { fillPageOpen = false }
            } label: {
                MoonlightFillScreenStatusRow(model: fillSetup, size: pixelSize.displaySize, refreshRate: store.settings.frameRate)
            }
        } else {
            NavigationLink {
                MoonlightFillScreenHelpView(size: pixelSize, optimizeGameSettings: store.settings.optimizeGameSettings, accent: accent)
            } label: {
                Label("Set up the PC to fill the screen", systemImage: "questionmark.circle")
            }
        }
    }

    private var dualSenseKey: String { "\(displaySetup?.identity ?? "none")|\(store.settings.playStationFeatures)" }

    private var fillSetupKey: String { "\(displaySetup?.identity ?? "none")|\(store.settings.aspect.rawValue)" }

    private var pictureFootnote: String {
        var notes: [String] = []
        if MoonlightDeviceCapabilities.offersAspectChoice {
            switch store.settings.aspect {
            case .widescreen:
                notes.append("Fit shows the whole PC picture, with black bars where this screen's shape differs.")
            case .native:
                #if os(macOS)
                notes.append("Fill asks the PC for this display's full-screen shape (\(pixelSize)). The PC needs a display of that shape, usually a virtual one, or it adds the black bars itself.")
                #else
                notes.append("Fill asks the PC for this screen's shape (\(pixelSize)). The PC needs a display of that shape, usually a virtual one, or it adds the black bars itself.")
                #endif
                if !store.settings.optimizeGameSettings { notes.append("Turn on Match the stream's resolution below.") }
            }
        }
        if let hdr = MoonlightStreamSettingsCopy.hdrNote(hostSupportsHEVC: hostSupportsHEVC, codec: store.settings.codec, device: deviceName) { notes.append(hdr) }
        notes.append(MoonlightStreamSettingsCopy.framePacing)
        return notes.joined(separator: " ")
    }

    // MARK: Controls

    private var controlsSection: some View {
        Section {
            #if os(iOS)
            segmentedRow("Touch", selection: settings.touchMode, options: MoonlightStreamSettings.TouchMode.allCases) { $0.title }
            if store.settings.touchMode == .trackpad {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Pointer speed")
                        Spacer(minLength: 8)
                        Text(verbatim: String(format: "%.1f×", store.settings.trackpadSensitivity))
                            .orbitNumberFont(.row)
                            .foregroundStyle(palette.text1)
                            .lineLimit(1)
                    }
                    Slider(value: settings.trackpadSensitivity, in: 0.5...2.5, step: 0.1)
                        .accessibilityLabel("Pointer speed")
                }
            }
            segmentedRow("On-screen controller", selection: settings.onScreenController,
                         options: MoonlightStreamSettings.OnScreenControllerMode.allCases) { $0.title }
            #endif
            Toggle("Statistics overlay", isOn: settings.showStatistics)
        } header: {
            sectionHeader("Controls")
        } footer: {
            #if os(iOS)
            footnote("Automatic shows the controller when no game controller is connected. During a stream, tap with three fingers to type on the PC.")
            #else
            footnote("Click the video to capture the mouse and keyboard. ⌃⌥⇧Z releases them, ⌃⌥⇧F switches full screen and ⌃⌥⇧Q ends the stream. Game controllers work automatically.")
            #endif
        }
        .modifier(OrbitStreamSettingsRowBackground())
    }

    private var controllerSection: some View {
        Section {
            Toggle("PlayStation features", isOn: settings.playStationFeatures)
            Toggle("Vibration and haptics", isOn: settings.controllerVibration)
            if store.settings.playStationFeatures {
                Toggle("Adaptive triggers", isOn: settings.adaptiveTriggers)
                #if os(macOS)
                Picker("Controller speaker", selection: settings.controllerSpeaker) {
                    ForEach(MoonlightStreamSettings.ControllerSpeaker.available) { choice in Text(choice.title).tag(choice) }
                }
                #else
                Toggle("Controller speaker sounds", isOn: MoonlightStreamSettingsCopy.speakerSounds(settings))
                #endif
                if displaySetup?.hasPC == true {
                    NavigationLink {
                        OrbitDualSenseSetupView(model: dualSense, accent: accent)
                    } label: {
                        OrbitDualSenseStatusRow(model: dualSense)
                    }
                    Toggle("DualSense only", isOn: settings.dualSenseOnly)
                }
            }
            NavigationLink("Test controller") { OrbitControllerCheckView(accent: accent) }
        } header: {
            sectionHeader("Game controller")
        } footer: {
            footnote(MoonlightStreamSettingsCopy.controller)
        }
        .modifier(OrbitStreamSettingsRowBackground())
    }

    // MARK: Audio, PC, network

    private var audioSection: some View {
        Section {
            Picker("Speakers", selection: settings.audio) {
                ForEach(MoonlightStreamSettings.AudioLayout.allCases) { layout in Text(layout.title).tag(layout) }
            }
            Toggle("Also play on the PC", isOn: settings.playAudioOnHost)
        } header: {
            sectionHeader("Audio")
        }
        .modifier(OrbitStreamSettingsRowBackground())
    }

    private var pcSection: some View {
        Section {
            Toggle("Match the stream's resolution", isOn: settings.optimizeGameSettings)
            Toggle("Quit the game when the stream ends", isOn: settings.quitAppOnDisconnect)
        } header: {
            sectionHeader("On the PC")
        } footer: {
            footnote(MoonlightStreamSettingsCopy.onThePC)
        }
        .modifier(OrbitStreamSettingsRowBackground())
    }

    private var networkSection: some View {
        Section {
            segmentedRow("Connection", selection: settings.packetSize, options: MoonlightStreamSettings.PacketSize.allCases) {
                MoonlightStreamSettingsCopy.connectionTitle($0)
            }
        } header: {
            sectionHeader("Network")
        } footer: {
            footnote(MoonlightStreamSettingsCopy.network)
        }
        .modifier(OrbitStreamSettingsRowBackground())
    }

    private var resetSection: some View {
        Section {
            Button("Reset to recommended") { confirmReset = true }
                .buttonStyle(OrbitTextButtonStyle())
                .frame(maxWidth: .infinity)
                #if os(iOS)
                .listRowBackground(Color.clear)
                #endif
        }
    }

    // MARK: Pieces

    /// A label with a native segmented control: side by side when both fit, the control under the label otherwise
    /// (On-screen controller on an iPhone, large text). The Mac's grouped form lays it out itself.
    @ViewBuilder
    private func segmentedRow<Value: Hashable>(_ title: String, selection: Binding<Value>, options: [Value],
                                               label: @escaping (Value) -> String) -> some View {
        let picker = Picker(title, selection: selection) {
            ForEach(options, id: \.self) { option in Text(label(option)).tag(option) }
        }
        .pickerStyle(.segmented)
        #if os(macOS)
        picker
        #else
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text(title).lineLimit(1)
                Spacer(minLength: 8)
                picker.labelsHidden().fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                picker.labelsHidden()
            }
            .padding(.vertical, 4)
        }
        #endif
    }

    @ViewBuilder
    private func sectionHeader(_ title: String) -> some View {
        #if os(iOS)
        Text(title).font(.orbitSection).foregroundStyle(palette.text1).textCase(nil)
        #else
        Text(title)
        #endif
    }

    @ViewBuilder
    private func footnote(_ text: String) -> some View {
        #if os(iOS)
        Text(text).font(.orbitFootnote).foregroundStyle(palette.text2)
        #else
        Text(text)
        #endif
    }

    /// The frame `resolution` gives with the current Picture choice and codec limits.
    private func pixelSizeText(_ resolution: MoonlightStreamSettings.Resolution) -> String {
        var candidate = store.settings
        candidate.resolution = resolution
        return candidate.pixelSize(hostSupportsHEVC: hostSupportsHEVC).description
    }
}

/// iPhone and iPad: rows on `surface1` over the `bg0` page. The Mac keeps its native grouped rows.
private struct OrbitStreamSettingsRowBackground: ViewModifier {
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        #if os(iOS)
        content.listRowBackground(palette.surface1)
        #else
        content
        #endif
    }
}
#endif
