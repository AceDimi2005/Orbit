import SwiftUI

/// Placeholder Classic root view replaced in the next commit with the full 1.0 five-tab shell.
struct ClassicRootView: View {
    var body: some View {
        NavigationStack {
            Form {
                ClassicDesignToggleSection(style: .classic)
            }
            .navigationTitle("Classic Orbit")
        }
        .orbitAppearance()
        .preferredColorScheme(.dark)
    }
}
