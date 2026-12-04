import SwiftUI

@main
struct BarabriApp: App {
    @State private var environment: AppEnvironment?
    @State private var startupError: String?

    var body: some Scene {
        WindowGroup {
            if let environment {
                RootView(environment: environment)
            } else if let startupError {
                StartupErrorView(message: startupError)
            } else {
                LaunchView()
                    .task { await start() }
            }
        }
    }

    private func start() async {
        do {
            environment = try await AppEnvironment.make(fileURL: Self.storeURL())
        } catch {
            startupError = error.localizedDescription
        }
    }

    /// The JSON file in Application Support where all data is kept.
    static func storeURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Barabri/barabri.json")
    }
}

/// Shown while the data file is opened.
private struct LaunchView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "equal.circle.fill")
                .font(.system(size: 56, weight: .bold))
                .foregroundStyle(.white)
            Text("Barabri")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            ProgressView()
                .tint(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.heroGradient.ignoresSafeArea())
    }
}

/// Shown when the data file cannot be opened, instead of crashing.
private struct StartupErrorView: View {
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(Theme.negative)
            Text("Barabri could not open your data")
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
    }
}
