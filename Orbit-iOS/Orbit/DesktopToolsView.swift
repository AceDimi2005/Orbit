import SwiftUI
import UIKit

private struct ClipboardPayload: Decodable {
    let text: String
    let available: Bool
}

private struct ClipboardWritePayload: Encodable { let text: String }
private struct DesktopActionReply: Decodable { let status: String }

/// Puts text on the PC's clipboard (`PUT /api/clipboard`): PC › Clipboard and Remote › Keyboard's paste use it.
enum OrbitClipboardTransfer {
    /// The agent takes at most 1 MB of UTF-16 text, without NUL characters.
    static func fitsLimit(_ text: String) -> Bool { text.utf16.count * 2 + 2 <= 1_048_576 && !text.contains("\0") }

    @MainActor
    static func sendToPC(_ text: String, vm: OrbitViewModel) async throws {
        try await sendToPC(text, client: vm.companionClient())
    }

    static func sendToPC(_ text: String, client: OrbitAPIClient) async throws {
        let _: DesktopActionReply = try await client.send("/api/clipboard", method: "PUT", body: ClipboardWritePayload(text: text))
    }
}

/// Clipboard access always follows a visible user action. There is no timer,
/// background pasteboard read, or automatic PC-to-phone synchronization.
struct ClipboardView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var text = ""
    @State private var isBusy = false
    @State private var status: String?
    @State private var error: String?
    @State private var operation: Task<Void, Never>?
    @Environment(\.orbitPalette) private var palette

    private var fitsLimit: Bool { OrbitClipboardTransfer.fitsLimit(text) }
    private var canUsePC: Bool { !vm.isDemoMode && vm.metrics.isOnline && !isBusy }

    var body: some View {
        List {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 170, maxHeight: 280)
                    .font(.orbitBody)
                    .foregroundStyle(palette.text1)
                    .scrollContentBackground(.hidden)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityLabel("Clipboard text")
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Get text from the PC, or type or paste it here.")
                                .font(.orbitBody)
                                .foregroundStyle(palette.text3)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
            } header: {
                PCSubpageHeader("Text")
            } footer: {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        countText
                        Spacer(minLength: 8)
                        clearButton
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        countText
                        clearButton
                    }
                }
            }
            .orbitRow()

            Section {
                rowButton("Get text from PC", systemImage: "arrow.down.doc", enabled: canUsePC) { readPC() }
                rowButton(text.isEmpty ? "Clear the PC clipboard" : "Send text to PC", systemImage: "arrow.up.doc",
                          enabled: canUsePC && fitsLimit) { sendToPC() }
            } header: {
                PCSubpageHeader("PC")
            } footer: {
                Text("Clipboard access always follows a tap. Orbit never reads or syncs the clipboard in the background.")
            }
            .orbitRow()

            Section {
                OrbitListRow("Paste from iPhone", systemImage: "iphone", showsChevron: false) {
                    PasteButton(payloadType: String.self) { values in
                        text = values.joined(separator: "\n")
                        status = "Pasted from iPhone."
                        error = nil
                    }
                    .labelStyle(.titleOnly)
                    .buttonBorderShape(.capsule)
                    .tint(palette.isDark ? palette.surface3 : palette.text2)
                    .disabled(isBusy)
                }
                .listRowInsets(EdgeInsets())
                rowButton("Copy to iPhone", systemImage: "doc.on.doc", enabled: !text.isEmpty && fitsLimit && !isBusy) {
                    UIPasteboard.general.string = text
                    status = "Copied to iPhone."
                    error = nil
                }
            } header: {
                PCSubpageHeader("iPhone")
            }
            .orbitRow()

            if vm.isDemoMode {
                Section { PCSubpageMessage(text: "Demo · connect your PC to use its clipboard.") }.orbitRow()
            }
            if isBusy {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Syncing…").font(.orbitSubhead).foregroundStyle(palette.text2)
                    }
                }
                .orbitRow()
            }
            if let status { Section { PCSubpageMessage(text: status, kind: .success) }.orbitRow() }
            if let error { Section { PCSubpageMessage(text: error, kind: .error) }.orbitRow() }
        }
        .pcSubpageList(title: "Clipboard")
        .onChange(of: vm.connectionID) { _, _ in clearScreen() }
        .onDisappear { clearScreen() }
    }

    private var countText: some View {
        Text("\(text.count.formatted()) characters")
    }

    @ViewBuilder
    private var clearButton: some View {
        if !text.isEmpty {
            Button("Clear", role: .destructive) { text = ""; status = nil }
                .font(.orbitFootnote.weight(.semibold))
                .foregroundStyle(palette.danger)
                .frame(minHeight: OrbitSpacing.minTapTarget)
                .disabled(isBusy)
        }
    }

    private func rowButton(_ title: String, systemImage: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            OrbitListRow(title, systemImage: systemImage, showsChevron: false)
        }
        .buttonStyle(OrbitRowButtonStyle())
        .listRowInsets(EdgeInsets())
        .disabled(!enabled)
    }

    private func readPC() {
        guard canUsePC else { return }
        let generation = vm.connectionID
        let client: OrbitAPIClient
        do { client = try vm.companionClient() }
        catch { self.error = error.localizedDescription; return }
        isBusy = true; status = nil; error = nil
        operation = Task { @MainActor in
            do {
                let result: ClipboardPayload = try await client.get("/api/clipboard")
                guard !Task.isCancelled, generation == vm.connectionID else { return }
                text = result.text
                status = result.available ? "PC text loaded. Tap Copy to iPhone to put it on your phone's clipboard." : "The PC clipboard does not contain text."
            } catch {
                guard !Task.isCancelled, generation == vm.connectionID else { return }
                self.error = error.localizedDescription
            }
            if generation == vm.connectionID { isBusy = false; operation = nil }
        }
    }

    private func sendToPC() {
        guard canUsePC, fitsLimit else { return }
        let generation = vm.connectionID
        let payload = ClipboardWritePayload(text: text)
        let client: OrbitAPIClient
        do { client = try vm.companionClient() }
        catch { self.error = error.localizedDescription; return }
        isBusy = true; status = nil; error = nil
        operation = Task { @MainActor in
            do {
                try await OrbitClipboardTransfer.sendToPC(payload.text, client: client)
                guard !Task.isCancelled, generation == vm.connectionID else { return }
                status = payload.text.isEmpty ? "PC clipboard cleared." : "Text sent to the PC clipboard."
            } catch {
                guard !Task.isCancelled, generation == vm.connectionID else { return }
                self.error = error.localizedDescription
            }
            if generation == vm.connectionID { isBusy = false; operation = nil }
        }
    }

    private func clearScreen() {
        operation?.cancel(); operation = nil
        text = ""; status = nil; error = nil; isBusy = false
    }
}

