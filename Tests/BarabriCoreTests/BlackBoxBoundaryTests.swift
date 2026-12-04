import XCTest
@testable import BarabriCore

/// Executes the black-box boundary cases that the M2 test design (SE431 M2 §4.2) marked "GAP".
/// Each test name starts with its case ID so the test report traces back to the design and the RTM.
final class BlackBoxBoundaryTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")
    private let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - Helpers

    private struct GroupFixture {
        let store: JSONFileStore
        let expenses: JSONExpenseRepository
        let groups: JSONGroupRepository
        let group: ExpenseGroup
    }

    /// One in-memory store with a "Trip" group: Ali, Ahmed and Sara.
    private func makeGroupFixture() async throws -> GroupFixture {
        let store = JSONFileStore(fileURL: nil)
        let groups = JSONGroupRepository(store: store)
        let group = ExpenseGroup(
            name: "Trip",
            members: [
                Member(id: ali, name: "Ali"),
                Member(id: ahmed, name: "Ahmed"),
                Member(id: sara, name: "Sara")
            ]
        )
        try await groups.save(group)
        return GroupFixture(store: store, expenses: JSONExpenseRepository(store: store), groups: groups, group: group)
    }

    private func request(
        _ fixture: GroupFixture,
        title: String = "Dinner",
        total: Decimal,
        participants: [ParticipantID]
    ) -> ExpenseRequest {
        ExpenseRequest(
            groupID: fixture.group.id,
            title: title,
            total: total,
            payer: ali,
            participants: participants,
            split: .equal,
            recordedAt: fixedDate
        )
    }

    private func shareMap(_ record: SharedExpenseRecord) -> [ParticipantID: Decimal] {
        Dictionary(uniqueKeysWithValues: record.shares.map { ($0.participant, $0.amount.amount) })
    }

    private func assertThrows(
        _ expected: BarabriError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ work: () async throws -> Void
    ) async {
        do {
            try await work()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? BarabriError, expected, file: file, line: line)
        }
    }

    // MARK: - FR-04 shared expense

    func testBB04_1_TotalMinusOneCentIsRejectedAndNothingIsSaved() async throws {
        let fixture = try await makeGroupFixture()
        let service = ExpenseService(expenses: fixture.expenses, groups: fixture.groups)

        await assertThrows(.invalidAmount) {
            let minusOneCent = Decimal(string: "-0.01")!
            _ = try await service.addExpense(self.request(fixture, total: minusOneCent, participants: [self.ali]))
        }
        let saved = try await fixture.expenses.sharedExpenses(inGroup: fixture.group.id)
        XCTAssertTrue(saved.isEmpty)
    }

    func testBB04_3_TotalOfOneCentIsAccepted() async throws {
        let fixture = try await makeGroupFixture()
        let service = ExpenseService(expenses: fixture.expenses, groups: fixture.groups)

        let record = try await service.addExpense(
            request(fixture, total: Decimal(string: "0.01")!, participants: [ali])
        )

        XCTAssertEqual(record.total.amount, Decimal(string: "0.01")!)
        XCTAssertEqual(shareMap(record), [ali: Decimal(string: "0.01")!])
    }

    func testBB04_6_PayerAsOnlyParticipantPaysTheWholeTotal() async throws {
        let fixture = try await makeGroupFixture()
        let service = ExpenseService(expenses: fixture.expenses, groups: fixture.groups)

        let record = try await service.addExpense(request(fixture, total: 3000, participants: [ali]))

        XCTAssertEqual(shareMap(record), [ali: 3000])
    }

    func testBB04_12_SpacesOnlyTitleIsRejectedAndOneCharacterTitleIsAccepted() async throws {
        let fixture = try await makeGroupFixture()
        let service = ExpenseService(expenses: fixture.expenses, groups: fixture.groups)

        await assertThrows(.emptyName) {
            _ = try await service.addExpense(self.request(fixture, title: "   ", total: 100, participants: [self.ali]))
        }
        let record = try await service.addExpense(request(fixture, title: "a", total: 100, participants: [ali]))
        XCTAssertEqual(record.title, "a")
        let saved = try await fixture.expenses.sharedExpenses(inGroup: fixture.group.id)
        XCTAssertEqual(saved.count, 1)
    }

    // MARK: - FR-05 equal split

    func testBB05_3_OneCentSplitEquallyBetweenTwoGivesTheCentToTheFirst() throws {
        let allocations = try EqualSplitStrategy().allocate(total: Decimal(string: "0.01")!, participants: [ali, ahmed])

        XCTAssertEqual(allocations, [ali: Decimal(string: "0.01")!, ahmed: 0])
    }

    // MARK: - FR-06 exact split

    func testBB06_3_ExactAmountsOneCentOverTheTotalAreRejected() {
        let strategy = ExactAmountSplitStrategy(requestedAllocations: [ali: 500, ahmed: Decimal(string: "500.01")!])

        XCTAssertThrowsError(try strategy.allocate(total: 1000, participants: [ali, ahmed])) { error in
            XCTAssertEqual(error as? BarabriError, .invalidAllocationTotal)
        }
    }

    func testBB06_4_ExactSplitWithAZeroShareIsAccepted() throws {
        let strategy = ExactAmountSplitStrategy(requestedAllocations: [ali: 1000, ahmed: 0])

        let allocations = try strategy.allocate(total: 1000, participants: [ali, ahmed])

        XCTAssertEqual(allocations, [ali: 1000, ahmed: 0])
    }

    // MARK: - FR-07 percentage split

    func testBB07_1_PercentagesSummingTo9999AreRejected() {
        let strategy = PercentageSplitStrategy(percentages: [ali: 50, ahmed: Decimal(string: "49.99")!])

        XCTAssertThrowsError(try strategy.allocate(total: 1000, participants: [ali, ahmed])) { error in
            XCTAssertEqual(error as? BarabriError, .invalidPercentageTotal)
        }
    }

    func testBB07_3_PercentagesSummingTo10001AreRejected() {
        let strategy = PercentageSplitStrategy(percentages: [ali: 50, ahmed: Decimal(string: "50.01")!])

        XCTAssertThrowsError(try strategy.allocate(total: 1000, participants: [ali, ahmed])) { error in
            XCTAssertEqual(error as? BarabriError, .invalidPercentageTotal)
        }
    }

    func testBB07_4_ZeroAndHundredPercentAreAccepted() throws {
        let strategy = PercentageSplitStrategy(percentages: [ali: 0, ahmed: 100])

        let allocations = try strategy.allocate(total: 1000, participants: [ali, ahmed])

        XCTAssertEqual(allocations, [ali: 0, ahmed: 1000])
    }

    // MARK: - FR-10 settlement

    func testBB10_2_SettlingOneCentIsSavedAndLeavesTheRest() async throws {
        let fixture = try await makeGroupFixture()
        let expense = try Expense(total: 3000, payer: ali, allocations: [ali: 1000, ahmed: 2000])
        let record = try SharedExpenseRecord(groupID: fixture.group.id, title: "Dinner", expense: expense)
        try await fixture.expenses.save(record)
        let settlements = JSONSettlementRepository(store: fixture.store)
        let service = SettlementService(settlements: settlements, expenses: fixture.expenses, groups: fixture.groups)

        _ = try await service.recordSettlement(SettlementRequest(
            groupID: fixture.group.id,
            from: ahmed,
            to: ali,
            amount: Decimal(string: "0.01")!,
            method: .cash,
            recordedAt: fixedDate
        ))

        let remaining = try await service.outstanding(groupID: fixture.group.id, from: ahmed, to: ali)
        XCTAssertEqual(remaining, Decimal(string: "1999.99")!)
        let saved = try await settlements.settlements(inGroup: fixture.group.id)
        XCTAssertEqual(saved.count, 1)
    }

    // MARK: - FR-01 budget

    func testBB01_2_BudgetLimitOfOneCentIsCreated() async throws {
        let service = BudgetService(repository: JSONBudgetRepository(store: JSONFileStore(fileURL: nil)))

        let budget = try await service.createBudget(name: "Tiny", limit: Decimal(string: "0.01")!)

        XCTAssertEqual(budget.limit.amount, Decimal(string: "0.01")!)
    }

    func testBB01_6_SpendingExactlyTheLimitLeavesZeroAndIsNotOverBudget() async throws {
        let service = BudgetService(repository: JSONBudgetRepository(store: JSONFileStore(fileURL: nil)))
        let budget = try await service.createBudget(name: "Monthly", limit: 50000)

        _ = try await service.recordExpense(budgetID: budget.id, title: "Rent", amount: 50000, recordedAt: fixedDate)
        let summary = try await service.summary(budgetID: budget.id)

        XCTAssertEqual(summary.remaining, 0)
        XCTAssertFalse(summary.isOverBudget)
    }
}
