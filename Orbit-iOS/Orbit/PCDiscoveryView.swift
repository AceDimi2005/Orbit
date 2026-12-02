import SwiftUI
import Foundation
import UIKit

struct DiscoveredOrbitPC: Identifiable, Equatable {
    var id: String { fingerprint }
    let name: String
    /// IPv4 address when Bonjour resolved one, otherwise the `.local` hostname.
    let host: String
    /// Bonjour hostname kept as a fallback for when the PC's address changes.
    let bonjourHost: String
    let port: Int
    let fingerprint: String
    let version: String
}

@MainActor
final class OrbitPCDiscovery: NSObject, ObservableObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    @Published private(set) var computers: [DiscoveredOrbitPC] = []
    @Published private(set) var message = "Searching your local network…"
    /// Nothing answered within `timeout` (or the search could not start): the "No PC found" state.
    @Published private(set) var timedOut = false
    /// The search itself failed, usually because Local Network access is off.
    @Published private(set) var searchFailed = false
    /// How long to look before showing "No PC found". A PC that answers later still appears.
    static let timeout: Duration = .seconds(12)
    private var browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var resolved: [String: DiscoveredOrbitPC] = [:]
    private var running = false
    private var timeoutTask: Task<Void, Never>?

    func start() {
        guard !running else { return }
        running = true; computers = []; resolved = [:]; timedOut = false; searchFailed = false
        message = "Searching your local network…"
        // A fresh browser each time, so Search again really starts over.
        browser = NetServiceBrowser()
        browser.delegate = self
        browser.searchForServices(ofType: "_orbit._tcp.", inDomain: "local.")
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: Self.timeout)
            guard !Task.isCancelled, let self, self.running, self.computers.isEmpty else { return }
            self.timedOut = true
        }
    }
    func stop() {
        running = false; browser.stop(); browser.delegate = nil
        timeoutTask?.cancel(); timeoutTask = nil
        for service in services { service.stop(); service.delegate = nil }
        services = []
    }
    /// Search again: forget what was seen and browse from scratch.
    func restart() {
        stop()
        start()
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard running else { return }
        services.append(service); service.delegate = self; service.resolve(withTimeout: 8)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
        resolved.removeValue(forKey: service.name)
        publish()
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        message = "Orbit can't search your network. Turn on Local Network access for Orbit in Settings, then search again."
        searchFailed = true; timedOut = true
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard running, let data = sender.txtRecordData() else { return }
        let text = NetService.dictionary(fromTXTRecord: data)
        func value(_ key: String) -> String { text[key].flatMap { String(data: $0, encoding: .utf8) } ?? "" }
        let fingerprint = OrbitAPIClient.normalizedFingerprint(value("fingerprint"))
        guard OrbitAPIClient.validFingerprint(fingerprint), (1...65535).contains(sender.port),
              value("pairing") == "orbit-srp6a-sha256-2048-v1" else { return }
        // Prefer the resolved IPv4 address over the Bonjour `.local` name: the plain
        // address is what Wake-on-LAN, Tailscale and other VPN/relay setups need, and
        // mDNS names are not resolvable outside the local link. The name is kept as a
        // fallback so a PC whose DHCP lease changes can still be found again.
        let bonjourHost = (sender.hostName ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let host = Self.ipv4Address(from: sender.addresses ?? []) ?? bonjourHost
        guard !host.isEmpty else { return }
        resolved[sender.name] = DiscoveredOrbitPC(name: String(value("name").prefix(80)), host: host, bonjourHost: bonjourHost,
                                                port: sender.port, fingerprint: fingerprint, version: value("version"))
        publish()
    }
    /// First routable IPv4 address in a list of `sockaddr` records from `NetService.addresses`.
    static func ipv4Address(from addresses: [Data]) -> String? {
        for address in addresses where address.count >= MemoryLayout<sockaddr_in>.size {
            var storage = sockaddr_in()
            _ = withUnsafeMutableBytes(of: &storage) { address.copyBytes(to: $0, count: MemoryLayout<sockaddr_in>.size) }
            guard storage.sin_family == sa_family_t(AF_INET) else { continue }
            var raw = storage.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &raw, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            let text = String(cString: buffer)
            if text.hasPrefix("127.") || text.hasPrefix("169.254.") || text == "0.0.0.0" { continue }
            return text
        }
        return nil
    }
    private func publish() {
        computers = Dictionary(resolved.values.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if !computers.isEmpty { timedOut = false }
        message = computers.isEmpty ? "Keep Orbit PC Companion running on your PC, on the same network as this device." : "Choose your PC. It shows a six-digit code to confirm it's yours."
    }
}

/// Animated radar used while Bonjour is searching.
private struct OrbitRadarView: View {
    var tint: Color
    var isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false
    @State private var ripple = false

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .strokeBorder(tint.opacity(0.18 - Double(index) * 0.04), lineWidth: 1)
                    .frame(width: 60 + CGFloat(index) * 44, height: 60 + CGFloat(index) * 44)
            }
            if isActive && !reduceMotion {
                Circle()
                    .strokeBorder(tint.opacity(0.5), lineWidth: 1.5)
                    .frame(width: 60, height: 60)
                    .scaleEffect(ripple ? 2.6 : 1)
                    .opacity(ripple ? 0 : 0.9)
                AngularGradient(colors: [tint.opacity(0), tint.opacity(0.55)], center: .center, startAngle: .degrees(0), endAngle: .degrees(360))
                    .clipShape(Circle())
                    .frame(width: 148, height: 148)
                    .mask {
                        Circle()
                            .trim(from: 0.62, to: 1)
                            .stroke(style: StrokeStyle(lineWidth: 74))
                            .frame(width: 74, height: 74)
                    }
                    .rotationEffect(.degrees(sweep ? 360 : 0))
            }
            Circle()
                .fill(tint.opacity(0.16))
                .frame(width: 60, height: 60)
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: 160, height: 160)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false)) { sweep = true }
            withAnimation(.easeOut(duration: 2.0).repeatForever(autoreverses: false)) { ripple = true }
        }
        .accessibilityHidden(true)
    }
}