private struct AudioMixerSession: Codable, Identifiable {
    let id: String
    let pid: Int
    let name: String
    var volume: Double
    var isMuted: Bool
    var processCreateTime: Double?
    var outputDeviceID: String?
    var outputDeviceName: String?
    /// Agent 4.4+: the name Windows' own mixer shows, whether a stream plays right now,
    /// the Task Manager group (app, background, system) and the icon.
    var displayName: String? = nil
    var isActive: Bool? = nil
    var kind: String? = nil
    var iconID: String? = nil

    var title: String {
        guard let displayName, !displayName.isEmpty else { return name }
        return displayName
    }

    var detail: String {
        if pid == 0 { return "Windows system sounds" }
        return title == name ? "PID \(pid)" : "\(name) · PID \(pid)"
    }
}

private struct AudioOutputDevice: Decodable, Identifiable { let id: String; let name: String }
private struct AudioOutputsReply: Decodable {
    let devices: [AudioOutputDevice]
    let routingAvailable: Bool
    let routingUnavailableReason: String?
}
private struct AudioRouteChange: Encodable { let id: String; let expectedCreateTime: Double; let deviceID: String }
private struct AudioRouteReply: Decodable { let status: String; let pid: Int; let deviceID: String }

private struct AudioSessionsReply: Decodable {
    let sessions: [AudioMixerSession]
    let available: Bool
}

private struct AudioSessionChange: Encodable {
    let id: String
    var volume: Double?
    var isMuted: Bool?
}

private struct AudioSessionReply: Decodable {
    let status: String
    let session: AudioMixerSession
}

