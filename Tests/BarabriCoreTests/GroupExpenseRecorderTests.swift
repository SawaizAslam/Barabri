import XCTest
import BarabriCore

/// The error a `RecorderFailingWriter` throws in place of writing.
private struct RecorderSimulatedWriteError: Error {}

/// A test-only writer that fails from the given call onwards (1-based) and counts every call.
/// When it does not fail it performs a real atomic write, so a fresh store can read the file.
private final class RecorderFailingWriter: StoreWriter, @unchecked Sendable {
    private let firstFailingCall: Int
    private let lock = NSLock()
    private var calls = 0

    init(failingFromCall firstFailingCall: Int) {
        self.firstFailingCall = firstFailingCall
    }

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    func write(_ data: Data, to url: URL) throws {
        lock.lock()
        calls += 1
        let current = calls
        lock.unlock()

        if current >= firstFailingCall {
            throw RecorderSimulatedWriteError()
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }
}

final class GroupExpenseRecorderTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")

    /// 2025-01-01T00:00:00Z, fixed so every record is deterministic.
    private let fixedDate = Date(timeIntervalSince1970: 1_735_689_600)

    private var directoryURL: URL!

    override func setUp() {
        super.setUp()
        directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directoryURL)
        directoryURL = nil
        super.tearDown()
    }

    // MARK: - Fixture

    private struct Fixture {
        let store: JSONFileStore
        let group: ExpenseGroup
        let budget: Budget
        let recorder: GroupExpenseRecorder
    }

    private func makeGroup() -> ExpenseGroup {
        ExpenseGroup(
            name: "Flatmates",
            members: [
                Member(id: ali, name: "Ali"),
                Member(id: ahmed, name: "Ahmed"),
                Member(id: sara, name: "Sara")
            ]
        )
    }

    private func makeBudget() throws -> Budget {
        Budget(name: "Ali's budget", limit: try Money(50_000))
    }

    /// Seeds the group "Flatmates" (ali, ahmed, sara) and Ali's budget (limit 50,000) into `store`.
    private func makeFixture(store: JSONFileStore) async throws -> Fixture {
        let group = makeGroup()
        let budget = try makeBudget()
        try await JSONGroupRepository(store: store).save(group)
        try await JSONBudgetRepository(store: store).save(budget)
        let recorder = GroupExpenseRecorder(
            expenses: JSONExpenseRepository(store: store),
            groups: JSONGroupRepository(store: store)
        )
        return Fixture(store: store, group: group, budget: budget, recorder: recorder)
    }

    private func makeInMemoryFixture() async throws -> Fixture {
        try await makeFixture(store: JSONFileStore(fileURL: nil))
    }

    private func equalRequest(
        groupID: UUID,
        title: String = "Groceries",
        total: Decimal = 3000,
        payer: ParticipantID,
        participants: [ParticipantID]
    ) -> ExpenseRequest {
        ExpenseRequest(
            groupID: groupID,
            title: title,
            total: total,
            payer: payer,
            participants: participants,
            split: .equal,
            recordedAt: fixedDate
        )
    }

    private func assertNothingStored(
        in store: JSONFileStore,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let document = try await store.read()
        XCTAssertTrue(document.sharedExpenses.isEmpty, "No shared expense should be stored", file: file, line: line)
        XCTAssertTrue(document.personalExpenses.isEmpty, "No personal expense should be stored", file: file, line: line)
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
        } catch let error as BarabriError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Expected \(expected), got \(error)", file: file, line: line)
        }
    }

    // MARK: - Recording with a personal share

    func testPayerShareIsSavedTogetherWithTheSharedExpense() async throws {
        let fixture = try await makeInMemoryFixture()

        let record = try await fixture.recorder.record(
            equalRequest(groupID: fixture.group.id, payer: ali, participants: [ali, ahmed, sara]),
            personalShareFor: ali,
            budgetID: fixture.budget.id
        )

        let document = try await fixture.store.read()
        XCTAssertEqual(document.sharedExpenses, [record])

        // 3,000 split equally among 3 people = 1,000 each; Ali's own share is 1,000.
        XCTAssertEqual(document.personalExpenses.count, 1)
        let share = try XCTUnwrap(document.personalExpenses.first)
        XCTAssertEqual(share.amount, try Money(1000))
        XCTAssertEqual(share.budgetID, fixture.budget.id)
        XCTAssertEqual(share.sharedExpenseID, record.id)
        XCTAssertEqual(share.title, record.title)
        XCTAssertEqual(share.title, "Groceries")
        XCTAssertEqual(share.recordedAt, record.recordedAt)
        XCTAssertEqual(share.recordedAt, fixedDate)
        XCTAssertNil(share.categoryID)
    }

    func testNonPayerParticipantShareIsStillRecorded() async throws {
        // BalanceEngine.calculate(for:expenses:) sums the participant's allocation in every expense
        // "whoever paid" (see its doc comment), so a non-payer's personalExpense is NOT 0: it is their
        // allocation. This matches today's DashboardViewModel.addGroupExpense, which uses the same call.
        let fixture = try await makeInMemoryFixture()

        let record = try await fixture.recorder.record(
            equalRequest(groupID: fixture.group.id, payer: ahmed, participants: [ali, ahmed, sara]),
            personalShareFor: ali,
            budgetID: fixture.budget.id
        )

        let document = try await fixture.store.read()
        XCTAssertEqual(document.sharedExpenses, [record])

        // Ahmed pays 3,000 split equally among 3 = 1,000 each; Ali's allocation is 1,000.
        XCTAssertEqual(document.personalExpenses.count, 1)
        let share = try XCTUnwrap(document.personalExpenses.first)
        XCTAssertEqual(share.amount, try Money(1000))
        XCTAssertEqual(share.sharedExpenseID, record.id)
        XCTAssertEqual(share.budgetID, fixture.budget.id)
    }

    func testZeroShareSavesOnlyTheSharedExpense() async throws {
        let fixture = try await makeInMemoryFixture()

        // Ahmed pays 3,000 split equally between Ahmed and Sara (1,500 each). Ali is not a participant,
        // so BalanceEngine gives Ali personalExpense = 0 and no PersonalExpense is built.
        let record = try await fixture.recorder.record(
            equalRequest(groupID: fixture.group.id, payer: ahmed, participants: [ahmed, sara]),
            personalShareFor: ali,
            budgetID: fixture.budget.id
        )

        let document = try await fixture.store.read()
        XCTAssertEqual(document.sharedExpenses, [record])
        XCTAssertTrue(document.personalExpenses.isEmpty)
    }

    // MARK: - Nothing saved on failure

    func testUnknownBudgetThrowsAndSavesNothing() async throws {
        let fixture = try await makeInMemoryFixture()
        let request = equalRequest(groupID: fixture.group.id, payer: ali, participants: [ali, ahmed, sara])

        await assertThrows(.budgetNotFound) {
            _ = try await fixture.recorder.record(request, personalShareFor: ali, budgetID: UUID())
        }

        try await assertNothingStored(in: fixture.store)
    }

    func testBlankTitleThrowsEmptyNameAndSavesNothing() async throws {
        let fixture = try await makeInMemoryFixture()
        let request = equalRequest(groupID: fixture.group.id, title: "   ", payer: ali, participants: [ali, ahmed])

        await assertThrows(.emptyName) {
            _ = try await fixture.recorder.record(request, personalShareFor: ali, budgetID: fixture.budget.id)
        }

        try await assertNothingStored(in: fixture.store)
    }

    func testUnknownMemberThrowsMemberNotFoundAndSavesNothing() async throws {
        let fixture = try await makeInMemoryFixture()
        let stranger = ParticipantID("zara")
        let request = equalRequest(groupID: fixture.group.id, payer: ali, participants: [ali, stranger])

        await assertThrows(.memberNotFound) {
            _ = try await fixture.recorder.record(request, personalShareFor: ali, budgetID: fixture.budget.id)
        }

        try await assertNothingStored(in: fixture.store)
    }

    func testUnknownGroupThrowsGroupNotFoundAndSavesNothing() async throws {
        let fixture = try await makeInMemoryFixture()
        let request = equalRequest(groupID: UUID(), payer: ali, participants: [ali, ahmed])

        await assertThrows(.groupNotFound) {
            _ = try await fixture.recorder.record(request, personalShareFor: ali, budgetID: fixture.budget.id)
        }

        try await assertNothingStored(in: fixture.store)
    }

    func testFailedWriteSavesNeitherRecordOnDisk() async throws {
        let fileURL = directoryURL.appendingPathComponent("store.json")
        // Call 1 saves the group, call 2 saves the budget, call 3 (the expense + share) fails.
        let writer = RecorderFailingWriter(failingFromCall: 3)
        let fixture = try await makeFixture(store: JSONFileStore(fileURL: fileURL, writer: writer))
        let request = equalRequest(groupID: fixture.group.id, payer: ali, participants: [ali, ahmed, sara])

        do {
            _ = try await fixture.recorder.record(request, personalShareFor: ali, budgetID: fixture.budget.id)
            XCTFail("Expected BarabriError.persistenceFailure")
        } catch BarabriError.persistenceFailure {
            // Expected: any message.
        } catch {
            XCTFail("Expected persistenceFailure, got \(error)")
        }

        // One single write for the expense and its share: 2 seed writes + 1 failed write = 3 calls.
        XCTAssertEqual(writer.callCount, 3)
        try await assertNothingStored(in: fixture.store)

        let reopened = try await JSONFileStore(fileURL: fileURL).read()
        XCTAssertEqual(reopened.groups, [fixture.group])
        XCTAssertEqual(reopened.budgets, [fixture.budget])
        XCTAssertTrue(reopened.sharedExpenses.isEmpty)
        XCTAssertTrue(reopened.personalExpenses.isEmpty)
    }

    // MARK: - Backward compatibility

    func testPersonalExpenseWithoutSharedExpenseIDKeyDecodesAsNil() throws {
        // The shape stored before this change: Money is a decimal string, and `recordedAt` uses
        // JSONEncoder's default date strategy (seconds since 2001-01-01), as JSONFileStore does.
        // 757_382_400 s after 2001-01-01 = 2025-01-01T00:00:00Z.
        let json = """
        {
          "amount" : "1000",
          "budgetID" : "B6A4E6F8-2C0A-4E8B-9B1D-5D1C9E3A7F10",
          "id" : "0D3F2C1A-8E7B-4A6C-9D5E-1F2A3B4C5D6E",
          "recordedAt" : 757382400,
          "title" : "Groceries"
        }
        """

        let expense = try JSONDecoder().decode(PersonalExpense.self, from: Data(json.utf8))

        XCTAssertNil(expense.sharedExpenseID)
        XCTAssertNil(expense.categoryID)
        XCTAssertEqual(expense.amount, try Money(1000))
        XCTAssertEqual(expense.title, "Groceries")
        XCTAssertEqual(expense.recordedAt, fixedDate)
    }
}
