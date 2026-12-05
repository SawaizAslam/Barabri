import SwiftUI
import BarabriCore

/// The four tabs. One `AppModel` is shared by every screen, so a change on one tab shows on all of them.
struct RootView: View {
    @StateObject private var model: AppModel
    @State private var selection: Tab = .home
    @State private var sheet: ActiveSheet?

    init(environment: AppEnvironment) {
        _model = StateObject(wrappedValue: AppModel(environment: environment))
    }

    var body: some View {
        TabView(selection: $selection) {
            HomeView(model: model, sheet: $sheet, selection: $selection)
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(Tab.home)
            GroupsView(model: model, sheet: $sheet)
                .tabItem { Label("Groups", systemImage: "person.3.fill") }
                .tag(Tab.groups)
            BudgetView(model: model, sheet: $sheet)
                .tabItem { Label("Budget", systemImage: "chart.bar.fill") }
                .tag(Tab.budget)
            ActivityView(model: model)
                .tabItem { Label("Activity", systemImage: "clock.arrow.circlepath") }
                .tag(Tab.activity)
        }
        .tint(Theme.accent)
        .task { await model.load() }
        .sheet(item: $sheet) { sheet in
            sheetView(for: sheet)
                .tint(Theme.accent)
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { model.errorMessage != nil && sheet == nil },
                set: { if !$0 { model.clearError() } }
            ),
            actions: { Button("OK", role: .cancel) { model.clearError() } },
            message: { Text(model.errorMessage ?? "") }
        )
    }

    @ViewBuilder
    private func sheetView(for sheet: ActiveSheet) -> some View {
        switch sheet {
        case .personalExpense:
            PersonalExpenseSheet(model: model)
        case .groupExpense(let groupID):
            GroupExpenseSheet(model: model, initialGroupID: groupID)
        case .settleUp(let groupID, let from, let to, let amount):
            SettleUpSheet(model: model, groupID: groupID, suggestedFrom: from, suggestedTo: to, suggestedAmount: amount)
        case .newGroup:
            NewGroupSheet(model: model)
        case .addMember(let groupID):
            AddMemberSheet(model: model, groupID: groupID)
        case .addCategory:
            AddCategorySheet(model: model)
        }
    }
}

enum Tab: Hashable {
    case home, groups, budget, activity
}

/// Every sheet the app can show, with what it needs to open pre-filled.
enum ActiveSheet: Identifiable, Equatable {
    case personalExpense
    case groupExpense(groupID: UUID?)
    case settleUp(groupID: UUID, from: ParticipantID?, to: ParticipantID?, amount: Decimal?)
    case newGroup
    case addMember(groupID: UUID)
    case addCategory

    var id: String {
        switch self {
        case .personalExpense: "personal"
        case .groupExpense(let groupID): "group-\(groupID?.uuidString ?? "any")"
        case .settleUp(let groupID, let from, let to, _): "settle-\(groupID)-\(from?.value ?? "")-\(to?.value ?? "")"
        case .newGroup: "new-group"
        case .addMember(let groupID): "member-\(groupID)"
        case .addCategory: "category"
        }
    }
}
