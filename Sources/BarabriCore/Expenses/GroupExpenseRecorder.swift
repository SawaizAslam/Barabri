import Foundation
import os

private let logger = Logger(subsystem: "com.barabri.core", category: "GroupExpenseRecorder")

/// Records a shared expense and the user's own share of it as personal spending, in one atomic save,
/// so the expense can never exist without its share (or the share without the expense).
public struct GroupExpenseRecorder: Sendable {
    private let expenses: any AtomicGroupExpenseRepository
    private let groups: any GroupRepository

    public init(expenses: any AtomicGroupExpenseRepository, groups: any GroupRepository) {
        self.expenses = expenses
        self.groups = groups
    }

    /// Validates like `ExpenseService.addExpense(_:)`. The user's share is
    /// `BalanceEngine().calculate(for: user, expenses: [expense]).personalExpense`; when it is above
    /// zero a `PersonalExpense` (budgetID, title = record.title, amount = share,
    /// recordedAt = record.recordedAt, sharedExpenseID = record.id) is saved with the record.
    /// Nothing is saved when this throws.
    /// - Throws: `BarabriError` describing the first rule the request breaks,
    ///   or `.budgetNotFound` when `budgetID` does not exist.
    public func record(
        _ request: ExpenseRequest,
        personalShareFor user: ParticipantID,
        budgetID: UUID
    ) async throws -> SharedExpenseRecord {
        do {
            let record = try await ExpenseRecordBuilder(groups: groups).makeRecord(request)
            let position = BalanceEngine().calculate(for: user, expenses: [try record.expense()])
            let personalShare: PersonalExpense? = try position.personalExpense > 0
                ? PersonalExpense(
                    budgetID: budgetID,
                    title: record.title,
                    amount: Money(position.personalExpense),
                    recordedAt: record.recordedAt,
                    sharedExpenseID: record.id
                )
                : nil
            try await expenses.save(record, personalShare: personalShare)
            logger.info("Shared expense and personal share saved")
            return record
        } catch {
            logger.error("record rejected: \(String(describing: error), privacy: .public)")
            throw error
        }
    }
}
