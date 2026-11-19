import Foundation
import os

private let logger = Logger(subsystem: "com.barabri.core", category: "SettlementService")

/// Records settlements between members of a group, checked against the debt `BalanceEngine` reports.
///
/// Payment methods are labels only: no payment provider is contacted and no money is moved.
///
/// The debt check and the save happen as one step inside the store (`AtomicSettlementRepository`), so
/// simultaneous settlements for the same debt can never together exceed it.
public struct SettlementService: Sendable {
    private let settlements: any AtomicSettlementRepository
    private let expenses: any ExpenseRepository
    private let groups: any GroupRepository
    private let balanceEngine: BalanceEngine

    public init(
        settlements: any AtomicSettlementRepository,
        expenses: any ExpenseRepository,
        groups: any GroupRepository,
        balanceEngine: BalanceEngine = BalanceEngine()
    ) {
        self.settlements = settlements
        self.expenses = expenses
        self.groups = groups
        self.balanceEngine = balanceEngine
    }

    /// Records a completed settlement: `from` (the debtor) paid `to` (the creditor) `amount`.
    /// `method` is only a label (cash, bank transfer, Easypaisa, JazzCash); no money is moved.
    /// Nothing is saved when it throws.
    public func recordSettlement(_ request: SettlementRequest) async throws -> Settlement {
        do {
            guard request.amount > 0 else { throw BarabriError.invalidAmount }
            guard request.from != request.to else { throw BarabriError.invalidSettlement }

            let engine = balanceEngine
            let settlement = try await settlements.save(inGroup: request.groupID) { ledger in
                try Self.decideSettlement(request, ledger: ledger, balanceEngine: engine)
            }
            logger.info("Settlement recorded with method \(request.method.rawValue, privacy: .public)")
            return settlement
        } catch {
            logger.error("recordSettlement rejected: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// Records a completed settlement from labelled arguments.
    @available(*, deprecated, message: "Use recordSettlement(_:)")
    public func recordSettlement(
        groupID: UUID,
        from: ParticipantID,
        to: ParticipantID,
        amount: Decimal,
        method: SettlementMethod,
        recordedAt: Date = Date()
    ) async throws -> Settlement {
        try await recordSettlement(
            SettlementRequest(
                groupID: groupID,
                from: from,
                to: to,
                amount: amount,
                method: method,
                recordedAt: recordedAt
            )
        )
    }

    /// What `from` currently owes `to` in this group, after expenses and completed settlements.
    public func outstanding(groupID: UUID, from: ParticipantID, to: ParticipantID) async throws -> Decimal {
        _ = try await groups.requireGroup(id: groupID)
        return try await owed(groupID: groupID, from: from, to: to)
    }

    // MARK: - Private

    /// Checks the group, the members and the outstanding debt against one ledger snapshot, then builds
    /// the settlement. Pure and synchronous: it runs inside the store's atomic save and saves nothing itself.
    private static func decideSettlement(
        _ request: SettlementRequest,
        ledger: SettlementLedger,
        balanceEngine: BalanceEngine
    ) throws -> Settlement {
        guard let group = ledger.group else { throw BarabriError.groupNotFound }
        try group.requireMembers([request.from, request.to])

        let domainExpenses = try ledger.expenses.map { try $0.expense() }
        let outstandingAmount = balanceEngine.outstanding(
            from: request.from,
            to: request.to,
            expenses: domainExpenses,
            settlements: ledger.settlements
        )
        guard request.amount <= outstandingAmount else { throw BarabriError.settlementExceedsObligation }

        return Settlement(
            groupID: request.groupID,
            from: request.from,
            to: request.to,
            amount: try Money(request.amount),
            method: request.method,
            status: .completed,
            recordedAt: request.recordedAt
        )
    }

    /// The netted amount `from` owes `to` in the group. All arithmetic is delegated to `BalanceEngine`.
    private func owed(groupID: UUID, from: ParticipantID, to: ParticipantID) async throws -> Decimal {
        let expenseRecords = try await expenses.sharedExpenses(inGroup: groupID)
        let domainExpenses = try expenseRecords.map { try $0.expense() }
        let settlementRecords = try await settlements.settlements(inGroup: groupID)
        return balanceEngine.outstanding(
            from: from,
            to: to,
            expenses: domainExpenses,
            settlements: settlementRecords
        )
    }
}
