import Foundation
import os

private let logger = Logger(subsystem: "com.barabri.core", category: "ExpenseService")

/// Records shared expenses for a group. Every request is validated before anything is saved.
public struct ExpenseService: Sendable {
    private let expenses: any ExpenseRepository
    private let groups: any GroupRepository

    public init(expenses: any ExpenseRepository, groups: any GroupRepository) {
        self.expenses = expenses
        self.groups = groups
    }

    /// Validates the request, splits the total, and saves it as a shared expense.
    ///
    /// Validation runs in a fixed order and stops at the first failure. Nothing is saved when this throws.
    /// - Throws: `BarabriError` describing the first rule the request breaks.
    public func addExpense(_ request: ExpenseRequest) async throws -> SharedExpenseRecord {
        do {
            let record = try await makeRecord(request)
            // The save is the last step that can fail, so a rejected request leaves no trace.
            try await expenses.save(record)
            logger.info("Shared expense saved")
            return record
        } catch {
            logger.error("addExpense rejected: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// Records a shared expense from labelled arguments.
    @available(*, deprecated, message: "Use addExpense(_:)")
    public func addExpense(
        groupID: UUID,
        title: String,
        total: Decimal,
        payer: ParticipantID,
        participants: [ParticipantID],
        split: SplitType,
        recordedAt: Date = Date()
    ) async throws -> SharedExpenseRecord {
        try await addExpense(
            ExpenseRequest(
                groupID: groupID,
                title: title,
                total: total,
                payer: payer,
                participants: participants,
                split: split,
                recordedAt: recordedAt
            )
        )
    }

    /// Returns every shared expense recorded in the group.
    public func expenses(inGroup groupID: UUID) async throws -> [SharedExpenseRecord] {
        try await expenses.sharedExpenses(inGroup: groupID)
    }

    // MARK: - Private

    /// Runs every check and builds the record, without saving it.
    private func makeRecord(_ request: ExpenseRequest) async throws -> SharedExpenseRecord {
        let trimmedTitle = request.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { throw BarabriError.emptyName }
        guard request.total > 0 else { throw BarabriError.invalidAmount }
        guard !request.participants.isEmpty else { throw BarabriError.noParticipants }
        guard Set(request.participants).count == request.participants.count else {
            throw BarabriError.duplicateParticipant
        }

        guard let group = try await groups.group(id: request.groupID) else { throw BarabriError.groupNotFound }
        let memberIDs = Set(group.members.map(\.id))
        guard memberIDs.contains(request.payer),
              request.participants.allSatisfy({ memberIDs.contains($0) }) else {
            throw BarabriError.memberNotFound
        }
        guard request.participants.contains(request.payer) else { throw BarabriError.payerNotFound }

        // Factory method: the split type's creator chooses the concrete strategy. This code never names one.
        let allocations = try request.split.creator.allocate(total: request.total, participants: request.participants)
        let expense = try Expense(total: request.total, payer: request.payer, allocations: allocations)
        return try SharedExpenseRecord(
            groupID: request.groupID,
            title: trimmedTitle,
            expense: expense,
            recordedAt: request.recordedAt
        )
    }
}
