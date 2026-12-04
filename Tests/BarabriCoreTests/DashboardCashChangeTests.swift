import XCTest
@testable import BarabriCore

/// `DashboardSummary.cashChange` = group cash change (shared expenses paid, settlements paid and received)
/// minus personal expenses that have no `sharedExpenseID`. A personal expense linked to a shared expense is
/// the user's share of money already counted in the group figure, so it must not be subtracted again.
final class DashboardCashChangeTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")

    /// 2025-01-01T00:00:00Z, fixed so every record is deterministic.
    private let fixedDate = Date(timeIntervalSince1970: 1_735_689_600)

    /// Real repositories over one in-memory store, seeded with "Flatmates" (ali, ahmed, sara)
    /// and Ali's budget (limit 50,000).
    private struct Fixture {
        let budgetService: BudgetService
        let expenseRepo: JSONExpenseRepository
        let settlementRepo: JSONSettlementRepository
        let recorder: GroupExpenseRecorder
        let group: ExpenseGroup
        let budget: Budget
    }

    private func makeFixture() async throws -> Fixture {
        let store = JSONFileStore(fileURL: nil)
        let budgetRepo = JSONBudgetRepository(store: store)
        let expenseRepo = JSONExpenseRepository(store: store)
        let settlementRepo = JSONSettlementRepository(store: store)
        let groupRepo = JSONGroupRepository(store: store)
        let group = ExpenseGroup(
            name: "Flatmates",
            members: [
                Member(id: ali, name: "Ali"),
                Member(id: ahmed, name: "Ahmed"),
                Member(id: sara, name: "Sara")
            ]
        )
        try await groupRepo.save(group)
        let budgetService = BudgetService(repository: budgetRepo)
        let budget = try await budgetService.createBudget(name: "Ali's budget", limit: 50_000)
        return Fixture(
            budgetService: budgetService,
            expenseRepo: expenseRepo,
            settlementRepo: settlementRepo,
            recorder: GroupExpenseRecorder(expenses: expenseRepo, groups: groupRepo),
            group: group,
            budget: budget
        )
    }

    private func makeFacade(fixture: Fixture) -> DashboardFacade {
        DashboardFacade(
            user: ali,
            budgetID: fixture.budget.id,
            budgetService: fixture.budgetService,
            expenses: fixture.expenseRepo,
            settlements: fixture.settlementRepo
        )
    }

    /// The Ali anchor: Ali pays 3,000 split equally among ali, ahmed and sara (1,000 each).
    /// The recorder saves Ali's 1,000 share into the budget with `sharedExpenseID` set.
    @discardableResult
    private func recordAnchor(_ fixture: Fixture) async throws -> SharedExpenseRecord {
        try await fixture.recorder.record(
            ExpenseRequest(
                groupID: fixture.group.id,
                title: "Groceries",
                total: 3000,
                payer: ali,
                participants: [ali, ahmed, sara],
                split: .equal,
                recordedAt: fixedDate
            ),
            personalShareFor: ali,
            budgetID: fixture.budget.id
        )
    }

    private func recordPersonalExpense(_ fixture: Fixture, amount: Decimal) async throws {
        _ = try await fixture.budgetService.recordExpense(
            budgetID: fixture.budget.id,
            title: "Lunch",
            amount: amount,
            recordedAt: fixedDate
        )
    }

    // MARK: - Tests

    func testUnlinkedPersonalExpenseReducesCashChange() async throws {
        let fixture = try await makeFixture()
        try await recordPersonalExpense(fixture, amount: 500)

        let summary = try await makeFacade(fixture: fixture).loadSummary()

        // Group cash change 0, minus the unlinked personal expense 500 = -500.
        XCTAssertEqual(summary.cashChange, -500)
        // Personal spending: 500. Budget remaining: 50,000 - 500 = 49,500.
        XCTAssertEqual(summary.personalSpending, 500)
        XCTAssertEqual(summary.budgetRemaining, 49_500)
    }

    func testLinkedShareIsNotCountedTwiceInCashChange() async throws {
        let fixture = try await makeFixture()
        try await recordAnchor(fixture)

        let summary = try await makeFacade(fixture: fixture).loadSummary()

        // Ali paid 3,000 out of pocket: group cash change -3,000. Ali's 1,000 share is linked
        // (sharedExpenseID set), so it is not subtracted again: -3,000, not -4,000.
        XCTAssertEqual(summary.cashChange, -3000)
        // Personal spending is Ali's share only: 3,000 / 3 = 1,000.
        XCTAssertEqual(summary.personalSpending, 1000)
        // Ahmed and Sara owe 1,000 each: 2,000.
        XCTAssertEqual(summary.receivables, 2000)
    }

    func testLinkedShareAndUnlinkedPersonalExpenseTogether() async throws {
        let fixture = try await makeFixture()
        try await recordAnchor(fixture)
        try await recordPersonalExpense(fixture, amount: 500)

        let summary = try await makeFacade(fixture: fixture).loadSummary()

        // Group -3,000, minus the unlinked 500 (the linked 1,000 is not subtracted) = -3,500.
        XCTAssertEqual(summary.cashChange, -3500)
        // Personal spending: 1,000 share + 500 = 1,500.
        XCTAssertEqual(summary.personalSpending, 1500)
    }

    func testSettlementReceivedAddsToCashChangeWithLinkedShare() async throws {
        let fixture = try await makeFixture()
        try await recordAnchor(fixture)
        try await fixture.settlementRepo.save(
            Settlement(
                groupID: fixture.group.id,
                from: ahmed,
                to: ali,
                amount: try Money(500),
                method: .cash,
                status: .completed,
                recordedAt: fixedDate
            )
        )

        let summary = try await makeFacade(fixture: fixture).loadSummary()

        // Group: -3,000 paid + 500 received from Ahmed = -2,500. No unlinked personal expenses.
        XCTAssertEqual(summary.cashChange, -2500)
        // Receivables: 2,000 - 500 settled = 1,500.
        XCTAssertEqual(summary.receivables, 1500)
    }
}
