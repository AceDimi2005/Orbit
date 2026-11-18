import SwiftUI

// "My Buttons" on Apple TV (DESIGN F4): the custom buttons built in Orbit on iPhone, stored on the PC,
// shown as a shelf on the PC tab and run through `OrbitTVViewModel`.
// Feature detection uses `GET /api/capabilities` (404 = an older agent).

@MainActor
final class TVDeckModel: ObservableObject {
    enum Phase: Equatable {
        case idle, loading, ready, unsupported
        case failed(String)
    }

    @Published fileprivate(set) var buttons: [OrbitRemoteDeckButton] = []
    @Published fileprivate(set) var phase: Phase = .idle
    @Published fileprivate(set) var runningButtonID: String?
    @Published var message: String?
    @Published var messageIsError = false
    fileprivate var scope = ""
}

extension OrbitTVViewModel {
    fileprivate var deckScope: String { "\(currentPC?.id ?? "")#\(isDemoMode)" }

    func loadDeck(into model: TVDeckModel, silent: Bool = false) async {
        let scope = deckScope
        if model.scope != scope {
            model.buttons = []
            model.phase = .idle
            model.message = nil
            model.scope = scope
        }
        if isDemoMode {
            model.buttons = OrbitRemoteDeck.demo.buttons
            model.phase = .ready
            return
        }
        guard let pc = currentPC, metrics.isOnline else { return }
        if model.buttons.isEmpty { model.phase = .loading }
        let client: OrbitAPIClient
        do { client = try self.client(for: pc) } catch {
            model.phase = .failed((error as? OrbitError)?.message ?? error.localizedDescription)
            return
        }
        let outcome = await OrbitRemoteDeckService.load(get: { try await client.data($0) }, status: { ($0 as? OrbitError)?.statusCode })
        guard model.scope == scope, deckScope == scope else { return }
        switch outcome {
        case let .deck(deck):
            if model.buttons != deck.buttons { model.buttons = deck.buttons }
            model.phase = .ready
        case .unsupported:
            model.buttons = []
            model.phase = .unsupported
        case let .failed(message):
            if model.buttons.isEmpty {
                model.phase = .failed(message)
            } else if !silent {
                model.message = message
                model.messageIsError = true
            }
        }
    }

    func isDeckButtonLocked(_ button: OrbitRemoteDeckButton, in model: TVDeckModel) -> Bool {
        let index = model.buttons.firstIndex { $0.id == button.id } ?? 0
        return OrbitRemoteDeck.isLocked(index: index, proUnlocked: OrbitProStore.shared.isProUnlocked || isDemoMode)
    }

    func runDeckButton(_ button: OrbitRemoteDeckButton, in model: TVDeckModel) async {
        guard model.runningButtonID == nil, !isDeckButtonLocked(button, in: model) else { return }
        let title = button.displayTitle
        if isDemoMode {
            model.message = "Demo mode: “\(title)” would run on your PC."
            model.messageIsError = false
            statusBanner = "Demo mode: “\(title)” would run on your PC."
            return
        }
        guard let pc = currentPC, metrics.isOnline else {
            model.message = "Your PC is offline. Wake it from the PC tab first."
            model.messageIsError = true
            return
        }
        let scope = deckScope
        let client: OrbitAPIClient
        do { client = try self.client(for: pc) } catch {
            model.message = (error as? OrbitError)?.message ?? error.localizedDescription
            model.messageIsError = true
            return
        }
        model.runningButtonID = button.id
        defer { if model.runningButtonID == button.id { model.runningButtonID = nil } }
        let outcome = await OrbitRemoteDeckService.run(buttonID: button.id, post: { try await client.data($0, method: "POST") },
                                                       status: { ($0 as? OrbitError)?.statusCode })
        guard deckScope == scope else { return }
        switch outcome {
        case let .done(detail):
            let text = detail ?? "“\(title)” ran on \(pc.name)"
            model.message = text
            model.messageIsError = false
            statusBanner = text
            if button.powerAction != nil { metrics.isOnline = false }
        case let .failed(message, missing):
            model.message = message
            model.messageIsError = true
            if missing { await loadDeck(into: model, silent: true) }
        case .unsupported:
            model.phase = .unsupported
            model.message = nil
        }
    }
}

