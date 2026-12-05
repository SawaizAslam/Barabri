import Combine
import Foundation
import BarabriCore

/// Holds the app's state for SwiftUI. Reads it through the repositories and services in `AppEnvironment`.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var summary: DashboardSummary?
    @Published private(set) var budget: Budget?
    @Published private(set) var budgetSummary: BudgetSummary?
    /// Every group in stored order, with its expenses, settlements and open debts.
    @Published private(set) var groups: [GroupOverview] = []
    /// Personal spending and group items, newest first.
    @Published private(set) var activity: [ActivityItem] = []
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading: Bool = false
    let environment: AppEnvironment

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    /// Reloads everything the app shows. On success it replaces the published state and clears the error.
    /// On failure it keeps the previous values and sets `errorMessage`.
    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let loadedSummary = try await environment.facade.loadSummary()
            guard let loadedBudget = try await environment.budgetRepository.budget(id: environment.budgetID) else {
                throw BarabriError.budgetNotFound
            }
            let loadedBudgetSummary = try await environment.budgetService.summary(budgetID: environment.budgetID)
            let loadedGroups = try await loadGroups()
            let personal = try await environment.budgetRepository.personalExpenses(inBudget: environment.budgetID)

            summary = loadedSummary
            budget = loadedBudget
            budgetSummary = loadedBudgetSummary
            groups = loadedGroups
            activity = activityItems(personal: personal, budget: loadedBudget, groups: loadedGroups)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Clears the message shown after a failed action.
    func clearError() {
        errorMessage = nil
    }

    /// The name to show for a person in a group: "You" for the user, the member's name, or the raw id.
    func displayName(of id: ParticipantID, in group: ExpenseGroup) -> String {
        if id == environment.user {
            return "You"
        }
        return group.members.first { $0.id == id }?.name ?? id.value
    }

    /// Records a personal expense in the budget, optionally under a category. Returns true when it was saved.
    @discardableResult
    func addPersonalExpense(title: String, amountText: String, categoryID: UUID? = nil) async -> Bool {
        await perform {
            let amount = try AmountParser.parse(amountText)
            _ = try await self.environment.budgetService.recordExpense(
                budgetID: self.environment.budgetID,
                categoryID: categoryID,
                title: title,
                amount: amount,
                recordedAt: Date()
            )
        }
    }

    /// Records a shared expense in a group and the user's own share of it, in one atomic save.
    /// Returns true when the expense was saved.
    @discardableResult
    func addGroupExpense(
        groupID: UUID,
        title: String,
        amountText: String,
        payer: ParticipantID,
        split: SplitInput
    ) async -> Bool {
        await perform {
            let amount = try AmountParser.parse(amountText)
            let splitType = try split.makeSplit()
            _ = try await self.environment.recorder.record(
                ExpenseRequest(
                    groupID: groupID,
                    title: title,
                    total: amount,
                    payer: payer,
                    participants: split.participants,
                    split: splitType
                ),
                personalShareFor: self.environment.user,
                budgetID: self.environment.budgetID
            )
        }
    }

    /// Splits a shared expense equally among the given participants in the first group.
    @discardableResult
    func addGroupExpense(
        title: String,
        amountText: String,
        payer: ParticipantID,
        participants: [ParticipantID]
    ) async -> Bool {
        await addGroupExpense(
            groupID: environment.group.id,
            title: title,
            amountText: amountText,
            payer: payer,
            split: SplitInput(participants: participants)
        )
    }

    /// Records a settlement from `from` to `to` in a group. Returns true when it was saved.
    @discardableResult
    func recordSettlement(
        groupID: UUID,
        from: ParticipantID,
        to: ParticipantID,
        amountText: String,
        method: SettlementMethod
    ) async -> Bool {
        await perform {
            let amount = try AmountParser.parse(amountText)
            _ = try await self.environment.settlementService.recordSettlement(
                SettlementRequest(groupID: groupID, from: from, to: to, amount: amount, method: method)
            )
        }
    }

    /// Records a settlement in the first group.
    @discardableResult
    func recordSettlement(
        from: ParticipantID,
        to: ParticipantID,
        amountText: String,
        method: SettlementMethod
    ) async -> Bool {
        await recordSettlement(
            groupID: environment.group.id,
            from: from,
            to: to,
            amountText: amountText,
            method: method
        )
    }

    /// Creates a group and adds the user to it. Returns true when it was saved.
    @discardableResult
    func createGroup(name: String) async -> Bool {
        await perform {
            let group = try await self.environment.groupService.createGroup(name: name)
            _ = try await self.environment.groupService.addMember(
                toGroup: group.id,
                id: self.environment.user,
                name: self.environment.userName
            )
        }
    }

    /// Adds a member to a group. The member's id is the name in lower case with spaces replaced by "-".
    /// Returns true when it was saved.
    @discardableResult
    func addMember(groupID: UUID, name: String) async -> Bool {
        await perform {
            let id = ParticipantID(Self.memberID(from: name))
            _ = try await self.environment.groupService.addMember(toGroup: groupID, id: id, name: name)
        }
    }

    /// Removes a member from a group. The user cannot be removed, and a member with expenses or
    /// settlements in the group cannot be removed. Returns true when it was removed.
    @discardableResult
    func removeMember(groupID: UUID, id: ParticipantID) async -> Bool {
        await perform {
            guard id != self.environment.user else { throw AppError.cannotRemoveYourself }
            let expenses = try await self.environment.expenseRepository.sharedExpenses(inGroup: groupID)
            let settlements = try await self.environment.settlementRepository.settlements(inGroup: groupID)
            let paidOrShared = expenses.contains { record in
                record.payer == id || record.shares.contains { $0.participant == id }
            }
            let settled = settlements.contains { $0.from == id || $0.to == id }
            guard !paidOrShared, !settled else { throw AppError.memberHasHistory }
            _ = try await self.environment.groupService.removeMember(fromGroup: groupID, id: id)
        }
    }

    /// Adds a category to the budget. The limit is parsed from `limitText`. Returns true when it was saved.
    @discardableResult
    func addCategory(name: String, limitText: String) async -> Bool {
        await perform {
            let limit = try AmountParser.parse(limitText)
            _ = try await self.environment.budgetService.addCategory(
                toBudget: self.environment.budgetID,
                name: name,
                limit: limit
            )
        }
    }

    // MARK: - Private

    /// Runs one action. On success reloads everything and returns true. On failure shows the
    /// error's message, keeps the previous values and returns false.
    private func perform(_ action: () async throws -> Void) async -> Bool {
        do {
            try await action()
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        await load()
        return true
    }

    var budgetRemainingText: String { text(summary.map { $0.budgetRemaining }) }
    var cashChangeText: String { text(summary.map { $0.cashChange }) }
    var personalSpendingText: String { text(summary.map { $0.personalSpending }) }
    var receivablesText: String { text(summary.map { $0.receivables }) }
    var payablesText: String { text(summary.map { $0.payables }) }

    private func text(_ value: Decimal?) -> String {
        guard let value else { return "—" }
        return RupeeFormatter.string(from: value)
    }
}

