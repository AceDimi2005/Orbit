import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

// Everything that helps someone get the Orbit PC Companion onto a Windows PC and connected, shared by onboarding,
// Find my PC and Settings: the requirements, "Send setup link to my PC" (share sheet and QR code), the install steps,
// the "No PC found" checklist and manual setup, which tests the connection before anything is saved.

// MARK: - Links

enum OrbitCompanionLinks {
    /// The PC Companion's download (a .zip with install_orbit.bat).
    static let download = URL(string: "https://github.com/AceDimi2005/Orbit/raw/main/Orbit-Windows-Agent.zip")!
    /// The setup guide (README) the setup link points to: download, install and first pairing.
    static let guide = URL(string: "https://github.com/AceDimi2005/Orbit#readme")!

    static let shareSubject = String(localized: "Set up Orbit PC Companion on this PC")
    static var shareMessage: String {
        String(localized: "Set up Orbit PC Companion on your Windows PC. Guide: \(guide.absoluteString) · Download: \(download.absoluteString)")
    }
}

// MARK: - Requirements

/// What the PC needs, in plain words. Matches install_orbit.bat (Python 3.11+, installed for you through winget).
struct PCRequirementsList: View {
    @Environment(\.orbitPalette) private var palette

    private let items: [(icon: String, text: LocalizedStringKey)] = [
        ("desktopcomputer", "A Windows 10 or Windows 11 PC, on the same Wi-Fi or network as this device."),
        ("arrow.down.circle", "Internet on the PC during setup. The installer adds Python 3 if it's missing (Windows 10/11 with App Installer), or asks you to install it from python.org."),
        ("lock.shield", "Allow Orbit on Private networks when Windows Firewall asks."),
        ("gamecontroller", "Optional, for streaming games: Sunshine on the PC. Orbit can set it up later.")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.s) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: OrbitSpacing.s) {
                    Image(systemName: item.icon)
                        .font(.orbitSubheadStrong)
                        .foregroundStyle(palette.accentText)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    Text(item.text)
                        .font(.orbitSubhead)
                        .foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Send setup link

/// "Send setup link to my PC": the share sheet (Mail, Messages, AirDrop to a Mac, Copy) plus a QR code to scan with
/// the PC's webcam or another phone, both with the guide and the download.
struct SendSetupLinkView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: OrbitSpacing.xl) {
                    Text("Open this link on your Windows PC to download Orbit PC Companion and follow the setup guide.")
                        .font(.orbitSubhead)
                        .foregroundStyle(palette.text2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    OrbitQRCode(text: OrbitCompanionLinks.guide.absoluteString)
                        .frame(width: 220, height: 220)
                        .padding(OrbitSpacing.m)
                        .background(.white, in: RoundedRectangle(cornerRadius: OrbitRadius.tile, style: .continuous))
                        .accessibilityLabel("QR code for the Orbit PC Companion setup guide")
                    Text(verbatim: "github.com/AceDimi2005/Orbit")
                        .font(.orbitSubheadStrong.monospaced())
                        .foregroundStyle(palette.text1)
                        .textSelection(.enabled)
                    ShareLink(item: OrbitCompanionLinks.guide, subject: Text(OrbitCompanionLinks.shareSubject),
                              message: Text(OrbitCompanionLinks.shareMessage)) {
                        Label("Send the link", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(OrbitPrimaryButtonStyle())
                    Text("Tip: Mail or Messages to yourself works well, or AirDrop it to a Mac and copy it over.")
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text3)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 480)
                .padding(OrbitSpacing.xl)
                .frame(maxWidth: .infinity)
            }
            .orbitCanvas()
            .navigationTitle("Send setup link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
        }
        .orbitAppearance()
    }
}

/// A crisp QR code for `text`.
struct OrbitQRCode: View {
    let text: String

    var body: some View {
        if let image = Self.image(for: text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        } else {
            Image(systemName: "qrcode").resizable().scaledToFit().foregroundStyle(.black)
        }
    }

    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - Install guide

/// How to install the PC Companion, step by step, with the requirements and the setup link.
struct PCCompanionInstallGuide: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette
    @State private var showsSendLink = false

