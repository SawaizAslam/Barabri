import SwiftUI
import BarabriCore

// Xcode canvas previews for the app screens. Part of the Xcode app target only (App/Barabri.xcodeproj),
// not of the Swift package, so `swift build`, the tests and coverage are unaffected.
// Every preview uses an in-memory store (fileURL: nil), so nothing touches the real data file.

/// Builds an in-memory environment with the seeded budget and "Flatmates" group, then shows `content`.
private struct PreviewHost<Content: View>: View {
    let content: (AppEnvironment) -> Content
    @State private var environment: AppEnvironment?

    var body: some View {
        Group {
            if let environment {
                content(environment)
            } else {
                ProgressView("Loading preview…")
            }
        }
        .task {
            environment = try? await AppEnvironment.make(fileURL: nil)
        }
    }
}

#Preview("Dashboard") {
    PreviewHost { environment in
        DashboardView(environment: environment)
    }
}

#Preview("Add group expense") {
    PreviewHost { environment in
        AddGroupExpenseForm(viewModel: AppModel(environment: environment))
    }
}

#Preview("Add personal expense") {
    PreviewHost { environment in
        AddPersonalExpenseForm(viewModel: AppModel(environment: environment))
    }
}

#Preview("Record settlement") {
    PreviewHost { environment in
        RecordSettlementForm(viewModel: AppModel(environment: environment))
    }
}
