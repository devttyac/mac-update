import SwiftUI

@main
struct MacUpdateApp: App {
    // Stored as a constant rather than @State because @Observable does not require
    // SwiftUIMacros.StateMacro (unavailable on macOS Command Line Tools builds).
    private let viewModel = UpdateViewModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContentView(viewModel: viewModel)
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: StatusIconRenderer.menuBarImage(for: viewModel.iconState))
                if case .updatesAvailable(let count) = viewModel.iconState {
                    Text("\(count)")
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