/// Six-cell one-time-code field backed by a hidden text field so the system
/// keyboard, autofill and VoiceOver keep working.
private struct OrbitPINField: View {
    @Binding var pin: String
    var tint: Color
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        ZStack {
            TextField("Six-digit code", text: $pin)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused(isFocused)
                .opacity(0.02)
                .frame(height: 1)
                .accessibilityLabel("Pairing code shown on your PC")
            HStack(spacing: 10) {
                ForEach(0..<6, id: \.self) { index in
                    let digits = Array(pin)
                    let digit = index < digits.count ? String(digits[index]) : ""
                    let active = isFocused.wrappedValue && index == min(pin.count, 5)
                    Text(digit)
                        .font(.system(size: 26, weight: .bold))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(active ? tint : (digit.isEmpty ? .white.opacity(0.1) : tint.opacity(0.45)), lineWidth: active ? 2 : 1)
                        )
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.2), value: pin)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { isFocused.wrappedValue = true }
        }
    }
}

struct PCDiscoveryView: View {
    @ObservedObject var vm: OrbitViewModel
    var onPaired: (() -> Void)? = nil
    @StateObject private var discovery = OrbitPCDiscovery()
    @State private var candidate: DiscoveredOrbitPC?
    @State private var handshake: OrbitPairingHandshake?
    @State private var pin = ""
    @State private var expiresAt: Date?
    @State private var codeLifetime: Double = 120
    @State private var busy = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var attempt = UUID()
    @State private var paired = false
    @State private var showsProPaywall = false
    @State private var showsManualSetup = false
    @State private var showsInstallGuide = false
    @State private var showsYoureSet = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitTheme) private var theme
    @FocusState private var pinFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                OrbitAmbientBackground(isOnline: true)
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16) {
                        if !vm.canAddNewPC {
                            VStack(alignment: .leading, spacing: 10) {
                                OrbitNotice(title: "One PC in the free version", message: "You can re-pair the PC you already saved. To add another one, remove it in My PCs or unlock Orbit Pro.", icon: "lock.fill", tint: .yellow)
                                Button {
                                    showsProPaywall = true
                                } label: {
                                    Label("Unlock Orbit Pro", systemImage: "crown.fill")
                                }
                                .buttonStyle(OrbitProminentButtonStyle(colors: [Color(red: 1.0, green: 0.86, blue: 0.36), Color(red: 0.96, green: 0.68, blue: 0.22)]))
                            }
                        }
                        if showsYoureSet {
                            YoureSetView(vm: vm) { onPaired?(); dismiss() }
                        } else if let candidate {
                            pairingCard(candidate)
                        } else if discovery.timedOut && discovery.computers.isEmpty {
                            noPCFoundCard
                            needAppCard
                        } else {
                            searchCard
                            nearbyCard
                            needAppCard
                        }
                        if let error {
                            OrbitNotice(title: "Pairing problem", message: error, icon: "exclamationmark.triangle.fill", tint: .orange)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                        if !showsYoureSet { securityDetails }
                    }
                    .frame(maxWidth: 560)
                    .padding(18)
                    .frame(maxWidth: .infinity)
                    .animation(.snappy, value: candidate)
                    .animation(.snappy, value: error)
                    .animation(.snappy, value: discovery.computers)
                }
                .sheet(isPresented: $showsProPaywall) { OrbitProPaywallView() }
                .sheet(isPresented: $showsInstallGuide) { PCCompanionInstallGuide() }
                .sheet(isPresented: $showsManualSetup) {
                    ManualPCSetupView(vm: vm) { finishedPairing() }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(showsYoureSet ? "You're set" : (candidate == nil ? "Connect a PC" : "Pair securely"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !showsYoureSet { Button("Close") { dismiss() } }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { pinFocused = false }
                }
            }
            .onAppear { discovery.start() }
            .onDisappear { discovery.stop(); task?.cancel(); attempt = UUID(); handshake = nil; pin = "" }
        }
        .orbitAppearance()
    }

    // MARK: Search

    private var searchCard: some View {
        VStack(spacing: 14) {
            OrbitRadarView(tint: theme.accent, isActive: discovery.computers.isEmpty)
            VStack(spacing: 6) {
                Text(discovery.computers.isEmpty ? "Looking for Orbit PCs…" : "\(discovery.computers.count) PC\(discovery.computers.count == 1 ? "" : "s") found")
                    .font(.title3.weight(.bold))
                    .contentTransition(.numericText())
                Text(discovery.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .liquidGlass(cornerRadius: 24, tint: theme.accent, elevated: true)
    }

    private var nearbyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Nearby computers", systemImage: "desktopcomputer")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Button {
                    OrbitHaptics.tap()
                    discovery.restart()
                } label: {
                    Label("Search again", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(OrbitGlassButtonStyle(tint: theme.accent, cornerRadius: 20))
            }
            if discovery.computers.isEmpty {
                HStack(spacing: 12) {
                    ProgressView().tint(theme.accent)
                    Text("Keep Orbit PC Companion running in the Windows system tray. Allow it on Private networks if the firewall asks.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            ForEach(discovery.computers) { pc in
                Button {
                    OrbitHaptics.press()
                    begin(pc)
                } label: {
                    HStack(spacing: 12) {
                        OrbitIconBadge(systemName: "desktopcomputer", tint: theme.accent, size: 42, filled: true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(pc.name.isEmpty ? "Orbit PC" : pc.name)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                            Text("Orbit PC Companion \(pc.version) · \(pc.host)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("Pair")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black.opacity(0.85))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(theme.heroGradient, in: Capsule())
                    }
                    .padding(12)
                    .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.07), lineWidth: 1))
                }
                .buttonStyle(.orbitPressable)
            }
        }
        .padding(16)
        .liquidGlass(cornerRadius: 22)
    }

    private var needAppCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Need the Windows PC app?", systemImage: "arrow.down.app.fill")
                .font(.subheadline.weight(.bold))
            Text("Install Orbit PC Companion on your Windows 10 or 11 PC first. It runs in the system tray.")
                .font(.caption).foregroundStyle(.secondary)
            Button { showsInstallGuide = true } label: {
                Label("How to install the PC Companion", systemImage: "list.number")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(OrbitSecondaryButtonStyle(size: .compact, fullWidth: true))
            Button { showsManualSetup = true } label: {
                Label("Enter manually", systemImage: "keyboard")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(OrbitSecondaryButtonStyle(size: .compact, fullWidth: true))
        }
        .padding(16)
        .liquidGlass(cornerRadius: 22)
    }

    /// After about 12 seconds with no answer: what to check, and the ways forward.
    private var noPCFoundCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Label("No PC found", systemImage: "desktopcomputer.trianglebadge.exclamationmark")
                    .font(.title3.weight(.bold))
                Text(discovery.searchFailed ? discovery.message : "Orbit didn't find a PC with Orbit PC Companion on this network. Check these, then search again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            NoPCFoundChecklist()
            Button {
                OrbitHaptics.tap()
                discovery.restart()
            } label: {
                Label("Search again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(OrbitPrimaryButtonStyle())
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlass(cornerRadius: 24, elevated: true)
    }

    /// How pairing stays private, with the protocol names for those who want them.
    private var securityDetails: some View {
        VStack(spacing: 6) {
            Text("Finding PCs never shares access tokens. The six-digit code proves it's your PC before anything is saved to the Keychain.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            DisclosureGroup("Details") {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Bonjour service: _orbit._tcp")
                    Text(verbatim: "Pairing: SRP-6a (SHA-256, 2048-bit) with a one-time code")
                    Text(verbatim: "Connection: TLS 1.3, certificate pinned (SHA-256)")
                }
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
            }
            .font(.caption.weight(.semibold))
            .tint(.secondary)
        }
        .padding(.horizontal, 12)
    }

    // MARK: Pairing

    private func pairingCard(_ candidate: DiscoveredOrbitPC) -> some View {
        VStack(spacing: 18) {
            HStack(spacing: 12) {
                OrbitIconBadge(systemName: paired ? "checkmark.seal.fill" : "desktopcomputer", tint: paired ? .mint : theme.accent, size: 46, filled: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(candidate.name.isEmpty ? "Your PC" : candidate.name)
                        .font(.headline.weight(.bold))
                    Text("Orbit PC Companion \(candidate.version) · \(candidate.host)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Change") { resetAttempt() }
                    .buttonStyle(OrbitGlassButtonStyle(tint: .white, cornerRadius: 20))
                    .font(.caption.weight(.bold))
            }

            if paired {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.mint)
                    Text("Paired securely")
                        .font(.title3.weight(.bold))
                    Text("Credentials are stored in the Keychain. Connecting…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else if handshake != nil {
                VStack(spacing: 12) {
                    Text("Enter the six-digit code shown on your PC")
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                    OrbitPINField(pin: $pin, tint: theme.accent, isFocused: $pinFocused)
                        .onChange(of: pin) { _, value in
                            pin = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                            if pin.count == 6 { OrbitHaptics.selection() }
                        }
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let expired = (expiresAt ?? .distantPast) <= context.date
                        VStack(spacing: 12) {
                            if let expiresAt, !expired {
                                HStack(spacing: 8) {
                                    OrbitRingGauge(progress: remainingFraction(at: context.date), lineWidth: 3, tint: theme.accent)
                                        .frame(width: 18, height: 18)
                                    Text("Code expires in")
                                    Text(expiresAt, style: .timer).monospacedDigit().fontWeight(.bold)
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            } else {
                                Label("Code expired. Request a new one.", systemImage: "clock.badge.exclamationmark")
                                    .font(.callout)
                                    .foregroundStyle(.orange)
                            }
                            Button {
                                OrbitHaptics.press()
                                finish()
                            } label: {
                                Label(busy ? "Verifying…" : "Pair this PC", systemImage: "lock.shield")
                            }
                            .buttonStyle(OrbitProminentButtonStyle(colors: theme.heroGradientColors))
                            .disabled(busy || pin.count != 6 || expired)
                            .opacity(busy || pin.count != 6 || expired ? 0.55 : 1)
                            if expired && !busy {
                                Button("Get a new code") { begin(candidate) }
                                    .buttonStyle(OrbitGlassButtonStyle(tint: theme.accent, cornerRadius: 16))
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Text("A six-digit code appears on your PC, in an Orbit PC Companion window. Nothing needs copying.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if !busy {
                        Button {
                            OrbitHaptics.tap()
                            begin(candidate)
                        } label: {
                            Label("Request a new code", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(OrbitProminentButtonStyle(colors: theme.heroGradientColors))
                    }
                }
            }

            if busy {
                HStack(spacing: 10) {
                    ProgressView().tint(theme.accent)
                    Text(handshake == nil ? (paired ? "Connecting to your PC…" : "Showing a code on your PC…") : "Verifying and saving your PC…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .liquidGlass(cornerRadius: 24, tint: paired ? .mint : theme.accent, elevated: true)
        .animation(.snappy, value: handshake == nil)
        .animation(.snappy, value: paired)
        .animation(.snappy, value: busy)
    }

    private func remainingFraction(at date: Date) -> Double {
        guard let expiresAt, codeLifetime > 0 else { return 0 }
        return max(0, min(1, expiresAt.timeIntervalSince(date) / codeLifetime))
    }

    private func begin(_ pc: DiscoveredOrbitPC) {
        resetAttempt(); candidate = pc; busy = true
        let identifier = attempt
        task = Task {
            do {
                let connection = try OrbitPairingHandshake(host: pc.host, port: pc.port, fingerprint: pc.fingerprint)
                let seconds = try await connection.begin(name: "Orbit on \(UIDevice.current.model)")
                guard identifier == attempt, !Task.isCancelled else { return }
                handshake = connection; codeLifetime = Double(seconds); expiresAt = Date().addingTimeInterval(Double(seconds)); pinFocused = true
            } catch {
                if identifier == attempt, !Task.isCancelled {
                    self.error = error.localizedDescription
                    OrbitHaptics.error()
                }
            }
            if identifier == attempt { busy = false }
        }
    }
    private func finish() {
        guard let handshake, let candidate, !busy else { return }
        let code = pin, identifier = attempt
        busy = true; error = nil; pinFocused = false
        task = Task {
            do {
                let credentials = try await handshake.finish(pin: code)
                guard identifier == attempt, !Task.isCancelled else { return }
                try vm.acceptPairing(credentials, discoveredHost: candidate.host, bonjourHost: candidate.bonjourHost)
                self.handshake = nil; pin = ""; paired = true
                OrbitHaptics.success()
                await vm.connect()
                guard identifier == attempt, !Task.isCancelled else { return }
                finishedPairing()
            } catch {
                if identifier == attempt, !Task.isCancelled {
                    self.error = error.localizedDescription; self.handshake = nil; pin = ""; paired = false
                    OrbitHaptics.error()
                }
            }
            if identifier == attempt { busy = false }
        }
    }
    /// The first PC ever paired gets the "You're set" checklist; later ones close right away.
    private func finishedPairing() {
        if YoureSetView.shouldShow {
            withAnimation(.snappy) { showsYoureSet = true }
        } else {
            onPaired?(); dismiss()
        }
    }
    private func resetAttempt() {
        task?.cancel(); attempt = UUID(); candidate = nil; handshake = nil; pin = ""; expiresAt = nil; busy = false; error = nil; paired = false
    }
}
