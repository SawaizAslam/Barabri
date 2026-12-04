import XCTest
@testable import BarabriCore

/// White-box basis-path gap cases B1-B5 for `BalanceEngine.obligations` and `outstanding`.
final class BalanceEngineGapTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")

    private func completedSettlement(
        from debtor: ParticipantID,
        to creditor: ParticipantID,
        amount: Decimal
    ) throws -> Settlement {
        Settlement(
            groupID: UUID(),
            from: debtor,
            to: creditor,
            amount: try Money(amount),
            method: .cash,
            status: .completed
        )
    }

    // B1: two obligations with the same debtor are ordered by creditor.
    func testB1SameDebtorObligationsSortedByCreditor() throws {
        let first = try Expense(total: 900, payer: ali, allocations: [ali: 300, ahmed: 300, sara: 300])
        let second = try Expense(total: 600, payer: sara, allocations: [sara: 300, ahmed: 300])

        let result = BalanceEngine().obligations(expenses: [first, second])

        // Hand computation: gross ahmed->ali 300, sara->ali 300 (expense 1), ahmed->sara 300
        // (expense 2). No reverse keys, so nets equal grosses. Sorted by debtor value then
        // creditor value: "ahmed" < "sara"; for ahmed, "ali" < "sara".
        // Expected: [ahmed->ali 300, ahmed->sara 300, sara->ali 300].
        XCTAssertEqual(result, [
            Obligation(debtor: ahmed, creditor: ali, amount: 300),
            Obligation(debtor: ahmed, creditor: sara, amount: 300),
            Obligation(debtor: sara, creditor: ali, amount: 300)
        ])
    }

    // B2: two expenses accumulate into the same debtor->creditor key.
    func testB2RepeatedDebtorCreditorPairIsSummed() throws {
        let first = try Expense(total: 1000, payer: ali, allocations: [ali: 600, ahmed: 400])
        let second = try Expense(total: 500, payer: ali, allocations: [ali: 250, ahmed: 250])

        let result = BalanceEngine().obligations(expenses: [first, second])

        // Hand computation: ahmed->ali = 400 + 250 = 650; no reverse debt.
        // Expected: [ahmed->ali 650].
        XCTAssertEqual(result, [Obligation(debtor: ahmed, creditor: ali, amount: 650)])
    }

    // B3: opposing debts that cancel exactly leave no obligation.
    func testB3ExactlyCancellingDebtsGiveNoObligation() throws {
        let first = try Expense(total: 1000, payer: ali, allocations: [ali: 500, ahmed: 500])
        let second = try Expense(total: 1000, payer: ahmed, allocations: [ali: 500, ahmed: 500])

        let result = BalanceEngine().obligations(expenses: [first, second])

        // Hand computation: ahmed->ali 500, ali->ahmed 500; net = 500 - 500 = 0 (neither > 0 nor < 0).
        // Expected: [].
        XCTAssertEqual(result, [])
    }

    // B4: the payer holds the only share, so nobody owes anyone.
    func testB4PayerOnlyShareGivesNoObligation() throws {
        let expense = try Expense(total: 500, payer: ali, allocations: [ali: 500])

        let result = BalanceEngine().obligations(expenses: [expense])

        // Hand computation: the only allocation is the payer's own, skipped by
        // `participant != expense.payer`; gross map is empty.
        // Expected: [].
        XCTAssertEqual(result, [])
    }

    // B5: two completed settlements on the same pair are both subtracted.
    func testB5TwoCompletedSettlementsOnSamePairAreBothSubtracted() throws {
        let expense = try Expense(total: 4000, payer: ali, allocations: [ali: 2000, ahmed: 2000])
        let settlements = [
            try completedSettlement(from: ahmed, to: ali, amount: 500),
            try completedSettlement(from: ahmed, to: ali, amount: 700)
        ]
        let engine = BalanceEngine()

        // Hand computation: ahmed->ali gross = 2000 - 500 - 700 = 800; no reverse debt.
        // Expected: outstanding(ahmed -> ali) = 800; obligations = [ahmed->ali 800].
        XCTAssertEqual(engine.outstanding(from: ahmed, to: ali, expenses: [expense], settlements: settlements), 800)
        XCTAssertEqual(
            engine.obligations(expenses: [expense], settlements: settlements),
            [Obligation(debtor: ahmed, creditor: ali, amount: 800)]
        )
    }
}
