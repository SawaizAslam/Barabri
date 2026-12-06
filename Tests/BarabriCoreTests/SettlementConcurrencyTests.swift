import Foundation
import XCTest
@testable import BarabriCore

/// Concurrency tests for recording settlements.
///
/// The shared mutable state is the single `StoreDocument` inside one `JSONFileStore` actor. The settlement,
/// expense and group repositories are stateless adapters over that store. `SettlementService.recordSettlement`
/// reads the group, the expenses and the settlements in separate awaits, checks the amount against the
/// outstanding debt, and only then saves. Each await is a suspension point, so other settlements can run their
/// own check before any of them saves.
///
/// These tests start many settlements for the same debt at once and prove that the debt can never be settled
/// more than once: exactly as many settlements succeed as fit in the debt, the rest fail with
/// `settlementExceedsObligation`, and nothing is left over in either direction. One test repeats the race on a
/// real file and checks the file through a fresh store. The last test is a guard: settlements for different
/// debtor pairs must not block each other.
final class SettlementConcurrencyTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")

    private let roundCount = 20
    private let fullSettlementTaskCount = 50
    private let quarterSettlementTaskCount = 10

    // MARK: - Helpers

    private struct Fixture {
        let service: SettlementService
        let settlements: JSONSettlementRepository
        let groupID: UUID
        let debt: Decimal
    }

    /// Builds a store with a "Trip" group (Ali, Ahmed, Sara) and one expense: Ali paid 3000, split equally.
    /// Returns the debt Ahmed owes Ali as reported by the service.
    private func makeFixture(fileURL: URL? = nil) async throws -> Fixture {
        let store = JSONFileStore(fileURL: fileURL)
        let settlements = JSONSettlementRepository(store: store)
        let expenses = JSONExpenseRepository(store: store)
        let groups = JSONGroupRepository(store: store)

        let group = ExpenseGroup(
            name: "Trip",
            members: [
                Member(id: ali, name: "Ali"),
                Member(id: ahmed, name: "Ahmed"),
                Member(id: sara, name: "Sara"),
            ]
        )
        try await groups.save(group)

        let expense = try Expense(total: 3000, payer: ali, allocations: [ali: 1000, ahmed: 1000, sara: 1000])
        try await expenses.save(try SharedExpenseRecord(groupID: group.id, title: "Dinner", expense: expense))

        let service = SettlementService(settlements: settlements, expenses: expenses, groups: groups)
        let debt = try await service.outstanding(groupID: group.id, from: ahmed, to: ali)
        XCTAssertGreaterThan(debt, 0)
        return Fixture(service: service, settlements: settlements, groupID: group.id, debt: debt)
    }

    /// Runs the full-settlement race once and asserts that exactly one settlement survives.
    private func assertSingleFullSettlement(
        fixture: Fixture,
        round: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let request = SettlementRequest(
            groupID: fixture.groupID,
            from: ahmed,
            to: ali,
            amount: fixture.debt,
            method: .cash
        )
        let results = await settleConcurrently(
            service: fixture.service,
            requests: Array(repeating: request, count: fullSettlementTaskCount)
        )

        let successes = results.filter(isSuccess)
        XCTAssertEqual(
            successes.count,
            1,
            "Round \(round): \(successes.count) of \(fullSettlementTaskCount) full settlements succeeded",
            file: file,
            line: line
        )
        let errors = results.compactMap(failureError)
        XCTAssertEqual(errors.count, fullSettlementTaskCount - successes.count, file: file, line: line)
        for error in errors {
            XCTAssertEqual(error as? BarabriError, .settlementExceedsObligation, file: file, line: line)
        }

        let stored = try await fixture.settlements.settlements(inGroup: fixture.groupID)
        XCTAssertEqual(stored.count, 1, "Round \(round): \(stored.count) settlements stored", file: file, line: line)

        let remaining = try await fixture.service.outstanding(groupID: fixture.groupID, from: ahmed, to: ali)
        XCTAssertEqual(remaining, 0, "Round \(round): outstanding Ahmed -> Ali is \(remaining)", file: file, line: line)
    }

    // MARK: - Tests

    func testOnlyOneOfFiftySimultaneousFullSettlementsSucceeds() async throws {
        for round in 1...roundCount {
            let fixture = try await makeFixture()
            try await assertSingleFullSettlement(fixture: fixture, round: round)
        }
    }

    func testTenSimultaneousQuarterSettlementsAcceptExactlyFour() async throws {
        for round in 1...roundCount {
            let fixture = try await makeFixture()
            let quarter = fixture.debt / 4
            let request = SettlementRequest(
                groupID: fixture.groupID,
                from: ahmed,
                to: ali,
                amount: quarter,
                method: .easypaisa
            )
            let results = await settleConcurrently(
                service: fixture.service,
                requests: Array(repeating: request, count: quarterSettlementTaskCount)
            )

            let successCount = results.filter(isSuccess).count
            XCTAssertEqual(
                successCount,
                4,
                "Round \(round): \(successCount) of \(quarterSettlementTaskCount) quarter settlements succeeded"
            )
            for error in results.compactMap(failureError) {
                XCTAssertEqual(error as? BarabriError, .settlementExceedsObligation)
            }

            let stored = try await fixture.settlements.settlements(inGroup: fixture.groupID)
            let storedTotal = stored.reduce(Decimal(0)) { $0 + $1.amount.amount }
            XCTAssertEqual(storedTotal, fixture.debt, "Round \(round): stored settlements sum to \(storedTotal)")

            let forward = try await fixture.service.outstanding(groupID: fixture.groupID, from: ahmed, to: ali)
            XCTAssertEqual(forward, 0, "Round \(round): outstanding Ahmed -> Ali is \(forward)")
            let reverse = try await fixture.service.outstanding(groupID: fixture.groupID, from: ali, to: ahmed)
            XCTAssertEqual(reverse, 0, "Round \(round): reverse obligation Ali -> Ahmed is \(reverse)")
        }
    }

    func testFullSettlementRaceAgainstFileStoreKeepsOneSettlement() async throws {
        for round in 1...5 {
            let fileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("barabri-settlement-race-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: fileURL) }

            let fixture = try await makeFixture(fileURL: fileURL)
            try await assertSingleFullSettlement(fixture: fixture, round: round)

            // A second store has an empty cache, so it must load everything from disk.
            let freshStore = JSONFileStore(fileURL: fileURL)
            let freshService = SettlementService(
                settlements: JSONSettlementRepository(store: freshStore),
                expenses: JSONExpenseRepository(store: freshStore),
                groups: JSONGroupRepository(store: freshStore)
            )
            let reloaded = try await JSONSettlementRepository(store: freshStore).settlements(inGroup: fixture.groupID)
            XCTAssertEqual(reloaded.count, 1, "Round \(round): \(reloaded.count) settlements on disk")
            let remaining = try await freshService.outstanding(groupID: fixture.groupID, from: ahmed, to: ali)
            XCTAssertEqual(remaining, 0, "Round \(round): outstanding on disk is \(remaining)")
        }
    }

    /// Guard test: different debtor pairs must not reject each other. This passes today and must keep passing.
    func testSimultaneousSettlementsForDifferentPairsBothSucceed() async throws {
        let fixture = try await makeFixture()
        let saraDebt = try await fixture.service.outstanding(groupID: fixture.groupID, from: sara, to: ali)
        XCTAssertGreaterThan(saraDebt, 0)

        let requests = [
            SettlementRequest(groupID: fixture.groupID, from: ahmed, to: ali, amount: fixture.debt, method: .cash),
            SettlementRequest(groupID: fixture.groupID, from: sara, to: ali, amount: saraDebt, method: .jazzCash),
        ]
        let results = await settleConcurrently(service: fixture.service, requests: requests)

        XCTAssertEqual(results.filter(isSuccess).count, 2)
        XCTAssertEqual(results.compactMap(failureError).count, 0)

        let ahmedRemaining = try await fixture.service.outstanding(groupID: fixture.groupID, from: ahmed, to: ali)
        XCTAssertEqual(ahmedRemaining, 0)
        let saraRemaining = try await fixture.service.outstanding(groupID: fixture.groupID, from: sara, to: ali)
        XCTAssertEqual(saraRemaining, 0)
    }
}

// MARK: - File-scope helpers

/// Adds one child task per request before awaiting any result, then collects every outcome.
/// A free function keeps the child-task closures from capturing the test case.
private func settleConcurrently(
    service: SettlementService,
    requests: [SettlementRequest]
) async -> [Result<Settlement, any Error>] {
    await withTaskGroup(of: Result<Settlement, any Error>.self) { taskGroup in
        for request in requests {
            taskGroup.addTask {
                do {
                    return .success(try await service.recordSettlement(request))
                } catch {
                    return .failure(error)
                }
            }
        }
        var results: [Result<Settlement, any Error>] = []
        for await result in taskGroup {
            results.append(result)
        }
        return results
    }
}

private func isSuccess(_ result: Result<Settlement, any Error>) -> Bool {
    if case .success = result { return true }
    return false
}

private func failureError(_ result: Result<Settlement, any Error>) -> (any Error)? {
    if case .failure(let error) = result { return error }
    return nil
}
