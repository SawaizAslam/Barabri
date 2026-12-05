import XCTest
import BarabriCore
@testable import BarabriApp

@MainActor
final class AppModelGroupExpenseTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")

    private var everyone: [ParticipantID] { [ali, ahmed, sara] }

    private func makeLoadedModel() async throws -> AppModel {
        let env = try await AppEnvironment.make(fileURL: nil)
        let model = AppModel(environment: env)
        await model.load()
        return model
    }

    private func groupID(_ model: AppModel) throws -> UUID {
        try XCTUnwrap(model.groups.first?.group.id)
    }

    private func addDinner(
        _ model: AppModel,
        amountText: String = "3,000",
        split: SplitInput? = nil
    ) async throws -> Bool {
        await model.addGroupExpense(
            groupID: try groupID(model),
            title: "Dinner",
            amountText: amountText,
            payer: ali,
            split: split ?? SplitInput(mode: .equal, participants: everyone)
        )
    }

    // MARK: - Equal split (the M2 "Ali example")

    func testEqualSplitStoresExpenseAndObligations() async throws {
        let model = try await makeLoadedModel()

        let saved = try await addDinner(model)

        XCTAssertTrue(saved)
        XCTAssertNil(model.errorMessage)
        let overview = try XCTUnwrap(model.groups.first)
        XCTAssertEqual(overview.expenses.count, 1)
        // 3000 / 3 = 1000 each; Ahmed and Sara each owe Ali 1000 (sorted by debtor).
        XCTAssertEqual(overview.obligations, [
            Obligation(debtor: ahmed, creditor: ali, amount: 1000),
            Obligation(debtor: sara, creditor: ali, amount: 1000)
        ])
        // Others owe Ali 1000 + 1000 = 2000.
        XCTAssertEqual(overview.net(for: ali), 2000)
        XCTAssertEqual(overview.totalSpent, 3000)
    }

    func testEqualSplitUpdatesDashboardSummary() async throws {
        let model = try await makeLoadedModel()

        _ = try await addDinner(model)

        let summary = try XCTUnwrap(model.summary)
        // Receivables 1000 + 1000 = 2000; own share 3000 / 3 = 1000; Ali paid 3000 out of pocket.
        XCTAssertEqual(summary.receivables, 2000)
        XCTAssertEqual(summary.personalSpending, 1000)
        XCTAssertEqual(summary.cashChange, -3000)
        // Budget 50000 - own share 1000 = 49000.
        XCTAssertEqual(summary.budgetRemaining, 49000)
        XCTAssertEqual(model.budgetSummary?.spent, 1000)
    }

    func testEqualSplitListsOneActivityItemWithoutTheLinkedShare() async throws {
        let model = try await makeLoadedModel()

        _ = try await addDinner(model)

        // The 1000 personal share is linked to the expense, so it is not listed on its own.
        XCTAssertEqual(model.activity.count, 1)
        let item = try XCTUnwrap(model.activity.first)
        XCTAssertEqual(item.kind, .groupExpense)
        XCTAssertEqual(item.amount, 3000)
        XCTAssertEqual(item.title, "Dinner")
        XCTAssertEqual(item.subtitle, "Flatmates")
    }

    // MARK: - Exact and percentage splits

    func testExactSplitCreatesUnequalObligations() async throws {
        let model = try await makeLoadedModel()
        let split = SplitInput(
            mode: .exact,
            participants: everyone,
            values: [ali: "1000", ahmed: "1500", sara: "500"]
        )

        let saved = try await addDinner(model, split: split)

        XCTAssertTrue(saved)
        // Ali paid 3000; Ahmed's share 1500 and Sara's 500 are owed to Ali.
        XCTAssertEqual(model.groups.first?.obligations, [
            Obligation(debtor: ahmed, creditor: ali, amount: 1500),
            Obligation(debtor: sara, creditor: ali, amount: 500)
        ])
        // Ali's own share is 1000.
        XCTAssertEqual(model.summary?.personalSpending, 1000)
    }

    func testPercentageSplitCreatesProportionalObligations() async throws {
        let model = try await makeLoadedModel()
        let split = SplitInput(
            mode: .percentage,
            participants: everyone,
            values: [ali: "50", ahmed: "30", sara: "20"]
        )

        let saved = try await addDinner(model, split: split)

        XCTAssertTrue(saved)
        // 30% of 3000 = 900 (Ahmed), 20% of 3000 = 600 (Sara).
        XCTAssertEqual(model.groups.first?.obligations, [
            Obligation(debtor: ahmed, creditor: ali, amount: 900),
            Obligation(debtor: sara, creditor: ali, amount: 600)
        ])
        // 50% of 3000 = 1500 is Ali's own share.
        XCTAssertEqual(model.summary?.personalSpending, 1500)
    }

    func testExactAmountsNotMatchingTotalSaveNothing() async throws {
        let model = try await makeLoadedModel()
        // 1000 + 1000 + 500 = 2500, not 3000.
        let split = SplitInput(
            mode: .exact,
            participants: everyone,
            values: [ali: "1000", ahmed: "1000", sara: "500"]
        )

        let saved = try await addDinner(model, split: split)

        XCTAssertFalse(saved)
        XCTAssertEqual(model.errorMessage, BarabriError.invalidAllocationTotal.localizedDescription)
        await model.load()
        XCTAssertEqual(model.groups.first?.expenses.isEmpty, true)
        XCTAssertEqual(model.budgetSummary?.spent, 0)
    }

    // MARK: - Atomicity

    func testFailedWriteSavesNeitherExpenseNorShareAndRetrySucceeds() async throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("barabri.json")
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }
        let writer = SwitchableWriter()
        let env = try await AppEnvironment.make(fileURL: fileURL, writer: writer)
        let model = AppModel(environment: env)
        await model.load()

        writer.setFailing(true)
        let failed = try await addDinner(model)
        writer.setFailing(false)

        XCTAssertFalse(failed)
        XCTAssertNotNil(model.errorMessage)
        let reopened = AppModel(environment: try await AppEnvironment.make(fileURL: fileURL))
        await reopened.load()
        XCTAssertEqual(reopened.groups.first?.expenses.isEmpty, true)
        XCTAssertEqual(reopened.summary?.personalSpending, 0)

        let retried = try await addDinner(model)

        XCTAssertTrue(retried)
        XCTAssertEqual(model.groups.first?.expenses.count, 1)
    }
}

/// Writes the store file like `AtomicFileWriter` until it is switched to fail.
private final class SwitchableWriter: StoreWriter, @unchecked Sendable {
    private let lock = NSLock()
    private var failing = false

    func setFailing(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        failing = value
    }

    func write(_ data: Data, to url: URL) throws {
        lock.lock()
        let shouldFail = failing
        lock.unlock()
        if shouldFail {
            throw CocoaError(.fileWriteNoPermission)
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }
}