/// One worker serializes changes across sessions. Pending slider positions are
/// replaced with the newest value; mute and volume updates merge instead of
/// cancelling one another. Each request captures the original PC's TLS client.
@MainActor
private final class AudioMixerModel: ObservableObject {
    @Published private(set) var sessions: [AudioMixerSession] = []
    @Published private(set) var isLoading = false
    @Published private(set) var sendingIDs: Set<String> = []
    @Published private(set) var error: String?
    @Published private(set) var updated: Date?
    @Published private(set) var outputs: [AudioOutputDevice] = []
    @Published private(set) var routingAvailable = false
    @Published private(set) var routingReason: String?
    @Published private(set) var routingSessionID: String?
    @Published private(set) var routingStatus: String?
    private var routingTask: Task<Void, Never>?
    private struct Command {
        var body: AudioSessionChange
        let generation: Int
        var revision: Int
        let send: (AudioSessionChange) async throws -> AudioSessionReply
    }
    private var pending: [String: Command] = [:]
    private var order: [String] = []
    private var revisions: [String: Int] = [:]
    private var changed: [String: Date] = [:]
    private var dragging: Set<String> = []
    private var worker: Task<Void, Never>?
    private var lifetime = 0

    func refresh(_ vm: OrbitViewModel) async {
        if vm.isDemoMode {
            if sessions.isEmpty {
                sessions = [
                    AudioMixerSession(id: "demo-1", pid: 4100, name: "Example Game", volume: 80, isMuted: false, processCreateTime: 1, outputDeviceID: "out-1", outputDeviceName: "Speakers (Realtek Audio)", isActive: true, kind: "app"),
                    AudioMixerSession(id: "demo-2", pid: 5210, name: "Voice Chat", volume: 65, isMuted: false, processCreateTime: 2, outputDeviceID: "out-2", outputDeviceName: "Headset Earphone", isActive: false, kind: "app"),
                    AudioMixerSession(id: "demo-3", pid: 6320, name: "Music Player", volume: 45, isMuted: false, processCreateTime: 3, outputDeviceID: "out-1", outputDeviceName: "Speakers (Realtek Audio)", isActive: true, kind: "background"),
                    AudioMixerSession(id: "demo-4", pid: 0, name: "System sounds", volume: 100, isMuted: false, processCreateTime: nil, outputDeviceID: "out-1", outputDeviceName: "Speakers (Realtek Audio)", isActive: false, kind: "system")
                ]
                outputs = [
                    AudioOutputDevice(id: "out-1", name: "Speakers (Realtek Audio)"),
                    AudioOutputDevice(id: "out-2", name: "Headset Earphone")
                ]
                routingAvailable = true
                updated = Date()
            }
            return
        }
        // A slider in use keeps its row where it is: the agent's order can change between polls.
        guard !isLoading, dragging.isEmpty, vm.metrics.isOnline else { return }
        let generation = vm.connectionID
        let currentLifetime = lifetime
        let initialRevisions = revisions
        isLoading = true
        defer { if lifetime == currentLifetime { isLoading = false } }
        do {
            let client = try vm.companionClient()
            let reply: AudioSessionsReply = try await client.get("/api/audio/sessions")
            guard !Task.isCancelled, generation == vm.connectionID, lifetime == currentLifetime else { return }
            guard reply.available else {
                error = "Windows audio sessions are unavailable. Check the active playback device."
                return
            }
            var seen = Set<String>()
            sessions = reply.sessions.filter {
                $0.volume.isFinite && (0...100).contains($0.volume) && seen.insert($0.id).inserted
            }.map { fetched in
                guard let local = sessions.first(where: { $0.id == fetched.id }) else { return fetched }
                let keepLocal = dragging.contains(fetched.id) || sendingIDs.contains(fetched.id)
                    || revisions[fetched.id] != initialRevisions[fetched.id]
                    || Date().timeIntervalSince(changed[fetched.id] ?? .distantPast) < 1.5
                guard keepLocal else { return fetched }
                var result = fetched
                result.volume = local.volume; result.isMuted = local.isMuted
                return result
            }
            updated = Date()
            if sendingIDs.isEmpty { error = nil }
            do {
                let available: AudioOutputsReply = try await client.get("/api/audio/outputs")
                guard !Task.isCancelled, generation == vm.connectionID, lifetime == currentLifetime else { return }
                outputs = available.devices
                routingAvailable = available.routingAvailable
                routingReason = available.routingUnavailableReason
            } catch {
                guard !Task.isCancelled, generation == vm.connectionID, lifetime == currentLifetime else { return }
                routingAvailable = false
                routingReason = "Per-app output selection is unavailable. Update Orbit Agent, or use Windows Settings → System → Sound → Volume mixer."
            }
        } catch {
            guard !Task.isCancelled, generation == vm.connectionID, lifetime == currentLifetime else { return }
            self.error = error.localizedDescription
        }
    }