/// "My Buttons" on the PC tab: the buttons built in Orbit on iPhone, one shelf of cards.
struct TVDeckSection: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @StateObject private var deck = TVDeckModel()
    @State private var confirmButton: OrbitRemoteDeckButton?
    @State private var showsPaywall = false
    @Environment(\.orbitPalette) private var palette

    private var loadKey: String { "\(vm.currentPC?.id ?? "")|\(vm.metrics.isOnline)|\(vm.isDemoMode)" }
    private var canRun: Bool { vm.isDemoMode || (vm.metrics.isOnline && vm.currentPC != nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !deck.buttons.isEmpty {
                TVShelf("My Buttons", subtitle: deck.message ?? subtitle, spacing: 40) {
                    ForEach(deck.buttons) { button in
                        card(button)
                    }
                }
            } else if let note {
                TVSectionTitle("My Buttons", subtitle: note)
                    .padding(.top, TVLayout.liftRoom)
                if deck.phase == .ready || deck.phase == .unsupported {
                    // Text under the last focusable view can't be scrolled to: this takes focus so it can be read.
                    Button("Check again") { Task { await vm.loadDeck(into: deck) } }
                        .buttonStyle(.bordered)
                        .padding(.vertical, TVLayout.liftRoom)
                }
            }
        }
        .task(id: loadKey) {
            await vm.loadDeck(into: deck, silent: !deck.buttons.isEmpty)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
                await vm.loadDeck(into: deck, silent: true)
            }
        }
        .confirmationDialog(confirmButton?.confirmationTitle ?? "Run this button?",
                            isPresented: Binding(get: { confirmButton != nil }, set: { if !$0 { confirmButton = nil } }),
                            titleVisibility: .visible) {
            if let button = confirmButton {
                Button(button.confirmationButton, role: button.powerAction == nil || button.powerAction == "sleep" ? nil : .destructive) {
                    confirmButton = nil
                    Task { await vm.runDeckButton(button, in: deck) }
                }
            }
            Button("Cancel", role: .cancel) { confirmButton = nil }
        } message: {
            Text(confirmButton?.confirmationMessage(pcName: vm.metrics.hostname) ?? "")
        }
        .fullScreenCover(isPresented: $showsPaywall) {
            OrbitProUnlockView(accent: palette.accent) { showsPaywall = false }
        }
    }

    private var subtitle: String {
        var text = vm.isDemoMode ? "Sample buttons. Build your own in Orbit on iPhone." : "Built in Orbit on iPhone and stored on your PC."
        if !OrbitProStore.shared.isProUnlocked && !vm.isDemoMode && deck.buttons.count > OrbitRemoteDeck.freeButtonLimit {
            text += " The first \(OrbitRemoteDeck.freeButtonLimit) are free; Orbit Pro unlocks the rest."
        }
        return text
    }

    /// Why there are no buttons, or nil while loading.
    private var note: String? {
        if vm.currentPC == nil && !vm.isDemoMode { return nil }
        if !canRun { return nil }
        switch deck.phase {
        case .unsupported: return OrbitRemoteDeckService.updateAgentMessage
        case let .failed(message): return "Couldn't load your buttons. \(message)"
        case .ready: return "Make buttons in Orbit on your iPhone (mute Discord, save a clip, start OBS and more) and they show up here."
        case .idle, .loading: return nil
        }
    }

    private func card(_ button: OrbitRemoteDeckButton) -> some View {
        let locked = vm.isDeckButtonLocked(button, in: deck)
        let running = deck.runningButtonID == button.id
        return Button {
            if locked {
                showsPaywall = true
            } else if button.needsConfirmation {
                confirmButton = button
            } else {
                Task { await vm.runDeckButton(button, in: deck) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: locked ? "lock" : button.displaySymbol)
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(locked ? palette.text3 : button.tint(fallback: palette.text1))
                Spacer(minLength: 0)
                Text(button.displayTitle)
                    .font(.headline)
                    .foregroundStyle(palette.text1)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                Text(locked ? "Orbit Pro" : (running ? "Running…" : button.subtitle))
                    .font(.callout)
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }
            .padding(28)
            .frame(width: 340, height: 230, alignment: .topLeading)
            .background(palette.surface1)
        }
        .buttonStyle(.card)
        .disabled(!canRun || (deck.runningButtonID != nil && !running))
        .accessibilityHint(button.needsConfirmation ? "Asks before it runs on your PC" : "Runs on your PC")
    }
}
