import Foundation
import BarabriCore

/// One group as the app shows it: its shared expenses, settlements and what is still owed.
struct GroupOverview: Identifiable, Equatable {
    let group: ExpenseGroup
    /// Shared expenses in this group, newest first.
    let expenses: [SharedExpenseRecord]
    /// Settlements in this group, newest first.
    let settlements: [Settlement]
    /// Net debts in this group, from `BalanceEngine().obligations(expenses:settlements:)`.
    let obligations: [Obligation]

    var id: UUID { group.id }

    /// The total of every shared expense in the group.
    var totalSpent: Decimal {
        expenses.reduce(Decimal(0)) { $0 + $1.total.amount }
    }

    /// The user's net position in this group. Positive means others owe the user, negative means the user owes.
    func net(for user: ParticipantID) -> Decimal {
        let owedToUser = obligations
            .filter { $0.creditor == user }
            .reduce(Decimal(0)) { $0 + $1.amount }
        let userOwes = obligations
            .filter { $0.debtor == user }
            .reduce(Decimal(0)) { $0 + $1.amount }
        return owedToUser - userOwes
    }
}

/// One line in the activity list.
struct ActivityItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case personal, groupExpense, settlement
    }

    /// The id of the underlying record.
    let id: UUID
    let kind: Kind
    /// The expense title, or "Ahmed paid You" for a settlement.
    let title: String
    /// The group name for group items, or the category or budget name for personal items.
    let subtitle: String
    let amount: Decimal
    let date: Date
}

/// Reasons the app refuses an action before it reaches the core services.
enum AppError: LocalizedError, Equatable {
    case cannotRemoveYourself
    case memberHasHistory

    var errorDescription: String? {
        switch self {
        case .cannotRemoveYourself: "You can't remove yourself from a group."
        case .memberHasHistory: "This member has expenses or settlements in the group, so they can't be removed."
        }
    }
}
