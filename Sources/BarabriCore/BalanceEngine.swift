import Foundation

public struct BalanceEngine: Sendable {
    public init() {}

    public func calculate(for expense: Expense) -> BalanceResult {
        let personalShare = expense.allocations[expense.payer, default: 0]
        let receivables = expense.allocations
            .filter { $0.key != expense.payer && $0.value > 0 }
        return BalanceResult(
            cashChange: -expense.total,
            personalExpense: personalShare,
            receivables: receivables,
            payables: [:]
        )
    }
}

// MARK: - Net balances

/// Directional key for a gross debt: `debtor` owes `creditor`.
private struct DebtKey: Hashable {
    let debtor: ParticipantID
    let creditor: ParticipantID
}

extension BalanceEngine {
    /// Net pairwise obligations across many expenses and settlements.
    ///
    /// Each expense adds every non-payer's positive share to what that person owes the payer.
    /// Each `.completed` settlement subtracts its amount from what `from` owes `to`.
    /// `.pending` settlements are ignored. For each pair of people, the two directions are
    /// offset against each other, leaving at most one obligation per pair. A settlement larger
    /// than the debt it pays shows up as an obligation in the other direction.
    ///
    /// Returns only amounts greater than zero, sorted by debtor, then creditor.
    public func obligations(expenses: [Expense], settlements: [Settlement] = []) -> [Obligation] {
        let owes = grossDebts(expenses: expenses, settlements: settlements)

        var visited = Set<DebtKey>()
        var result: [Obligation] = []
        for (key, gross) in owes {
            guard !visited.contains(key) else { continue }
            let reverseKey = DebtKey(debtor: key.creditor, creditor: key.debtor)
            visited.insert(key)
            visited.insert(reverseKey)

            let net = gross - owes[reverseKey, default: 0]
            if net > 0 {
                result.append(Obligation(debtor: key.debtor, creditor: key.creditor, amount: net))
            } else if net < 0 {
                result.append(Obligation(debtor: key.creditor, creditor: key.debtor, amount: -net))
            }
        }

        return result.sorted { lhs, rhs in
            if lhs.debtor.value != rhs.debtor.value {
                return lhs.debtor.value < rhs.debtor.value
            }
            return lhs.creditor.value < rhs.creditor.value
        }
    }

    /// What `debtor` currently owes `creditor` after netting. Returns 0 when nothing is owed
    /// or when the debt runs the other way.
    public func outstanding(
        from debtor: ParticipantID,
        to creditor: ParticipantID,
        expenses: [Expense],
        settlements: [Settlement] = []
    ) -> Decimal {
        obligations(expenses: expenses, settlements: settlements)
            .first { $0.debtor == debtor && $0.creditor == creditor }?
            .amount ?? 0
    }

    /// One participant's position across many expenses and settlements.
    ///
    /// - `cashChange`: minus the totals of expenses they paid, minus completed settlements they paid,
    ///   plus completed settlements they received.
    /// - `personalExpense`: the sum of their own shares in every expense, whoever paid.
    /// - `receivables`: who owes them, and how much, after netting (only amounts > 0).
    /// - `payables`: whom they owe, and how much, after netting (only amounts > 0).
    public func calculate(
        for participant: ParticipantID,
        expenses: [Expense],
        settlements: [Settlement] = []
    ) -> BalanceResult {
        let netted = obligations(expenses: expenses, settlements: settlements)
        let flows = settlementFlows(for: participant, in: settlements)
        let balances = positions(of: participant, in: netted)
        return BalanceResult(
            cashChange: -totalPaid(by: participant, in: expenses) - flows.paidOut + flows.receivedIn,
            personalExpense: personalShare(of: participant, in: expenses),
            receivables: balances.receivables,
            payables: balances.payables
        )
    }

    /// Sum of the totals of the expenses `participant` paid for.
    private func totalPaid(by participant: ParticipantID, in expenses: [Expense]) -> Decimal {
        expenses
            .filter { $0.payer == participant }
            .reduce(Decimal(0)) { $0 + $1.total }
    }

    /// Sums of `.completed` settlements that `participant` paid out and received in.
    private func settlementFlows(
        for participant: ParticipantID,
        in settlements: [Settlement]
    ) -> (paidOut: Decimal, receivedIn: Decimal) {
        let completed = settlements.filter { $0.status == .completed }
        let paidOut = completed
            .filter { $0.from == participant }
            .reduce(Decimal(0)) { $0 + $1.amount.amount }
        let receivedIn = completed
            .filter { $0.to == participant }
            .reduce(Decimal(0)) { $0 + $1.amount.amount }
        return (paidOut, receivedIn)
    }

    /// Sum of `participant`'s own share across every expense, whoever paid.
    private func personalShare(of participant: ParticipantID, in expenses: [Expense]) -> Decimal {
        expenses
            .reduce(Decimal(0)) { $0 + $1.allocations[participant, default: 0] }
    }

    /// Splits netted obligations into what others owe `participant` and what `participant` owes.
    private func positions(
        of participant: ParticipantID,
        in obligations: [Obligation]
    ) -> (receivables: Allocations, payables: Allocations) {
        let receivables = obligations
            .filter { $0.creditor == participant }
            .reduce(into: Allocations()) { $0[$1.debtor] = $1.amount }
        let payables = obligations
            .filter { $0.debtor == participant }
            .reduce(into: Allocations()) { $0[$1.creditor] = $1.amount }
        return (receivables, payables)
    }

    /// Signed gross debts keyed by direction. Expenses add shares owed to the payer;
    /// completed settlements subtract from what `from` owes `to`. Pending settlements are skipped.
    private func grossDebts(expenses: [Expense], settlements: [Settlement]) -> [DebtKey: Decimal] {
        var owes: [DebtKey: Decimal] = [:]

        for expense in expenses {
            for (participant, share) in expense.allocations where participant != expense.payer && share > 0 {
                owes[DebtKey(debtor: participant, creditor: expense.payer), default: 0] += share
            }
        }

        for settlement in settlements where settlement.status == .completed {
            owes[DebtKey(debtor: settlement.from, creditor: settlement.to), default: 0] -= settlement.amount.amount
        }

        return owes
    }
}
