import AppKit
import Combine
import SwiftUI

// MARK: - Audio mixer

/// Per-app audio mixer: the master volume across the top, then one line per Windows audio session (volume, mute and,
/// when the agent supports it, the output it plays on) beside the PC's output and input devices. Only values the agent
/// reported are shown.
struct MacAudioView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @Environment(\.orbitPalette) private var palette
    /// Sessions whose slider is currently being dragged; auto-refresh pauses while non-empty.
    @State private var draggingIDs: Set<String> = []
    /// Windows' default output and input (PC Companion 4.6.0b4+).
    @StateObject private var defaults = OrbitAudioDefaultsController()
    @State private var choosingID: String?

    private var volumeKnown: Bool { vm.metrics.volumeAvailable != false }

    var body: some View {
        MacPage {
            VStack(alignment: .leading, spacing: 24) {
                if vm.currentPC == nil && !vm.isDemoMode {
                    unpairedState
                } else if !vm.metrics.isOnline {
                    offlineState
                } else {
                    masterCard
                    notices
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 24) {
                            mixer.frame(minWidth: 480, maxWidth: .infinity, alignment: .leading)
                            devicesRail.frame(width: 300, alignment: .leading)
                        }
                        VStack(alignment: .leading, spacing: MacLayout.section) {
                            devicesRail
                            mixer
                        }
                    }
                }
            }
        }
        .task {
            await vm.refreshAudio()
            await refreshDefaults()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(4)) } catch { break }
                guard draggingIDs.isEmpty, vm.audioRoutingSessionID == nil else { continue }
                await vm.refreshAudio()
                await refreshDefaults(maxAge: 10)
            }
        }
        .onChange(of: vm.selectedPCID) { _, _ in
            draggingIDs = []
            defaults.reset()
            Task {
                await vm.refreshAudio()
                await refreshDefaults()
            }
        }
    }

    private func refreshDefaults(maxAge: TimeInterval = 0) async {
        if vm.isDemoMode { defaults.showDemo(); return }
        if defaults.showsDemo { defaults.reset() }  // demo mode just ended
        guard vm.metrics.isOnline else { return }
        await defaults.refresh({ try vm.client() }, maxAge: maxAge)
    }

    private func choose(_ device: OrbitAudioDevice, flow: OrbitAudioFlow) {
        if vm.isDemoMode { defaults.chooseDemo(device, flow: flow); return }
        choosingID = device.id
        Task {
            await defaults.choose(device, flow: flow, { try vm.client() })
            choosingID = nil
        }
    }

    // MARK: Master

    private var isMuted: Bool { vm.metrics.isMuted }
    private var masterValueText: String { volumeKnown ? "\(Int(vm.metrics.volume.rounded()))" : "—" }

    private var masterCard: some View {
        HStack(spacing: 18) {
            Button { Task { await vm.sendAction("mute") } } label: {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .buttonStyle(OrbitIconButtonStyle(diameter: 44, isActive: isMuted))
            .disabled(!volumeKnown)
            .help(isMuted ? "Unmute the PC (⌘⇧M)" : "Mute the PC (⌘⇧M)")
            .accessibilityLabel(isMuted ? "Unmute the PC" : "Mute the PC")
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Master volume").font(.orbitHeadline).foregroundStyle(palette.text1)
                    if isMuted { Text("Muted").font(.orbitSubhead).foregroundStyle(palette.text2) }
                    if !volumeKnown {
                        Text("The PC did not report a volume. Check its default playback device.")
                            .font(.orbitSubhead)
                            .foregroundStyle(palette.text2)
                    }
                }
                Slider(value: Binding(get: { vm.metrics.volume }, set: { vm.setVolume($0) }), in: 0...100) { editing in
                    vm.isDraggingVolume = editing
                }
                .labelsHidden()
                .disabled(!volumeKnown)
                .accessibilityLabel("PC volume")
                .help("⌘⌥↑ and ⌘⌥↓ change the volume from any page")
            }
            OrbitValueText(masterValueText, unit: volumeKnown ? "%" : nil, style: .stat, color: isMuted ? palette.text2 : nil)
                .frame(width: 74, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .orbitCard()
    }

    // MARK: Devices

    private var devicesRail: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let devices = defaults.devices {
                ForEach(OrbitAudioFlow.allCases) { flow in
                    deviceGroup(flow.title) {
                        let list = devices.devices(flow)
                        if list.isEmpty { deviceNote(flow.emptyText) }
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, device in
                            if index > 0 { OrbitListDivider(leadingInset: 42) }
                            defaultDeviceRow(device, flow: flow)
                        }
                    }
                }
                if let error = defaults.error {
                    Text(error).font(.orbitFootnote).foregroundStyle(palette.warning).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                deviceGroup("Outputs") {
                    if vm.audioOutputs.isEmpty {
                        deviceNote(vm.audioUpdated == nil && !vm.isDemoMode ? "Reading playback devices…" : "The PC did not report any playback devices.")
                    }
                    ForEach(Array(vm.audioOutputs.enumerated()), id: \.element.id) { index, output in
                        if index > 0 { OrbitListDivider(leadingInset: 42) }
                        deviceLabel(output.name, symbol: "hifispeaker", isDefault: false, routed: routedCount(output.id))
                    }
                }
                if defaults.olderAgent {
                    Text("Update the PC Companion to 4.6.0 or later to choose the default output and input from here.")
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func deviceGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.orbitSection).foregroundStyle(palette.text1).accessibilityAddTraits(.isHeader).frame(minHeight: 28)
            OrbitListGroup(content: content)
        }
    }

    private func deviceNote(_ text: String) -> some View {
        Text(text)
            .font(.orbitSubhead)
            .foregroundStyle(palette.text2)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func routedCount(_ id: String) -> Int { vm.audioSessions.filter { $0.outputDeviceID == id }.count }

    /// A device like in the Mac's own Sound menu: glyph, name, and a checkmark on Windows' default.
    private func deviceLabel(_ name: String, symbol: String, isDefault: Bool, isChanging: Bool = false, note: String? = nil, routed: Int = 0) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isDefault ? palette.text1 : palette.text2)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.body.weight(isDefault ? .medium : .regular))
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if note != nil || routed > 0 {
                    Text([note, routed > 0 ? "\(routed) \(routed == 1 ? "app plays" : "apps play") here" : nil].compactMap { $0 }.joined(separator: " · "))
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if isChanging {
                ProgressView().controlSize(.small)
            } else if isDefault {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(palette.accent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 40)
        .contentShape(Rectangle())
    }

    private func defaultDeviceRow(_ device: OrbitAudioDevice, flow: OrbitAudioFlow) -> some View {
        Button { choose(device, flow: flow) } label: {
            deviceLabel(device.name, symbol: flow == .output ? "hifispeaker" : "mic", isDefault: device.isDefault, isChanging: choosingID == device.id,
                        note: device.isDefaultCommunication && !device.isDefault ? "Calls" : nil, routed: flow == .output ? routedCount(device.id) : 0)
        }
        .buttonStyle(OrbitRowButtonStyle())
        .allowsHitTesting(!device.isDefault && defaults.changing == nil)
        .help(device.isDefault ? "Windows' default \(flow.title.lowercased())" : "Make this Windows' default \(flow.title.lowercased()) (calls move too)")
        .accessibilityLabel("\(device.name)\(device.isDefault ? ", default" : "")")
    }

    // MARK: Notices

    @ViewBuilder
    private var notices: some View {
        if let error = vm.audioError, !vm.audioSessions.isEmpty {
            MacNotice(title: "Audio problem", message: error, icon: "exclamationmark.triangle.fill", tint: .orange)
        }
        if let status = vm.audioStatus {
            MacNotice(title: "Output changed", message: status, icon: "checkmark.circle.fill", tint: theme.accent)
        }
        if !vm.audioRoutingAvailable, let reason = vm.audioRoutingReason {
            MacNotice(title: "Per-app output routing unavailable", message: reason, icon: "arrow.triangle.branch", tint: theme.secondary)
        }
    }

    // MARK: Sessions

    private var mixer: some View {
        VStack(alignment: .leading, spacing: 10) {
            sessionsHeader
            sessionsContent
        }
    }

    private var anyUnmuted: Bool { vm.audioSessions.contains { !$0.isMuted } }

    private var sessionsHeader: some View {
        MacSectionHeader("Apps") {
            HStack(spacing: 8) {
                if !vm.audioSessions.isEmpty {
                    Button(anyUnmuted ? "Mute all" : "Unmute all") {
                        let target = anyUnmuted
                        for session in vm.audioSessions where session.isMuted != target { vm.toggleAppMute(session) }
                    }
                    .buttonStyle(OrbitTextButtonStyle())
                    .help(anyUnmuted ? "Mute every app" : "Unmute every app")
                }
                if vm.isLoadingAudio { ProgressView().controlSize(.small) }
            }
        }
        .frame(minHeight: 28)
    }

    @ViewBuilder
    private var sessionsContent: some View {
        if vm.audioSessions.isEmpty {
            if let error = vm.audioError {
                MacEmptyState(
                    icon: "exclamationmark.triangle",
                    title: "Audio sessions unavailable",
                    message: error,
                    tint: .orange,
                    actionTitle: "Try again",
                    action: { Task { await vm.refreshAudio() } }
                )
                .macGlass(tint: .orange)
            } else if vm.isLoadingAudio || (vm.audioUpdated == nil && !vm.isDemoMode) {
                loadingCard
            } else {
                MacEmptyState(
                    icon: "speaker.slash",
                    title: "No apps are playing audio",
                    message: "Windows only lists applications with an active audio session. Start playback on the PC and this list fills in automatically.",
                    tint: theme.accent,
                    actionTitle: "Refresh",
                    action: { Task { await vm.refreshAudio() } }
                )
                .macGlass(tint: theme.accent)
            }
        } else {
            // Like Windows Task Manager: apps, then background processes, then Windows.
            VStack(alignment: .leading, spacing: 16) {
                ForEach(OrbitAudioSessionKind.groups(vm.audioSessions, kind: \.kind)) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        if group.kind != nil, group.kind != .app {
                            Text(group.title)
                                .font(.orbitSubhead.weight(.medium))
                                .foregroundStyle(palette.text2)
                        }
                        OrbitListGroup {
                            ForEach(Array(group.sessions.enumerated()), id: \.element.id) { index, session in
                                if index > 0 { OrbitListDivider(leadingInset: 60) }
                                MacAudioclipSessionRow(session: session, draggingIDs: $draggingIDs)
                            }
                        }
                    }
                }
            }
            .animation(OrbitMotion.state, value: vm.audioSessions.map(\.id))
        }
    }

    private var loadingCard: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("Reading audio sessions from \(vm.selectedPCName)…")
                .font(.orbitSubhead)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .macGlass()
    }

    // MARK: Empty states

    private var unpairedState: some View {
        MacEmptyState(
            icon: "desktopcomputer",
            title: "No PC paired",
            message: "Pair a PC, or import the one you already paired on your iPhone, to control its audio from this Mac.",
            tint: theme.accent,
            actionTitle: "Pair or import a PC",
            action: { vm.showSettings(.pcs) }
        )
        .macGlass(tint: theme.accent, elevated: true)
    }

    private var offlineState: some View {
        MacEmptyState(
            icon: "wifi.slash",
            title: "\(vm.selectedPCName) is offline",
            message: vm.connectionError.map { "The audio mixer needs a live connection. \($0)" } ?? "The audio mixer needs a live connection to Orbit PC Companion.",
            tint: .orange,
            actionTitle: vm.isWaking ? "Waking…" : "Retry",
            action: { Task { await vm.refreshMetrics() } }
        )
        .macGlass(tint: .orange)
    }
}

