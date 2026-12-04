import SwiftUI
import BarabriCore

// Xcode canvas previews for the app screens. Part of the Xcode app target only (App/Barabri.xcodeproj),
// not of the Swift package, so `swift build`, the tests and coverage are unaffected.
// Every preview uses an in-memory store (fileURL: nil), so nothing touches the real data file.

/// Builds an in-memory environment with sample data, then shows `content`.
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
            guard let made = try? await AppEnvironment.make(fileURL: nil) else { return }
            let model = AppModel(environment: made)
            let food = await model.addCategory(name: "Food", limitText: "15000")
            _ = food
            await model.addPersonalExpense(title: "Groceries", amountText: "2,400")
            await model.addGroupExpense(
                groupID: made.group.id,
                title: "Dinner at Monal",
                amountText: "3,000",
                payer: made.user,
                split: SplitInput(participants: made.group.members.map(\.id))
            )
            environment = made
        }
    }
}

#Preview("App") {
    PreviewHost { RootView(environment: $0) }
}

#Preview("App, dark") {
    PreviewHost { RootView(environment: $0) }
        .preferredColorScheme(.dark)
}
