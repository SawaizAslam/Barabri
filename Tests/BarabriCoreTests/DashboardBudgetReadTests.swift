import XCTest
@testable import BarabriCore

/// `BudgetService.personalExpenses(budgetID:)`: the personal expenses recorded in one budget.
final class DashboardBudgetReadTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")

    /// 2025-01-01T00:00:00Z, fixed so every record is deterministic.
    private let fixedDate = Date(timeIntervalSince1970: 1_735_689_600)

    func testPersonalExpensesReturnsTheExpensesOfThatBudget() async throws {
        let store = JSONFileStore(fileURL: nil)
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
        let service = BudgetService(repository: JSONBudgetRepository(store: store))
        let budget = try await service.createBudget(name: "Ali's budget", limit: 50_000)
        let otherBudget = try await service.createBudget(name: "Other", limit: 10_000)
        let recorder = GroupExpenseRecorder(expenses: JSONExpenseRepository(store: store), groups: groupRepo)

        let lunch = try await service.recordExpense(
            budgetID: budget.id,
            title: "Lunch",
            amount: 500,
            recordedAt: fixedDate
        )
        // Ali pays 3,000 split equally among three: Ali's linked share is 1,000.
        let record = try await recorder.record(
            ExpenseRequest(
                groupID: group.id,
                title: "Groceries",
                total: 3000,
                payer: ali,
                participants: [ali, ahmed, sara],
                split: .equal,
                recordedAt: fixedDate
            ),
            personalShareFor: ali,
            budgetID: budget.id
        )
        _ = try await service.recordExpense(
            budgetID: otherBudget.id,
            title: "Elsewhere",
            amount: 700,
            recordedAt: fixedDate
        )

        let expenses = try await service.personalExpenses(budgetID: budget.id)

        XCTAssertEqual(expenses.count, 2)
        XCTAssertTrue(expenses.contains(lunch))
        let share = try XCTUnwrap(expenses.first { $0.sharedExpenseID == record.id })
        XCTAssertEqual(share.amount, try Money(1000))
        XCTAssertTrue(expenses.allSatisfy { $0.budgetID == budget.id })
    }

    func testPersonalExpensesForUnknownBudgetThrowsBudgetNotFound() async throws {
        let service = BudgetService(repository: JSONBudgetRepository(store: JSONFileStore(fileURL: nil)))

        do {
            _ = try await service.personalExpenses(budgetID: UUID())
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BarabriError, .budgetNotFound)
        }
    }
}