    private let steps: [LocalizedStringKey] = [
        "On your PC, open the setup link and download **Orbit-Windows-Agent.zip**.",
        "Unzip it, for example to Documents, and double-click **install_orbit.bat**.",
        "Wait for it to finish (a minute or two). Orbit appears in the system tray, next to the clock.",
        "If Windows Firewall asks, allow Orbit on **Private networks**.",
        "Back here, tap **Find my PC** and enter the six-digit code your PC shows."
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OrbitSpacing.xl) {
                    VStack(alignment: .leading, spacing: OrbitSpacing.s) {
                        OrbitSectionHeader(String(localized: "What you need"), topPadding: 0)
                        PCRequirementsList()
                    }
                    VStack(alignment: .leading, spacing: OrbitSpacing.s) {
                        OrbitSectionHeader(String(localized: "Install"), topPadding: 0)
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .firstTextBaseline, spacing: OrbitSpacing.s) {
                                Text(verbatim: "\(index + 1)")
                                    .font(.orbitFootnote.weight(.bold).monospacedDigit())
                                    .foregroundStyle(palette.onPrimary)
                                    .frame(width: 22, height: 22)
                                    .background(palette.primaryFill, in: Circle())
                                    .accessibilityHidden(true)
                                Text(step)
                                    .font(.orbitSubhead)
                                    .foregroundStyle(palette.text1)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    VStack(spacing: OrbitSpacing.s) {
                        Button { showsSendLink = true } label: {
                            Label("Send setup link to my PC", systemImage: "paperplane")
                        }
                        .buttonStyle(OrbitPrimaryButtonStyle())
                        Link(destination: OrbitCompanionLinks.guide) {
                            Label("Open the setup guide", systemImage: "arrow.up.right")
                        }
                        .buttonStyle(OrbitSecondaryButtonStyle(fullWidth: true))
                    }
                }
                .frame(maxWidth: 560)
                .padding(OrbitSpacing.xl)
                .frame(maxWidth: .infinity)
            }
            .orbitCanvas()
            .navigationTitle("Install the PC Companion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
            .sheet(isPresented: $showsSendLink) { SendSetupLinkView() }
        }
        .orbitAppearance()
    }
}

// MARK: - No PC found

/// What to check when Find my PC finds nothing: each line a common cause, Local Network with a link to Settings.
struct NoPCFoundChecklist: View {
    @Environment(\.orbitPalette) private var palette
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.m) {
            item("checkmark.circle", "Orbit PC Companion is running",
                 "Look for the Orbit icon in the system tray, next to the clock. Not installed yet? See How to install below.")
            item("wifi", "Same Wi-Fi, not a guest network",
                 "Your PC and this device must be on the same network. Guest networks and some mesh \"isolation\" modes keep devices apart.")
            item("shield.lefthalf.filled", "Windows network set to Private",
                 "In Windows Settings › Network & internet, set the network to Private, and allow Orbit through Windows Firewall.")
            VStack(alignment: .leading, spacing: OrbitSpacing.xs) {
                item("antenna.radiowaves.left.and.right", "Local Network access is on",
                     "Orbit needs it to find your PC: Settings › Orbit › Local Network.")
                Button(String(localized: "Open Orbit's Settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(OrbitTextButtonStyle())
                .padding(.leading, 34)
            }
            item("network.badge.shield.half.filled", "VPN off for now",
                 "A VPN on this device or the PC can hide the PC. Turn it off while you pair; Orbit works with Tailscale afterwards.")
        }
    }

    private func item(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: OrbitSpacing.s) {
            Image(systemName: icon)
                .font(.orbitSubheadStrong)
                .foregroundStyle(palette.accentText)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.orbitSubheadStrong)
                    .foregroundStyle(palette.text1)
                Text(detail)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Manual setup

extension OrbitViewModel {
    /// Manual setup: asks the PC for its status with these details first, so a typo never becomes a saved PC (or takes
    /// the free version's one PC). Only a PC that answered over the pinned, encrypted connection is saved and selected.
    @discardableResult
    func verifyAndSaveManualPC(_ draft: SavedPC, token rawToken: String) async throws -> SavedPC {
        var profile = draft
        profile.address = draft.address.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.certificateFingerprint = OrbitAPIClient.normalizedFingerprint(draft.certificateFingerprint)
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profile.address.isEmpty, !profile.address.contains("/"), !profile.address.contains(":") else {
            throw OrbitError(message: String(localized: "Enter the PC's address only, for example 192.168.1.100."))
        }
        guard (1...65535).contains(profile.securePort) else {
            throw OrbitError(message: String(localized: "The encrypted port is a number from 1 to 65535."))
        }
        guard !token.isEmpty else { throw OrbitError(message: String(localized: "Paste the access token from the PC Companion.")) }
        guard OrbitAPIClient.validFingerprint(profile.certificateFingerprint) else {
            throw OrbitError(message: String(localized: "Enter the certificate fingerprint the PC Companion shows (64 characters)."))
        }
        let existing = savedPCs.first {
            OrbitAPIClient.normalizedFingerprint($0.certificateFingerprint) == profile.certificateFingerprint
        }
        guard existing != nil || canAddNewPC else { throw OrbitProPCLimitError() }
        let client = try OrbitAPIClient(host: profile.address, port: profile.securePort, token: token,
                                        fingerprint: profile.certificateFingerprint, requestTimeout: 8)
        let status: PCMetrics
        do {
            status = try await client.get("/api/status")
        } catch {
            throw OrbitError(message: String(localized: "Orbit couldn't reach the PC with these details. Check the address, token and fingerprint, and that the PC Companion is running. (\(error.localizedDescription))"))
        }
        if let existing { profile.id = existing.id }
        if profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profile.name = existing?.name ?? (status.hostname.isEmpty ? "PC \(profile.address)" : status.hostname)
        }
        guard savePC(profile, token: token, select: true) else { throw OrbitProPCLimitError() }
        return profile
    }
}

