import SwiftUI

/// Local-only feedback prompt shown in Settings (both the 1.1 redesign and the 1.0 classic design).
///
/// Orbit has no support email address in Settings, About, `PRIVACY.md`, or `README.md` — its support
/// channel is GitHub (`https://github.com/AceDimi2005/Orbit`). Tapping a choice opens a pre-filled
/// GitHub issue URL with the subject and app version, then remembers locally that the user answered
/// and hides the card. No server or analytics are used.
enum ClassicDesignFeedback {
    static let answeredKey = "orbit.ui.classic.feedbackAnswered"
    static let issuesNewURL = "https://github.com/AceDimi2005/Orbit/issues/new"

    enum Choice {
        case keep
        case remove

        var subject: String {
            switch self {
            case .keep: "Classic design: keep"
            case .remove: "Classic design: remove"
            }
        }

        var voteLine: String {
            switch self {
            case .keep: "Yes, keep the classic design."
            case .remove: "No, I'm fine with the new one."
            }
        }
    }

    static var appVersionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let build = info?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? "Orbit \(version)" : "Orbit \(version) (\(build))"
    }

    static func feedbackURL(for choice: Choice) -> URL? {
        var components = URLComponents(string: issuesNewURL)
        let body = """
        App version: \(appVersionString)
        Answer: \(choice.voteLine)

        Optional note:
        """
        components?.queryItems = [
            URLQueryItem(name: "title", value: choice.subject),
            URLQueryItem(name: "body", value: body),
        ]
        return components?.url
    }
}

/// Settings card asking whether Orbit should keep the classic 1.0 design.
/// Renders nothing once the user has answered locally.
struct ClassicDesignFeedbackSection: View {
    var style: ClassicDesignChromeStyle
    @AppStorage(ClassicDesignFeedback.answeredKey) private var answered = false
    @Environment(\.openURL) private var openURL
    @Environment(\.orbitPalette) private var palette
    @Environment(\.orbitTheme) private var theme

    var body: some View {
        if !answered {
            switch style {
            case .modern:
                modernSection
            case .classic:
                classicSection
            }
        }
    }

    private func submit(_ choice: ClassicDesignFeedback.Choice) {
        OrbitHaptics.selection()
        if let url = ClassicDesignFeedback.feedbackURL(for: choice) {
            openURL(url)
        }
        withAnimation(.snappy) {
            answered = true
        }
    }

    /// Hides the card without opening anything.
    private func dismissCard() {
        OrbitHaptics.selection()
        withAnimation(.snappy) { answered = true }
    }

    private var modernSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Should Orbit keep the classic design?")
                        .font(.orbitHeadline)
                        .foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Each button opens a pre-filled GitHub issue with your answer and app version; posting it needs a free GitHub account. Nothing is sent automatically.")
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 8) {
                    Button {
                        submit(.keep)
                    } label: {
                        Text("Keep it (opens GitHub)")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(OrbitSecondaryButtonStyle(size: .compact))

                    Button {
                        submit(.remove)
                    } label: {
                        Text("Remove it (opens GitHub)")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(OrbitSecondaryButtonStyle(size: .compact))

                    Button("Not now") { dismissCard() }
                        .buttonStyle(OrbitTextButtonStyle())
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 6)
        } header: {
            OrbitSettingsHeader(String(localized: "Feedback"))
        }
        .orbitRow()
    }

    private var classicSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ClassicIconBadge(systemName: "bubble.left.and.exclamationmark.bubble.right.fill", tint: theme.classicAccent, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Should Orbit keep the classic design?")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Each button opens a pre-filled GitHub issue; posting it needs a free GitHub account.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(spacing: 8) {
                    Button {
                        submit(.keep)
                    } label: {
                        Text("Keep it (opens GitHub)")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ClassicGlassButtonStyle(tint: theme.classicAccent, cornerRadius: 12))

                    Button {
                        submit(.remove)
                    } label: {
                        Text("Remove it (opens GitHub)")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ClassicGlassButtonStyle(tint: .white, cornerRadius: 12))

                    Button("Not now") { dismissCard() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Feedback")
        }
        .classicRow(tint: theme.classicAccent)
    }
}