private extension AppModel {
    /// Loads each group with its expenses, settlements and open debts, in stored order.
    private func loadGroups() async throws -> [GroupOverview] {
        var overviews: [GroupOverview] = []
        for group in try await environment.groupService.groups() {
            let expenses = try await environment.expenseRepository
                .sharedExpenses(inGroup: group.id)
                .sorted { $0.recordedAt > $1.recordedAt }
            let settlements = try await environment.settlementRepository
                .settlements(inGroup: group.id)
                .sorted { $0.recordedAt > $1.recordedAt }
            let obligations = BalanceEngine().obligations(
                expenses: try expenses.map { try $0.expense() },
                settlements: settlements
            )
            overviews.append(GroupOverview(
                group: group,
                expenses: expenses,
                settlements: settlements,
                obligations: obligations
            ))
        }
        return overviews
    }

    /// Builds the activity list, newest first. Personal shares of group expenses are left out,
    /// because the group expense they belong to is listed instead.
    private func activityItems(personal: [PersonalExpense], budget: Budget, groups: [GroupOverview]) -> [ActivityItem] {
        var items: [ActivityItem] = []

        for expense in personal where expense.sharedExpenseID == nil {
            let categoryName = expense.categoryID.flatMap { id in
                budget.categories.first { $0.id == id }?.name
            }
            items.append(ActivityItem(
                id: expense.id,
                kind: .personal,
                title: expense.title,
                subtitle: categoryName ?? budget.name,
                amount: expense.amount.amount,
                date: expense.recordedAt
            ))
        }

        for overview in groups {
            for record in overview.expenses {
                items.append(ActivityItem(
                    id: record.id,
                    kind: .groupExpense,
                    title: record.title,
                    subtitle: overview.group.name,
                    amount: record.total.amount,
                    date: record.recordedAt
                ))
            }
            for settlement in overview.settlements {
                let payer = displayName(of: settlement.from, in: overview.group)
                let payee = displayName(of: settlement.to, in: overview.group)
                items.append(ActivityItem(
                    id: settlement.id,
                    kind: .settlement,
                    title: "\(payer) paid \(payee)",
                    subtitle: overview.group.name,
                    amount: settlement.amount.amount,
                    date: settlement.recordedAt
                ))
            }
        }

        return items.sorted { $0.date > $1.date }
    }

    /// "Zain Ali" becomes "zain-ali": trimmed, lower case, with each run of whitespace replaced by "-".
    private static func memberID(from name: String) -> String {
        name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: "-")
    }
}