    func setDragging(_ id: String, _ active: Bool) {
        if active { dragging.insert(id) } else { dragging.remove(id); changed[id] = Date() }
    }

    func setVolume(_ vm: OrbitViewModel, id: String, volume: Double) {
        guard volume.isFinite else { return }
        let value = min(100, max(0, volume)).rounded()
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].volume = value
        enqueue(vm, id: id, volume: value)
    }

    func toggleMute(_ vm: OrbitViewModel, id: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].isMuted.toggle()
        enqueue(vm, id: id, muted: sessions[index].isMuted)
    }

    func route(_ vm: OrbitViewModel, session: AudioMixerSession, outputID: String) {
        guard routingAvailable, routingSessionID == nil, !vm.isDemoMode, vm.metrics.isOnline,
              session.pid > 0, let created = session.processCreateTime, created.isFinite, created > 0 else { return }
        let generation = vm.connectionID, currentLifetime = lifetime
        let client: OrbitAPIClient
        do { client = try vm.companionClient() }
        catch { self.error = error.localizedDescription; return }
        routingSessionID = session.id; routingStatus = nil; error = nil
        let body = AudioRouteChange(id: session.id, expectedCreateTime: created, deviceID: outputID)
        routingTask = Task { [weak self, weak vm] in
            guard let self, let vm else { return }
            defer { if self.lifetime == currentLifetime { self.routingSessionID = nil; self.routingTask = nil } }
            do {
                let _: AudioRouteReply = try await client.send("/api/audio/route", body: body)
                guard !Task.isCancelled, generation == vm.connectionID, self.lifetime == currentLifetime else { return }
                self.routingStatus = "Windows saved this app's output preference. Some apps need playback or the app restarted before audio moves."
                await self.refresh(vm)
            } catch {
                guard !Task.isCancelled, generation == vm.connectionID, self.lifetime == currentLifetime else { return }
                self.error = error.localizedDescription
            }
        }
    }

    private func enqueue(_ vm: OrbitViewModel, id: String, volume: Double? = nil, muted: Bool? = nil) {
        guard !vm.isDemoMode, vm.metrics.isOnline else { return }
        do {
            let client = try vm.companionClient()
            let revision = (revisions[id] ?? 0) + 1
            revisions[id] = revision; changed[id] = Date()
            if var command = pending[id] {
                if let volume { command.body.volume = volume }
                if let muted { command.body.isMuted = muted }
                command.revision = revision
                pending[id] = command
            } else {
                pending[id] = Command(body: AudioSessionChange(id: id, volume: volume, isMuted: muted),
                                      generation: vm.connectionID, revision: revision,
                                      send: { body in try await client.send("/api/audio/session", body: body) })
                order.append(id)
            }
            sendingIDs.insert(id)
            startWorker(vm)
        } catch { self.error = error.localizedDescription }
    }

    private func startWorker(_ vm: OrbitViewModel) {
        guard worker == nil else { return }
        let currentLifetime = lifetime
        worker = Task { [weak self, weak vm] in
            while !Task.isCancelled {
                guard let self, let vm, self.lifetime == currentLifetime, !self.order.isEmpty else { break }
                let id = self.order.removeFirst()
                guard let command = self.pending.removeValue(forKey: id) else { continue }
                guard command.generation == vm.connectionID, !vm.isDemoMode else { break }
                do {
                    let reply = try await command.send(command.body)
                    guard !Task.isCancelled, self.lifetime == currentLifetime, command.generation == vm.connectionID else { break }
                    if self.revisions[id] == command.revision, !self.dragging.contains(id),
                       reply.session.id == id, reply.session.volume.isFinite, (0...100).contains(reply.session.volume),
                       let index = self.sessions.firstIndex(where: { $0.id == id }) {
                        // Only the levels: name, group and icon come from the list.
                        self.sessions[index].volume = reply.session.volume
                        self.sessions[index].isMuted = reply.session.isMuted
                    }
                    self.error = nil
                } catch {
                    guard !Task.isCancelled, self.lifetime == currentLifetime, command.generation == vm.connectionID else { break }
                    self.error = error.localizedDescription
                }
                if self.pending[id] == nil { self.sendingIDs.remove(id) }
                do { try await Task.sleep(for: .milliseconds(80)) } catch { break }
            }
            guard let self, self.lifetime == currentLifetime else { return }
            self.worker = nil
        }
    }

    func reset() {
        lifetime += 1
        worker?.cancel(); worker = nil
        routingTask?.cancel(); routingTask = nil
        sessions = []; error = nil; updated = nil; isLoading = false
        outputs = []; routingAvailable = false; routingReason = nil; routingSessionID = nil; routingStatus = nil
        pending = [:]; order = []; revisions = [:]; changed = [:]; dragging = []; sendingIDs = []
    }
}

