import SwiftUI

/// Audio (§6.3): the PC's volume as one big focusable bar (swipe left or right for ±2 %, press to mute), the media
/// transport, the per-app mixer (each app a bar of its own; press it for mute and its output), and Windows' default
/// output and input.
struct TVAudioTab: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @EnvironmentObject var router: TVRouter
    @Environment(\.orbitPalette) private var palette
    @State private var editing: TVAudioSession?

    private var isLive: Bool { vm.metrics.isOnline || vm.isDemoMode }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVLayout.sectionSpacing) {
                if !isLive {
                    TVEmptyState(symbol: "speaker.slash", title: vm.currentPC == nil ? "No PC yet" : "\(vm.metrics.hostname) is offline",
                                 message: vm.currentPC == nil ? "Add your PC in Settings to control its sound from here."
                                                              : "Wake the PC to change its volume, its apps' sound and its speakers.") {
                        if vm.currentPC != nil {
                            Button { Task { await vm.wakePC(); router.show(vm.statusBanner) } } label: { Label("Wake PC", systemImage: "power") }
                                .tvPrimaryButton()
                        }
                    }
                } else {
                    masterVolume
                    transport
                    mixer
                    TVDefaultAudioDevicesSection()
                }
            }
            .padding(.top, 40)
            .padding(.bottom, 80)
        }
        .task(id: "\(vm.selectedPCID)|\(vm.metrics.isOnline)|\(vm.isDemoMode)") { await vm.refreshAudioMixer() }
        .fullScreenCover(item: $editing) { session in
            TVAudioAppPage(sessionID: session.id) { editing = nil }
                .environmentObject(vm)
        }
    }

    // MARK: Volume

    private var masterVolume: some View {
        let muted = vm.metrics.isMuted
        return Button {
            Task { await vm.sendAction("mute") }
        } label: {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    Label("PC volume", systemImage: muted ? "speaker.slash.fill" : "speaker.wave.3.fill")
                        .font(.headline)
                        .foregroundStyle(palette.text1)
                    Spacer()
                    if muted {
                        Text("Muted").font(.title3.bold()).foregroundStyle(palette.text2)
                    } else {
                        TVValueText(value: TVFormat.whole(vm.metrics.volume), unit: "%", font: .title3)
                    }
                }
                TVLevelBar(fraction: vm.metrics.volume / 100, tint: muted ? palette.text3 : palette.accent, height: 24)
                Text("Swipe left or right to change it. Press to \(muted ? "unmute" : "mute").")
                    .font(.callout)
                    .foregroundStyle(palette.text2)
            }
            .padding(40)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface1)
        }
        .buttonStyle(.card)
        .onMoveCommand { direction in
            switch direction {
            case .left: Task { await vm.adjustMasterVolume(by: -2) }
            case .right: Task { await vm.adjustMasterVolume(by: 2) }
            default: break
            }
        }
        .accessibilityLabel("PC volume")
        .accessibilityValue(muted ? "Muted" : "\(Int(vm.metrics.volume)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: Task { await vm.adjustMasterVolume(by: 2) }
            case .decrement: Task { await vm.adjustMasterVolume(by: -2) }
            @unknown default: break
            }
        }
    }

    // MARK: Transport

    private var transport: some View {
        let playing = vm.audioSessions.first { $0.isActive == true && $0.pid != 0 }
        return VStack(alignment: .leading, spacing: 8) {
            TVSectionTitle("Now playing", subtitle: playing.map { "\($0.title) is playing on \(vm.metrics.hostname)." }
                           ?? "Media keys for whatever plays on \(vm.metrics.hostname). Play/Pause on the Siri Remote works too.")
            HStack(spacing: 32) {
                Button { Task { await vm.sendAction("media_prev") } } label: { Label("Previous", systemImage: "backward.fill") }
                    .buttonStyle(.bordered)
                Button { Task { await vm.sendAction("media_play_pause") } } label: { Label("Play or pause", systemImage: "playpause.fill") }
                    .buttonStyle(.bordered)
                Button { Task { await vm.sendAction("media_next") } } label: { Label("Next", systemImage: "forward.fill") }
                    .buttonStyle(.bordered)
            }
            .padding(.vertical, TVLayout.liftRoom)
            .focusSection()
        }
    }

    // MARK: Mixer

    @ViewBuilder
    private var mixer: some View {
        VStack(alignment: .leading, spacing: 24) {
            TVSectionTitle("Apps", subtitle: vm.audioSessions.isEmpty ? nil : "Swipe left or right on an app to change its volume. Press it for mute and speakers.")
            if vm.audioSessions.isEmpty {
                Text("No app is making sound on \(vm.metrics.hostname) right now.")
                    .font(.callout)
                    .foregroundStyle(palette.text2)
            } else {
                // Like Windows Task Manager: apps, then background processes, then Windows.
                ForEach(OrbitAudioSessionKind.groups(vm.audioSessions, kind: \.kind)) { group in
                    if group.kind != nil {
                        Text(group.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(palette.text2)
                            .padding(.top, 12)
                    }
                    ForEach(group.sessions) { session in
                        TVMixerRow(session: session) { editing = session }
                    }
                }
            }
        }
        .focusSection()
    }
}