/// One Windows audio session on one line: icon, name with the output it plays on, volume, mute.
private struct MacAudioclipSessionRow: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @Environment(\.orbitPalette) private var palette
    let session: MacAudioSession
    @Binding var draggingIDs: Set<String>
    @State private var hovered = false

    private var symbol: String {
        MacAudioclipIcon.symbol(for: session.name, activeGame: vm.metrics.activeGame, activeProcess: vm.metrics.activeGameProcess)
    }
    private var isRouting: Bool { vm.audioRoutingSessionID == session.id }
    private var canRoute: Bool { vm.audioRoutingAvailable && !vm.audioOutputs.isEmpty }
    private var details: String {
        var parts = [session.pid == 0 ? "Windows system sounds" : session.name]
        if session.pid != 0 { parts.append("PID \(session.pid)") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            OrbitAppIconView(store: vm.appIcons, iconID: session.iconID, size: 32, dimmed: session.isMuted) {
                MacIconBadge(systemName: symbol, tint: theme.accent, size: 32)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(session.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(palette.text1)
                        .lineLimit(1)
                    if session.isActive == true, !session.isMuted {
                        Image(systemName: "waveform")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .accessibilityLabel("Playing")
                    }
                }
                if canRoute { routingMenu } else {
                    Text(session.outputDeviceName ?? details)
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(width: 176, alignment: .leading)
            .help(details)
            Slider(value: Binding(get: { session.volume }, set: { vm.setAppVolume(session, volume: $0) }), in: 0...100) { editing in
                if editing { draggingIDs.insert(session.id) } else { draggingIDs.remove(session.id) }
                vm.setAudioDragging(session.id, editing)
            }
            .controlSize(.small)
            .labelsHidden()
            .opacity(session.isMuted ? 0.45 : 1)
            .accessibilityLabel("\(session.title) volume")
            Text(MacFormat.percent(session.volume))
                .orbitNumberFont(.row)
                .foregroundStyle(session.isMuted ? palette.text3 : palette.text2)
                .contentTransition(.numericText())
                .frame(width: 42, alignment: .trailing)
            muteButton
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .background(hovered ? palette.surface2.opacity(0.5) : .clear)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(session.title), \(MacFormat.percent(session.volume))\(session.isMuted ? ", muted" : "")")
    }

    /// The output this app plays on, as the row's second line; click it to move the app to another device.
    private var routingMenu: some View {
        Menu {
            ForEach(vm.audioOutputs) { output in
                Button {
                    Task { await vm.routeApp(session, to: output.id) }
                } label: {
                    if output.id == session.outputDeviceID { Label(output.name, systemImage: "checkmark") } else { Text(output.name) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(isRouting ? "Moving…" : (session.outputDeviceName ?? "Choose output"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(.orbitFootnote)
            .foregroundStyle(palette.text2)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(vm.audioRoutingSessionID != nil)
        .help("Play this app on another device")
        .accessibilityLabel("Output device for \(session.title)")
    }

    private var muteButton: some View {
        Button {
            vm.toggleAppMute(session)
        } label: {
            Image(systemName: session.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        }
        .buttonStyle(OrbitIconButtonStyle(diameter: 28, isActive: session.isMuted))
        .help(session.isMuted ? "Unmute \(session.title)" : "Mute \(session.title)")
        .accessibilityLabel(session.isMuted ? "Unmute \(session.title)" : "Mute \(session.title)")
    }
}

/// Icon heuristics for audio sessions (names only; nothing is inferred about readings).
private enum MacAudioclipIcon {
    static func symbol(for name: String, activeGame: String?, activeProcess: String?) -> String {
        let lower = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.isEmpty else { return "app.fill" }
        if let game = activeGame?.lowercased(), !game.isEmpty, lower.contains(game) || game.contains(lower) { return "gamecontroller.fill" }
        if let process = activeProcess?.lowercased(), !process.isEmpty, lower.contains(process) || process.contains(lower) { return "gamecontroller.fill" }
        if matches(lower, ["chrome", "firefox", "edge", "safari", "brave", "opera", "vivaldi", "browser"]) { return "globe" }
        if matches(lower, ["spotify", "music", "itunes", "tidal", "deezer", "foobar", "winamp", "vlc", "player"]) { return "music.note" }
        if matches(lower, ["discord", "teamspeak", "slack", "teams", "zoom", "skype", "voice", "chat"]) { return "bubble.left.and.bubble.right.fill" }
        if matches(lower, ["steam", "game", "epic", "riot", "battle.net", "launcher", "ubisoft", "gog"]) { return "gamecontroller.fill" }
        if matches(lower, ["system sounds", "system"]) { return "speaker.wave.2.fill" }
        return "app.fill"
    }

    private static func matches(_ value: String, _ needles: [String]) -> Bool {
        needles.contains { value.contains($0) }
    }
}

// MARK: - Shared clipboard

/// Text clipboard shared with the PC. Nothing is polled: every transfer is a
/// button press, and the editor doubles as a scratch pad.
struct MacClipboardView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette
    @Environment(\.macTheme) private var theme
    @AppStorage("mac.clipboardMono") private var monospaced = false
    @State private var macSnapshot: MacAudioclipPasteboardSnapshot?

    /// Mirrors `clipboardFitsLimit`: UTF-16 bytes plus terminator, 1 MiB cap.
    private static let limitBytes: Int64 = 1_048_576
    private var usedBytes: Int64 { Int64(vm.clipboardText.utf16.count) * 2 + 2 }
    private var canTalkToPC: Bool { vm.metrics.isOnline && !vm.isDemoMode && !vm.isClipboardBusy }
    private var editorFont: Font { monospaced ? .system(.body, design: .monospaced) : .system(.body) }
    private var previewFont: Font { monospaced ? .system(.callout, design: .monospaced) : .system(.callout) }

    var body: some View {
        MacPage {
            VStack(alignment: .leading, spacing: 16) {
                if vm.currentPC == nil && !vm.isDemoMode {
                    unpairedState
                } else if !vm.metrics.isOnline {
                    offlineState
                } else {
                    if let error = vm.clipboardError {
                        MacNotice(title: "Clipboard problem", message: error, icon: "exclamationmark.triangle.fill", tint: .orange)
                    }
                    if let status = vm.clipboardStatus {
                        MacNotice(title: "Clipboard", message: status, icon: "checkmark.circle.fill", tint: theme.accent)
                    }
                    editorCard
                    macPreviewCard
                }
            }
        }
        .onAppear { refreshMacPreview() }
        .onChange(of: vm.selectedPCID) { _, _ in refreshMacPreview() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshMacPreview()
        }
    }

    // MARK: Editor

    private var counterText: String {
        var parts = [
            "\(vm.clipboardText.count.formatted()) characters",
            "\(MacFormat.bytes(usedBytes)) of \(MacFormat.bytes(Self.limitBytes))"
        ]
        if vm.clipboardText.contains("\0") { parts.append("contains a null character") }
        return parts.joined(separator: " · ")
    }

    /// One card like a small editor: what to do with this Mac's clipboard on the left of its bar, the PC on the right.
    private var editorCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { vm.pasteFromMac(); refreshMacPreview() } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                    .help("Replace the text with this Mac's clipboard")
                Button { vm.copyClipboardToMac(); refreshMacPreview() } label: { Label("Copy", systemImage: "doc.on.doc") }
                    .disabled(vm.clipboardText.isEmpty)
                    .help("Copy this text to this Mac's clipboard")
                Button {
                    vm.clipboardText = ""
                    vm.clipboardStatus = nil
                    vm.clipboardError = nil
                } label: { Text("Clear") }
                    .disabled(vm.clipboardText.isEmpty)
                    .help("Clear the editor (the PC's clipboard is not changed)")
                Spacer(minLength: 12)
                if vm.isClipboardBusy { ProgressView().controlSize(.small) }
                Button { Task { await vm.pullClipboard() } } label: { Label("Pull from PC", systemImage: "arrow.down") }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(!canTalkToPC)
                    .help("Load the text on the PC's clipboard (⌘⇧R)")
                Button { Task { await vm.pushClipboard() } } label: { Label("Push to PC", systemImage: "arrow.up") }
                    .buttonStyle(OrbitPrimaryButtonStyle(size: .compact, fullWidth: false))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canTalkToPC || vm.clipboardText.isEmpty || !vm.clipboardFitsLimit)
                    .help(vm.clipboardFitsLimit ? "Send this text to the PC's clipboard (⌘↩)" : "The text exceeds the 1 MB clipboard limit")
            }
            .buttonStyle(OrbitSecondaryButtonStyle(size: .compact))
            .padding(12)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $vm.clipboardText)
                    .font(editorFont)
                    .scrollContentBackground(.hidden)
                    .autocorrectionDisabled()
                    .padding(8)
                    .frame(minHeight: 340)
                    .accessibilityLabel("Shared clipboard text")
                if vm.clipboardText.isEmpty {
                    Text("Type or paste text here, then push it to \(vm.selectedPCName). Pull loads what the PC has copied.")
                        .font(editorFont)
                        .foregroundStyle(palette.text3)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .background(palette.bg0, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 12)
            HStack(spacing: 6) {
                if !vm.clipboardFitsLimit { Image(systemName: "exclamationmark.triangle.fill") }
                Text(counterText).lineLimit(1)
                Spacer(minLength: 8)
                Text(footerNote).foregroundStyle(palette.text3).lineLimit(1)
                Toggle("Monospaced", isOn: $monospaced)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .foregroundStyle(palette.text2)
                    .padding(.leading, 10)
                    .help("Show the text in a monospaced font")
            }
            .font(.orbitFootnote.monospacedDigit())
            .foregroundStyle(vm.clipboardFitsLimit ? palette.text2 : palette.danger)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .orbitCard()
    }

    private var footerNote: String {
        if vm.isDemoMode { return "Pull and Push need your PC" }
        return "Sent only when you ask\(vm.currentPC?.isSecure == true ? " · encrypted" : "")"
    }

    // MARK: Mac pasteboard preview

    private var macPreviewSubtitle: String? {
        guard let snapshot = macSnapshot else { return nil }
        let lines = snapshot.totalLines == 1 ? "1 line" : "\(snapshot.totalLines) lines"
        return "\(snapshot.characters.formatted()) characters · \(lines)"
    }

    private var macPreviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            MacSectionHeader("On this Mac", subtitle: macPreviewSubtitle, icon: "laptopcomputer") {
                Button {
                    refreshMacPreview()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(MacIconButtonStyle(size: 26))
                .help("Re-read the Mac clipboard")
                .accessibilityLabel("Refresh Mac clipboard preview")
            }
            if let snapshot = macSnapshot {
                Text(snapshot.preview.isEmpty ? " " : snapshot.preview)
                    .font(previewFont)
                    .foregroundStyle(palette.text1)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if snapshot.hiddenLines > 0 {
                    Text(snapshot.hiddenLines == 1 ? "+1 more line" : "+\(snapshot.hiddenLines) more lines")
                        .font(.orbitFootnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("The Mac clipboard does not contain text.")
                    .font(.orbitFootnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .macGlass()
    }

    private func refreshMacPreview() {
        guard let text = NSPasteboard.general.string(forType: .string) else {
            macSnapshot = nil
            return
        }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
        macSnapshot = MacAudioclipPasteboardSnapshot(
            preview: lines.prefix(3).joined(separator: "\n"),
            totalLines: lines.count,
            hiddenLines: max(0, lines.count - 3),
            characters: text.count
        )
    }

    // MARK: Empty states

    private var unpairedState: some View {
        MacEmptyState(
            icon: "desktopcomputer",
            title: "No PC paired",
            message: "Pair a PC, or import the one you already paired on your iPhone, to share text between the clipboards.",
            tint: theme.accent,
            actionTitle: "Pair or import a PC",
            action: { vm.showSettings(.pcs) }
        )
        .macGlass(tint: theme.accent, elevated: true)
    }

    private var offlineState: some View {
        MacEmptyState(
            icon: "wifi.slash",
            title: "\(vm.selectedPCName) is offline",
            message: vm.connectionError.map { "The shared clipboard needs a live connection. \($0)" } ?? "The shared clipboard needs a live connection to Orbit PC Companion.",
            tint: .orange,
            actionTitle: vm.isWaking ? "Waking…" : "Retry",
            action: { Task { await vm.refreshMetrics() } }
        )
        .macGlass(tint: .orange)
    }
}

/// First lines of the Mac pasteboard, captured on demand (never polled).
private struct MacAudioclipPasteboardSnapshot {
    let preview: String
    let totalLines: Int
    let hiddenLines: Int
    let characters: Int
}