struct AudioMixerView: View {
    @ObservedObject var vm: OrbitViewModel
    @StateObject private var mixer = AudioMixerModel()
    @StateObject private var defaults = OrbitAudioDefaultsController()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        List {
            Section {
                RemoteVolumeControl(vm: vm)
                    .padding(.vertical, 4)
            } header: {
                PCSubpageHeader("PC volume")
            } footer: {
                if vm.isDemoMode { Text("Demo · sample apps and devices. Connect your PC to change its audio.") }
            }
            .orbitRow()

            if let error = mixer.error {
                Section { PCSubpageMessage(text: error, kind: .error) }.orbitRow()
            }
            if let status = mixer.routingStatus {
                Section { PCSubpageMessage(text: status, kind: .success, systemImage: "speaker.wave.2") }.orbitRow()
            }

            defaultDevicesSection

            if mixer.sessions.isEmpty {
                Section {
                    if mixer.isLoading {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Reading audio sessions…").font(.orbitSubhead).foregroundStyle(palette.text2)
                        }
                    } else {
                        OrbitEmptyState(icon: "speaker.wave.2", title: "Nothing is playing",
                                        message: "Play audio in any app on the PC to set its volume here.")
                    }
                } header: {
                    PCSubpageHeader("Apps")
                }
                .orbitRow()
            } else {
                // Like Windows Task Manager: apps, then background processes, then Windows.
                let groups = OrbitAudioSessionKind.groups(mixer.sessions, kind: \.kind)
                ForEach(groups) { group in
                    Section {
                        ForEach(group.sessions) { session in sessionRow(session) }
                    } header: {
                        PCSubpageHeader(group.title)
                    } footer: {
                        if group.id == groups.last?.id { mixerFooter }
                    }
                    .orbitRow()
                }
            }
        }
        .pcSubpageList(title: "Audio")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await mixer.refresh(vm) } } label: {
                    if mixer.isLoading { ProgressView() } else { Label("Refresh audio sessions", systemImage: "arrow.clockwise") }
                }
                .orbitToolbarIcon()
                .disabled(mixer.isLoading || vm.isDemoMode || !vm.metrics.isOnline)
            }
        }
        .refreshable {
            await mixer.refresh(vm)
            if !vm.isDemoMode, vm.metrics.isOnline { await defaults.refresh(vm.companionClient) }
        }
        .task(id: vm.connectionID) {
            vm.prepareAppIcons()
            while !Task.isCancelled {
                if scenePhase == .active {
                    await mixer.refresh(vm)
                    if vm.isDemoMode { defaults.showDemo() }
                    // Default devices change rarely: every few polls is enough.
                    else if vm.metrics.isOnline { await defaults.refresh(vm.companionClient, maxAge: 9) }
                    else if defaults.showsDemo { defaults.reset() }
                }
                do { try await Task.sleep(for: .seconds(3)) } catch { break }
            }
        }
        .onChange(of: vm.connectionID) { _, _ in mixer.reset(); defaults.reset() }
        .onDisappear { mixer.reset(); defaults.reset() }
    }

    private var mixerFooter: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let reason = mixer.routingReason { Text(reason) }
            if let updated = mixer.updated {
                Text("Updated \(updated.formatted(date: .omitted, time: .standard))")
            }
        }
    }

    // MARK: Default devices (PC Companion 4.6.0b4+: GET /api/audio/devices, POST /api/audio/default)

    @ViewBuilder
    private var defaultDevicesSection: some View {
        Section {
            if defaults.olderAgent {
                PCSubpageMessage(text: "Update the PC Companion to 4.6.0 or later to choose the default output and input.",
                                 systemImage: "arrow.down.circle")
            } else {
                ForEach(OrbitAudioFlow.allCases) { flow in defaultDeviceRow(flow) }
                if let error = defaults.error {
                    PCSubpageMessage(text: error, kind: .error)
                }
            }
        } header: {
            PCSubpageHeader("Default devices")
        } footer: {
            if !defaults.olderAgent {
                Text("Apps that follow Windows' default switch to the new device. Calls move too, like Windows' quick settings.")
            }
        }
        .orbitRow()
    }

    private func defaultDeviceRow(_ flow: OrbitAudioFlow) -> some View {
        let list = defaults.devices?.devices(flow) ?? []
        let current = defaults.devices?.current(flow)
        let placeholder = defaults.devices == nil ? (defaults.isLoading ? "Reading devices…" : "—") : flow.emptyText
        return Menu {
            ForEach(list) { device in
                Button {
                    OrbitHaptics.selection()
                    if vm.isDemoMode { defaults.chooseDemo(device, flow: flow); return }
                    Task { await defaults.choose(device, flow: flow, vm.companionClient) }
                } label: {
                    if device.isDefault { Label(device.name, systemImage: "checkmark") } else { Text(device.name) }
                }
            }
        } label: {
            OrbitListRow(flow.title, systemImage: flow.symbol, subtitle: current?.name ?? placeholder, showsChevron: false) {
                if defaults.changing == flow {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.glyph)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(OrbitRowButtonStyle())
        .listRowInsets(EdgeInsets())
        .disabled(list.isEmpty || defaults.changing != nil || (!vm.isDemoMode && !vm.metrics.isOnline))
        .accessibilityLabel("Default \(flow.title.lowercased()): \(current?.name ?? placeholder)")
        .accessibilityHint("Choose another device")
    }

    /// "Playing · chrome.exe · PID 22": the status first, truncated at the end.
    private func sessionDetail(_ session: AudioMixerSession) -> String {
        session.isActive == true ? "Playing · \(session.detail)" : session.detail
    }

    private func sessionRow(_ session: AudioMixerSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                OrbitAppIconView(store: vm.appIcons, iconID: session.iconID, size: 32, dimmed: session.isMuted) {
                    OrbitIconBadge(systemName: session.pid == 0 ? "speaker.wave.2.bubble" : "app", tint: palette.text2, size: 32)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title)
                        .font(.orbitBody)
                        .foregroundStyle(palette.text1)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(sessionDetail(session))
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if mixer.sendingIDs.contains(session.id) { ProgressView().controlSize(.mini) }
                Group {
                    if session.isMuted { Text("Muted") } else { Text(verbatim: "\(Int(session.volume)) %") }
                }
                .orbitNumberFont(.row)
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.numericText())
            }
            HStack(spacing: 12) {
                Button {
                    OrbitHaptics.tap()
                    mixer.toggleMute(vm, id: session.id)
                } label: {
                    Label(session.isMuted ? "Unmute \(session.title)" : "Mute \(session.title)",
                          systemImage: session.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                }
                .buttonStyle(OrbitIconButtonStyle(diameter: 36, isActive: session.isMuted))
                .frame(minWidth: 44, minHeight: 44)
                Slider(value: Binding(get: {
                    mixer.sessions.first(where: { $0.id == session.id })?.volume ?? session.volume
                }, set: { mixer.setVolume(vm, id: session.id, volume: $0) }), in: 0...100, step: 1,
                       onEditingChanged: { mixer.setDragging(session.id, $0) })
                    .tint(palette.accent)
                    .accessibilityLabel("Volume for \(session.title)")
            }
            outputLine(session)
        }
        .padding(.vertical, 6)
        // Two buttons in one row: each keeps its own tap.
        .buttonStyle(.borderless)
        .disabled(vm.isDemoMode || !vm.metrics.isOnline)
    }

    private func outputLine(_ session: AudioMixerSession) -> some View {
        HStack(spacing: 8) {
            Label(session.outputDeviceName ?? "Current output", systemImage: "hifispeaker")
                .font(.orbitFootnote)
                .foregroundStyle(palette.text2)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if mixer.routingSessionID == session.id {
                ProgressView().controlSize(.mini)
            } else {
                Menu {
                    Button("System default") { mixer.route(vm, session: session, outputID: "") }
                    ForEach(mixer.outputs) { output in
                        Button(output.name) { mixer.route(vm, session: session, outputID: output.id) }
                    }
                } label: {
                    Text("Change")
                        .font(.orbitSubheadStrong)
                        .foregroundStyle(palette.accentText)
                        .frame(minHeight: OrbitSpacing.minTapTarget)
                        .contentShape(Rectangle())
                }
                .disabled(!mixer.routingAvailable || mixer.routingSessionID != nil || session.pid == 0 || session.processCreateTime == nil)
                .accessibilityLabel("Choose output for \(session.title)")
            }
        }
    }
}