/// One app in the mixer: its icon, name and output, and its volume as a bar the remote changes directly.
struct TVMixerRow: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    let session: TVAudioSession
    var onOpen: () -> Void
    @Environment(\.orbitPalette) private var palette

    private var detail: String {
        let output = session.outputDeviceName ?? "Windows default output"
        return session.isActive == true ? "Playing · \(output)" : output
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 32) {
                OrbitAppIconView(store: vm.appIcons, iconID: session.iconID, size: 72, dimmed: session.isMuted) {
                    Image(systemName: session.pid == 0 ? "speaker.wave.2" : "app")
                        .font(.system(size: 36))
                        .foregroundStyle(palette.text3)
                        .frame(width: 72, height: 72)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.title)
                        .font(.headline)
                        .foregroundStyle(palette.text1)
                        .lineLimit(1)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                }
                .frame(width: 620, alignment: .leading)
                TVLevelBar(fraction: session.volume / 100, tint: session.isMuted ? palette.text3 : palette.accent)
                Group {
                    if session.isMuted {
                        Text("Muted").font(.callout.weight(.semibold)).foregroundStyle(palette.text2)
                    } else {
                        TVValueText(value: TVFormat.whole(session.volume), unit: "%", font: .headline)
                    }
                }
                .frame(width: 130, alignment: .trailing)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity)
            .background(palette.surface1)
        }
        .buttonStyle(.card)
        .onMoveCommand { direction in
            switch direction {
            case .left: Task { await vm.adjustAppVolume(session, by: -5) }
            case .right: Task { await vm.adjustAppVolume(session, by: 5) }
            default: break
            }
        }
        .accessibilityLabel(session.title)
        .accessibilityValue(session.isMuted ? "Muted" : "\(Int(session.volume)) percent, \(detail)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: Task { await vm.adjustAppVolume(session, by: 5) }
            case .decrement: Task { await vm.adjustAppVolume(session, by: -5) }
            @unknown default: break
            }
        }
    }
}

