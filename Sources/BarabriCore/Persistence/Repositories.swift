import Foundation

// Focused repository protocols (ISP): each service depends only on the storage operations it needs,
// and on these abstractions rather than a concrete store (DIP).
//
// Saving a value whose `id` already exists replaces the stored value.

public protocol ExpenseRepository: Sendable {
    func save(_ expense: SharedExpenseRecord) async throws
    func sharedExpenses(inGroup groupID: UUID) async throws -> [SharedExpenseRecord]
    func allSharedExpenses() async throws -> [SharedExpenseRecord]
}

/// Saves a shared expense together with the user's personal share of it, as one indivisible step.
public protocol AtomicGroupExpenseRepository: ExpenseRepository {
    /// Saves both or neither. Throws `.budgetNotFound` (saving nothing) when `personalShare`
    /// names a budget that does not exist.
    func save(_ expense: SharedExpenseRecord, personalShare: PersonalExpense?) async throws
}

public protocol SettlementRepository: Sendable {
    func save(_ settlement: Settlement) async throws
    func settlements(inGroup groupID: UUID) async throws -> [Settlement]
    func allSettlements() async throws -> [Settlement]
}

/// One group's data, read together so a decision about it sees a consistent snapshot.
public struct SettlementLedger: Sendable {
    public let group: ExpenseGroup?
    public let expenses: [SharedExpenseRecord]
    public let settlements: [Settlement]

    public init(group: ExpenseGroup?, expenses: [SharedExpenseRecord], settlements: [Settlement]) {
        self.group = group
        self.expenses = expenses
        self.settlements = settlements
    }
}

public protocol AtomicSettlementRepository: SettlementRepository {
    /// Reads one group's ledger, runs `decide`, and saves its result as one indivisible step.
    /// Saves nothing if `decide` throws.
    func save(
        inGroup groupID: UUID,
        deciding decide: @Sendable (SettlementLedger) throws -> Settlement
    ) async throws -> Settlement
}

public protocol BudgetRepository: Sendable {
    func save(_ budget: Budget) async throws
    func budget(id: UUID) async throws -> Budget?
    func budgets() async throws -> [Budget]
    func save(_ expense: PersonalExpense) async throws
    func personalExpenses(inBudget budgetID: UUID) async throws -> [PersonalExpense]
    func allPersonalExpenses() async throws -> [PersonalExpense]
}

public protocol GroupRepository: Sendable {
    func save(_ group: ExpenseGroup) async throws
    func group(id: UUID) async throws -> ExpenseGroup?
    func groups() async throws -> [ExpenseGroup]
}

/// A group repository that can read, change and save one group as a single indivisible step.
public protocol AtomicGroupRepository: GroupRepository {
    /// Applies `change` to the stored group and saves the result in one step.
    /// Throws `.groupNotFound` if the group does not exist. Saves nothing if `change` throws.
    func update(
        groupID: UUID,
        _ change: @Sendable (inout ExpenseGroup) throws -> Void
    ) async throws -> ExpenseGroup
}
