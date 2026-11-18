import SwiftUI
import UIKit

/// Remote › Keyboard: a text editor and Send, special keys in the keyboard's accessory bar (Esc Tab Win ⌫ ⏎) and,
/// while the system keyboard is hidden, the same keys plus Space as a 3 × 2 grid. "Paste from iPhone" puts this
/// iPhone's clipboard text on the PC's clipboard (the same send as PC › Clipboard).
struct KeyboardMode: View {
    @ObservedObject var vm: OrbitViewModel
    var gutter: CGFloat
    var showToast: (String) -> Void

    @Environment(\.orbitPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var editorFocused: Bool
    @State private var text = ""
    @State private var controlsHeight: CGFloat = 0
    @State private var isPasting = false

    private struct Key: Identifiable {
        let title: String
        let symbol: String?
        let code: String
        let spoken: String
        var id: String { code }
    }

    private static let accessoryKeys = [
        Key(title: "Esc", symbol: nil, code: "ESC", spoken: "Escape"),
        Key(title: "Tab", symbol: nil, code: "TAB", spoken: "Tab"),
        Key(title: "Win", symbol: nil, code: "WIN", spoken: "Windows key"),
        Key(title: "Delete", symbol: "delete.left", code: "BACKSPACE", spoken: "Backspace"),
        Key(title: "Return", symbol: "return", code: "ENTER", spoken: "Enter")
    ]

    private static let gridKeys = [
        Key(title: "Esc", symbol: nil, code: "ESC", spoken: "Escape"),
        Key(title: "Tab", symbol: nil, code: "TAB", spoken: "Tab"),
        Key(title: "Win", symbol: nil, code: "WIN", spoken: "Windows key"),
        Key(title: "Space", symbol: nil, code: "SPACE", spoken: "Space"),
        Key(title: "Delete", symbol: "delete.left", code: "BACKSPACE", spoken: "Backspace"),
        Key(title: "Return", symbol: "return", code: "ENTER", spoken: "Enter")
    ]

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: OrbitSpacing.item) {
                    editor
                        .frame(height: max(120, proxy.size.height - controlsHeight - OrbitSpacing.item - 16))
                    controls
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
                }
                .frame(maxWidth: 700)
                .padding(.horizontal, gutter)
                .padding(.top, 4)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                ForEach(Self.accessoryKeys) { key in
                    Button { press(key) } label: {
                        if let symbol = key.symbol {
                            Image(systemName: symbol)
                        } else {
                            Text(key.title)
                        }
                    }
                    .orbitToolbarIcon()
                    .accessibilityLabel(key.spoken)
                }
                Spacer()
                Button("Done") { editorFocused = false }
                    .fontWeight(.semibold)
            }
        }
    }

    // MARK: Editor

    private var editor: some View {
        let shape = RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous)
        return TextEditor(text: $text)
            .focused($editorFocused)
            .font(.orbitBody)
            .foregroundStyle(palette.text1)
            .scrollContentBackground(.hidden)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(palette.surface1, in: shape)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Type here, then Send")
                        .font(.orbitBody)
                        .foregroundStyle(palette.text3)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 18)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("Text to send to the PC")
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: OrbitSpacing.m) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: OrbitSpacing.item) {
                    pasteButton
                    Spacer(minLength: 8)
                    sendButton
                }
                VStack(spacing: OrbitSpacing.xs) {
                    sendButton.frame(maxWidth: .infinity)
                    pasteButton
                }
            }
            if !editorFocused {
                keyGrid
            }
        }
    }

    private var sendButton: some View {
        Button(action: send) {
            Label("Send", systemImage: "paperplane.fill")
        }
        .buttonStyle(OrbitPrimaryButtonStyle(size: .compact, fullWidth: false))
        .disabled(text.isEmpty)
    }

    /// The system paste button: no paste prompt, and only text the user chose to paste ever leaves the phone.
    private var pasteButton: some View {
        PasteButton(payloadType: String.self) { values in
            let pasted = values.joined(separator: "\n")
            Task { @MainActor in await sendClipboard(pasted) }
        }
        .labelStyle(.titleAndIcon)
        .buttonBorderShape(.capsule)
        // Dark: a neutral capsule; light mode needs a darker fill for the system's white label.
        .tint(palette.isDark ? palette.surface3 : palette.text2)
        .disabled(isPasting)
        .accessibilityHint("Puts the text on your iPhone's clipboard onto the PC's clipboard")
    }

    private var keyGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: OrbitSpacing.xs),
                            count: dynamicTypeSize.isAccessibilitySize ? 2 : 3)
        return LazyVGrid(columns: columns, spacing: OrbitSpacing.xs) {
            ForEach(Self.gridKeys) { key in
                Button { press(key) } label: {
                    if let symbol = key.symbol {
                        Label(key.title, systemImage: symbol).labelStyle(.iconOnly)
                    } else {
                        Text(key.title)
                    }
                }
                .buttonStyle(OrbitSecondaryButtonStyle(size: .compact, fullWidth: true))
                .accessibilityLabel(key.spoken)
            }
        }
    }

    // MARK: Actions

    private func press(_ key: Key) {
        guard vm.metrics.isOnline else { return }
        OrbitHaptics.tap()
        Task { await vm.sendKeyboardInput(key: key.code) }
    }

    private func send() {
        guard vm.metrics.isOnline, !text.isEmpty else { return }
        let value = text
        text = ""
        OrbitHaptics.tap()
        Task { await vm.sendKeyboardInput(text: value) }
    }

    private func sendClipboard(_ pasted: String) async {
        guard !pasted.isEmpty else { showToast("Your iPhone's clipboard has no text."); return }
        if vm.isDemoMode { showToast("Demo mode: nothing is sent to a PC."); return }
        guard vm.metrics.isOnline else { return }
        guard OrbitClipboardTransfer.fitsLimit(pasted) else { showToast("That text is too long for the PC clipboard."); return }
        isPasting = true
        defer { isPasting = false }
        do {
            try await OrbitClipboardTransfer.sendToPC(pasted, vm: vm)
            OrbitHaptics.success()
            showToast("On the PC clipboard. Press Ctrl+V on the PC to paste.")
        } catch {
            OrbitHaptics.error()
            showToast(error.localizedDescription)
        }
    }
}