/// One app's sound: mute, and which of the PC's outputs it plays on.
struct TVAudioAppPage: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    let sessionID: String
    var onDone: () -> Void
    @Environment(\.orbitPalette) private var palette

    private var session: TVAudioSession? { vm.audioSessions.first { $0.id == sessionID } }

    var body: some View {
        ZStack {
            palette.bg0.ignoresSafeArea()
            if let session {
                ScrollView {
                    VStack(alignment: .leading, spacing: 40) {
                        HStack(alignment: .center, spacing: 32) {
                            TVSectionTitle(session.title, subtitle: session.detail)
                            Button(session.isMuted ? "Unmute" : "Mute") { Task { await vm.toggleAppMute(session) } }
                                .buttonStyle(.bordered)
                            Button("Done", action: onDone)
                                .buttonStyle(.bordered)
                        }
                        .focusSection()
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Plays on")
                                .font(.headline)
                                .foregroundStyle(palette.text1)
                            if !vm.audioRoutingAvailable && !vm.isDemoMode {
                                Text("This PC can't move single apps to another output. Choose the Windows default below the mixer instead.")
                                    .font(.callout)
                                    .foregroundStyle(palette.text2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(vm.audioOutputs) { device in
                                let selected = session.outputDeviceID == device.id || session.outputDeviceName == device.name
                                Button {
                                    Task { await vm.routeAppAudio(session, to: device.id) }
                                } label: {
                                    HStack(spacing: 24) {
                                        Image(systemName: selected ? "checkmark" : TVAudioDevices.symbol(device.name))
                                            .frame(width: 44)
                                        Text(device.name)
                                            .lineLimit(2)
                                        Spacer(minLength: 0)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.bordered)
                                .disabled(!vm.audioRoutingAvailable && !vm.isDemoMode)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                        .focusSection()
                    }
                    .padding(.vertical, 60)
                    .frame(maxWidth: 1400, alignment: .leading)
                }
            } else {
                TVEmptyState(symbol: "speaker.slash", title: "This app stopped playing", message: "It's no longer in the PC's mixer.") {
                    Button("Done", action: onDone).buttonStyle(.bordered)
                }
            }
        }
        .onExitCommand(perform: onDone)
    }
}

enum TVAudioDevices {
    static func symbol(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("tv") || lower.contains("oled") || lower.contains("hdmi") || lower.contains("displayport") { return "tv" }
        if lower.contains("headset") || lower.contains("arctis") || lower.contains("headphone") { return "headphones" }
        if lower.contains("mic") { return "mic" }
        return "hifispeaker"
    }
}

// MARK: - Windows' default output and input (PC Companion 4.6.0+)

struct TVDefaultAudioDevicesSection: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @StateObject private var model = OrbitAudioDefaultsController()
    @Environment(\.orbitPalette) private var palette

    private var isLive: Bool { vm.metrics.isOnline && !vm.isDemoMode }

    private var subtitle: String {
        if let error = model.error { return error }
        if model.olderAgent { return "Update the PC Companion to 4.6.0 or later to choose the default output and input here." }
        return "What Windows plays on and listens to. Calls move too."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 24) {
                TVSectionTitle("Speakers and microphone", subtitle: subtitle)
                if model.isLoading || model.changing != nil { ProgressView() }
            }
            if let devices = model.devices {
                HStack(alignment: .top, spacing: 48) {
                    ForEach(OrbitAudioFlow.allCases) { flow in
                        VStack(alignment: .leading, spacing: 16) {
                            Text(flow.title)
                                .font(.headline)
                                .foregroundStyle(palette.text1)
                            if devices.devices(flow).isEmpty {
                                Text(flow.emptyText).font(.callout).foregroundStyle(palette.text2)
                            }
                            ForEach(devices.devices(flow)) { device in
                                Button {
                                    if vm.isDemoMode { model.chooseDemo(device, flow: flow); return }
                                    Task { await model.choose(device, flow: flow, { try vm.client() }) }
                                } label: {
                                    HStack(spacing: 24) {
                                        Image(systemName: device.isDefault ? "checkmark" : flow.symbol)
                                            .frame(width: 44)
                                        Text(device.name)
                                            .lineLimit(2)
                                        Spacer(minLength: 0)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.bordered)
                                .disabled(model.changing != nil || (!isLive && !vm.isDemoMode))
                                .accessibilityAddTraits(device.isDefault ? .isSelected : [])
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .focusSection()
                    }
                }
            }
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
