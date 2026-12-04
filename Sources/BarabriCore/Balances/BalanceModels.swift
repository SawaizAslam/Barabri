import Foundation

public struct Expense: Equatable, Sendable {
    public let total: Decimal
    public let payer: ParticipantID
    public let allocations: Allocations

    /// Creates an expense. `total` must be greater than zero, and no share may be negative
    /// (zero shares are allowed). Throws `BarabriError.invalidAmount` otherwise.
    public init(total: Decimal, payer: ParticipantID, allocations: Allocations) throws {
        guard total > 0 else { throw BarabriError.invalidAmount }
        guard allocations.values.allSatisfy({ $0 >= 0 }) else { throw BarabriError.invalidAmount }
        guard allocations[payer] != nil else { throw BarabriError.payerNotFound }
        guard allocations.values.reduce(0, +) == total else { throw BarabriError.invalidAllocationTotal }
        self.total = total
        self.payer = payer
        self.allocations = allocations
    }
}

public struct BalanceResult: Equatable, Sendable {
    public let cashChange: Decimal
    public let personalExpense: Decimal
    public let receivables: Allocations
    public let payables: Allocations
}

/// A net debt inside one group: `debtor` owes `creditor` `amount` (always > 0).
public struct Obligation: Equatable, Sendable {
    public let debtor: ParticipantID
    public let creditor: ParticipantID
    public let amount: Decimal

    public init(debtor: ParticipantID, creditor: ParticipantID, amount: Decimal) {
        self.debtor = debtor
        self.creditor = creditor
        self.amount = amount
    }
}