/// Address, token and fingerprint by hand, behind Find my PC. Nothing is saved until the PC answers.
struct ManualPCSetupView: View {
    @ObservedObject var vm: OrbitViewModel
    var onSaved: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette
    @State private var draft = SavedPC(name: "", address: "")
    @State private var token = ""
    @State private var isTesting = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var canTest: Bool {
        !draft.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && OrbitAPIClient.validFingerprint(draft.certificateFingerprint) && !isTesting
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    field(String(localized: "Address"), text: $draft.address, prompt: "192.168.1.100", keyboard: .URL)
                    LabeledContent {
                        TextField("8766", value: $draft.securePort, format: .number.grouping(.never))
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focused)
                    } label: {
                        Text("Encrypted port").foregroundStyle(palette.text1)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        label(String(localized: "Access token"))
                        SecureField(String(localized: "Paste the token"), text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        label(String(localized: "Certificate fingerprint (SHA-256)"))
                        TextField(String(localized: "64 characters"), text: $draft.certificateFingerprint, axis: .vertical)
                            .font(.orbitFootnote.monospaced())
                            .lineLimit(2...4)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused)
                    }
                } footer: {
                    Text("Find these in the Orbit PC Companion: right-click its tray icon › Connection details. Orbit tests them before saving anything.")
                }
                .orbitRow()

                if let error {
                    Section { Text(error).font(.orbitFootnote).foregroundStyle(palette.danger) }
                        .orbitRow()
                }

                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack(spacing: 8) {
                            if isTesting { ProgressView().tint(palette.onPrimary) }
                            Text(isTesting ? String(localized: "Testing…") : String(localized: "Test and connect"))
                        }
                    }
                    .buttonStyle(OrbitPrimaryButtonStyle())
                    .disabled(!canTest)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            .listStyle(.insetGrouped)
            .orbitListChrome()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Enter manually")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = false }
                }
            }
        }
        .orbitAppearance()
    }

    private func test() async {
        focused = false
        isTesting = true; error = nil
        defer { isTesting = false }
        do {
            try await vm.verifyAndSaveManualPC(draft, token: token)
            OrbitHaptics.success()
            onSaved?()
            dismiss()
        } catch {
            OrbitHaptics.error()
            self.error = error.localizedDescription
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.orbitFootnote).foregroundStyle(palette.text2)
    }

    private func field(_ title: String, text: Binding<String>, prompt: String, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            label(title)
            TextField(prompt, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
        }
    }
}
