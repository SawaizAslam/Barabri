import XCTest
@testable import BarabriCore

/// The error a `FailingWriter` throws in place of writing.
private struct SimulatedWriteError: Error {}

/// A test-only writer that fails on demand and counts every call.
/// When it does not fail it performs a real atomic write, so later reads see the file.
private final class FailingWriter: StoreWriter, @unchecked Sendable {
    enum Mode {
        case always
        case onCall(Int)
        case fromCall(Int)
    }

    private let mode: Mode
    private let lock = NSLock()
    private var calls = 0

    init(_ mode: Mode) {
        self.mode = mode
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

        if shouldFail(onCall: current) {
            throw SimulatedWriteError()
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    private func shouldFail(onCall call: Int) -> Bool {
        switch mode {
        case .always: true
        case .onCall(let failing): call == failing
        case .fromCall(let first): call >= first
        }
    }
}

final class StoreWriteFailureTests: XCTestCase {
    private var directoryURL: URL!
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")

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

    // MARK: - Helpers

    private var fileURL: URL {
        directoryURL.appendingPathComponent("store.json")
    }

    private func makeGroup(name: String = "Trip") -> ExpenseGroup {
        ExpenseGroup(name: name, members: [Member(id: ali, name: "Ali"), Member(id: ahmed, name: "Ahmed")])
    }

    private func assertPersistenceFailure(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ work: () async throws -> Void
    ) async {
        do {
            try await work()
            XCTFail("Expected BarabriError.persistenceFailure", file: file, line: line)
        } catch BarabriError.persistenceFailure {
            // Expected: any message.
        } catch {
            XCTFail("Expected persistenceFailure, got \(error)", file: file, line: line)
        }
    }

    /// Seeds the file with a group and one anchor expense (Ali paid 3000, Ahmed owes Ali 2000)
    /// using a store with the default writer.
    private func seedGroupWithDebt() async throws -> ExpenseGroup {
        let seedStore = JSONFileStore(fileURL: fileURL)
        let group = makeGroup()
        try await JSONGroupRepository(store: seedStore).save(group)
        let expense = try Expense(total: 3000, payer: ali, allocations: [ali: 1000, ahmed: 2000])
        try await JSONExpenseRepository(store: seedStore).save(
            try SharedExpenseRecord(groupID: group.id, title: "Dinner", expense: expense)
        )
        return group
    }

    // MARK: - JSONFileStore

    func testFailedWriteThrowsPersistenceFailureAndKeepsPreviousDocument() async throws {
        let writer = FailingWriter(.fromCall(2))
        let store = JSONFileStore(fileURL: fileURL, writer: writer)
        let first = makeGroup(name: "First")
        try await store.update { $0.groups.append(first) }
        let before = try await store.read()
        let bytesBefore = try Data(contentsOf: fileURL)

        let second = makeGroup(name: "Second")
        await assertPersistenceFailure {
            try await store.update { $0.groups.append(second) }
        }

        let after = try await store.read()
        XCTAssertEqual(after, before)
        XCTAssertEqual(after.groups, [first])
        XCTAssertEqual(try Data(contentsOf: fileURL), bytesBefore)
        XCTAssertEqual(writer.callCount, 2)
    }

    func testFailureThenSuccessPersistsOnlyTheSecondChange() async throws {
        let writer = FailingWriter(.onCall(1))
        let store = JSONFileStore(fileURL: fileURL, writer: writer)
        let lost = makeGroup(name: "Lost")
        let kept = makeGroup(name: "Kept")

        await assertPersistenceFailure {
            try await store.update { $0.groups.append(lost) }
        }
        try await store.update { $0.groups.append(kept) }

        let document = try await store.read()
        XCTAssertEqual(document.groups, [kept])
        XCTAssertEqual(writer.callCount, 2)

        let reopened = try await JSONFileStore(fileURL: fileURL).read()
        XCTAssertEqual(reopened, document)
    }

    // MARK: - Services

    func testAddExpenseRethrowsPersistenceFailureAndSavesNothing() async throws {
        let seedStore = JSONFileStore(fileURL: fileURL)
        let group = makeGroup()
        try await JSONGroupRepository(store: seedStore).save(group)

        let failingStore = JSONFileStore(fileURL: fileURL, writer: FailingWriter(.always))
        let service = ExpenseService(
            expenses: JSONExpenseRepository(store: failingStore),
            groups: JSONGroupRepository(store: failingStore)
        )

        await assertPersistenceFailure {
            _ = try await service.addExpense(
                groupID: group.id,
                title: "Dinner",
                total: 3000,
                payer: ali,
                participants: [ali, ahmed],
                split: .equal
            )
        }

        let saved = try await service.expenses(inGroup: group.id)
        XCTAssertTrue(saved.isEmpty)
        let reopened = try await JSONFileStore(fileURL: fileURL).read()
        XCTAssertTrue(reopened.sharedExpenses.isEmpty)
    }

    func testRecordSettlementRethrowsPersistenceFailureAndSavesNothing() async throws {
        let group = try await seedGroupWithDebt()

        let writer = FailingWriter(.always)
        let failingStore = JSONFileStore(fileURL: fileURL, writer: writer)
        let settlements = JSONSettlementRepository(store: failingStore)
        let service = SettlementService(
            settlements: settlements,
            expenses: JSONExpenseRepository(store: failingStore),
            groups: JSONGroupRepository(store: failingStore)
        )

        await assertPersistenceFailure {
            _ = try await service.recordSettlement(
                groupID: group.id,
                from: ahmed,
                to: ali,
                amount: 500,
                method: .cash
            )
        }

        XCTAssertEqual(writer.callCount, 1)
        let saved = try await settlements.settlements(inGroup: group.id)
        XCTAssertTrue(saved.isEmpty)
        let outstanding = try await service.outstanding(groupID: group.id, from: ahmed, to: ali)
        XCTAssertEqual(outstanding, Decimal(2000))
        let reopened = try await JSONFileStore(fileURL: fileURL).read()
        XCTAssertTrue(reopened.settlements.isEmpty)
    }

    // MARK: - Characterization

    // Documents existing behaviour and may already pass: a real unwritable path, where the parent
    // "directory" is a regular file, surfaces as persistenceFailure rather than crashing.
    func testCharacterizationUnwritablePathThrowsPersistenceFailure() async throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let blockingFile = directoryURL.appendingPathComponent("not-a-directory")
        try Data("plain file".utf8).write(to: blockingFile)
        let store = JSONFileStore(fileURL: blockingFile.appendingPathComponent("store.json"))
        let group = makeGroup()

        await assertPersistenceFailure {
            try await store.update { $0.groups.append(group) }
        }

        let document = try await store.read()
        XCTAssertTrue(document.groups.isEmpty)
    }
}
