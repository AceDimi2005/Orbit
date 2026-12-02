import SwiftUI

// MARK: - First-run setup

/// First launch: three short intro pages, then "Connect your PC" with what the PC needs, the setup link for the PC,
/// Find my PC, manual setup (tested before it is saved) and the demo. Nothing is saved until a PC is paired or a
/// manual connection answered; the first pairing ends with the "You're set" checklist.
struct OnboardingView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var page = 0
    @State private var showsDiscovery = false
    @State private var showsManualSetup = false
    @State private var showsSendLink = false
    @State private var showsInstallGuide = false
    @State private var showsYoureSet = false
    @Environment(\.orbitPalette) private var palette

    private struct IntroPage {
        let icon: String
        let title: LocalizedStringKey
        let text: LocalizedStringKey
    }

    private let introPages: [IntroPage] = [
        IntroPage(icon: "gauge.with.dots.needle.67percent", title: "Your PC,\nwithin reach.",
                  text: "Live CPU, GPU, memory, power and FPS on iPhone, iPad, Apple Watch, Apple TV and the Dynamic Island."),
        IntroPage(icon: "computermouse.fill", title: "Control the whole desk.",
                  text: "Play your games, use the trackpad and keyboard, change the volume of each app, and move files."),
        IntroPage(icon: "lock.shield.fill", title: "Private by design.",
                  text: "Orbit talks to your own PC over your network, encrypted, after a one-time six-digit code. No accounts, no ads, no tracking.")
    ]

    private var setupPage: Int { introPages.count }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $page) {
                    ForEach(Array(introPages.enumerated()), id: \.offset) { index, item in
                        introPage(item).tag(index)
                    }
                    setupStep.tag(setupPage)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(OrbitMotion.state, value: page)

                // The dots and Continue only on the intro pages, so they never sit over the setup page's buttons.
                if page < setupPage {
                    introFooter
                        .padding(.horizontal, OrbitSpacing.xl)
                        .padding(.bottom, OrbitSpacing.m)
                }
            }
            .orbitCanvas()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if page < setupPage {
                        Button("Skip") { withAnimation(OrbitMotion.state) { page = setupPage } }
                    } else if !showsYoureSet {
                        Button("Back") { withAnimation(OrbitMotion.state) { page = setupPage - 1 } }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if vm.hasCompletedOnboarding && !showsYoureSet {
                        Button("Close") { vm.showOnboarding = false }
                    }
                }
            }
        }
        .sheet(isPresented: $showsDiscovery) {
            PCDiscoveryView(vm: vm) { finish() }
        }
        .sheet(isPresented: $showsManualSetup) {
            ManualPCSetupView(vm: vm) { pairedManually() }
        }
        .sheet(isPresented: $showsSendLink) { SendSetupLinkView() }
        .sheet(isPresented: $showsInstallGuide) { PCCompanionInstallGuide() }
        .orbitAppearance()
        .preferredColorScheme(.dark)
    }

    // MARK: Intro

    private func introPage(_ item: IntroPage) -> some View {
        VStack(spacing: 26) {
            Spacer(minLength: 10)
            ZStack {
                Circle()
                    .strokeBorder(palette.hairline, lineWidth: 1.5)
                    .frame(width: 150, height: 150)
                Image(systemName: item.icon)
                    .font(.system(size: 56, weight: .medium))
                    .foregroundStyle(palette.accentText)
            }
            .accessibilityHidden(true)
            VStack(spacing: 12) {
                Text(item.title)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(palette.text1)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(item.text)
                    .font(.orbitSubhead)
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            Spacer(minLength: 10)
        }
        .padding(.horizontal, 28)
    }

    private var introFooter: some View {
        VStack(spacing: 16) {
            HStack(spacing: 6) {
                ForEach(0...setupPage, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? palette.accent : palette.surface3)
                        .frame(width: index == page ? 22 : 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Page \(page + 1) of \(setupPage + 1)")
            Button {
                OrbitHaptics.selection()
                withAnimation(OrbitMotion.state) { page = min(setupPage, page + 1) }
            } label: {
                HStack {
                    Text(page == setupPage - 1 ? "Set up my PC" : "Continue")
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
            }
            .buttonStyle(OrbitPrimaryButtonStyle())
            .frame(maxWidth: 420)
        }
    }

    // MARK: Connect your PC

    private var setupStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OrbitSpacing.xl) {
                if showsYoureSet {
                    YoureSetView(vm: vm) { complete() }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Connect your PC")
                            .font(.orbitDisplay)
                            .foregroundStyle(palette.text1)
                            .accessibilityAddTraits(.isHeader)
                        Text("Two steps, about five minutes the first time.")
                            .font(.orbitSubhead)
                            .foregroundStyle(palette.text2)
                    }

                    card {
                        stepLabel(1, "Install Orbit PC Companion on your PC")
                        PCRequirementsList()
                        Button { showsSendLink = true } label: {
                            Label("Send setup link to my PC", systemImage: "paperplane")
                        }
                        .buttonStyle(OrbitSecondaryButtonStyle(size: .compact, fullWidth: true))
                        Button("How to install the PC Companion") { showsInstallGuide = true }
                            .buttonStyle(OrbitTextButtonStyle())
                    }

                    card {
                        stepLabel(2, "Pair with a six-digit code")
                        Text("With the PC Companion running, tap Find my PC. Your PC shows a code to type here.")
                            .font(.orbitSubhead)
                            .foregroundStyle(palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            OrbitHaptics.press()
                            showsDiscovery = true
                        } label: {
                            Label("Find my PC", systemImage: "dot.radiowaves.left.and.right")
                        }
                        .buttonStyle(OrbitPrimaryButtonStyle())
                        Button("Enter manually") { showsManualSetup = true }
                            .buttonStyle(OrbitTextButtonStyle())
                    }

                    VStack(spacing: OrbitSpacing.xs) {
                        Button("Try the demo first") {
                            vm.setDemoMode(true)
                            complete()
                        }
                        .buttonStyle(OrbitSecondaryButtonStyle(fullWidth: true))
                        Text("A sample PC with made-up readings. Pair yours whenever you're ready.")
                            .font(.orbitFootnote)
                            .foregroundStyle(palette.text3)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: 520)
            .padding(OrbitSpacing.xl)
            .frame(maxWidth: .infinity)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.m, content: content)
            .padding(OrbitSpacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface1, in: RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous))
            .environment(\.orbitSurfaceLevel, 1)
    }

    private func stepLabel(_ number: Int, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: "\(number)")
                .font(.system(size: 13, weight: .heavy).monospacedDigit())
                .foregroundStyle(palette.onPrimary)
                .frame(width: 24, height: 24)
                .background(palette.primaryFill, in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(.orbitHeadline)
                .foregroundStyle(palette.text1)
        }
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Finishing

    /// Find my PC paired (it already showed "You're set" when this was the first PC).
    private func finish() {
        complete()
    }

    /// Manual setup saved and connected: the first PC gets "You're set" here.
    private func pairedManually() {
        if YoureSetView.shouldShow {
            withAnimation(OrbitMotion.state) { showsYoureSet = true }
        } else {
            complete()
        }
    }

    private func complete() {
        OrbitHaptics.success()
        vm.hasCompletedOnboarding = true
        vm.showOnboarding = false
    }
}
