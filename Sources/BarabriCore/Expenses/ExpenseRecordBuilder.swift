import Foundation

/// Validates an `ExpenseRequest` and builds the `SharedExpenseRecord` for it, without saving anything.
struct ExpenseRecordBuilder: Sendable {
    let groups: any GroupRepository

    /// Runs every check and builds the record, without saving it.
    func makeRecord(_ request: ExpenseRequest) async throws -> SharedExpenseRecord {
        let trimmedTitle = request.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { throw BarabriError.emptyName }
        guard request.total > 0 else { throw BarabriError.invalidAmount }
        guard !request.participants.isEmpty else { throw BarabriError.noParticipants }
        guard Set(request.participants).count == request.participants.count else {
            throw BarabriError.duplicateParticipant
        }

        let group = try await groups.requireGroup(id: request.groupID)
        try group.requireMembers([request.payer] + request.participants)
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
