// QR-03 (performance): measures how long `DashboardFacade.loadSummary()` takes.
//
// No time threshold has been chosen yet, so these tests assert only on correctness and
// print / attach the measured times (min, median, p95, max in milliseconds).
//
// Fixture shape (fully deterministic: fixed UUIDs, fixed dates, no randomness):
// - 1 budget, limit 10,000,000 PKR, with 5 categories of 1,000,000 PKR each.
// - N_personal personal expenses: expense j costs 100 + (j % 50) PKR, category j % 5.
// - 10 groups of 5 members: "ali" plus "g<group>m1" ... "g<group>m4". Ali is in every group.
// - N_shared shared expenses: expense i belongs to group i % 10, total 500 + 5 * i PKR,
//   payer = member at index (i / 10) % 5 of that group (rotating, ali included).
//   Allocation kind cycles with i % 3:
//     0 = equal (total / 5 each),
//     1 = exact (equal shares, but member 0 pays 1 PKR more and member 1 pays 1 PKR less),
//     2 = percentage (10 / 15 / 20 / 25 / 30 percent of the total, exact in Decimal).
//   Every allocation sums exactly to the total.
// - 200 completed settlements of 1 PKR each. Settlement k pays the payer of the
//   (k % equalCount)-th equal-split expense, from one of that expense's non-payer members
//   (rotating). Each debtor's gross share in that expense is at least 100 PKR and receives
//   at most a few 1 PKR settlements, so no settlement exceeds the debt it pays.
// - Sizes: small (100 shared, 50 personal), medium (1,000 / 500), large (5,000 / 2,500).
//
// Scenarios:
// - warm: one store and one facade reused; data is already cached in the actor.
// - cold: a new `JSONFileStore(fileURL:)`, repositories and facade per sample, reading a temp
//   file written once, so file read + JSON decode are included in each sample.

import Foundation
import XCTest
import BarabriCore

final class DashboardPerformanceTests: XCTestCase {
    private static let user = ParticipantID("ali")
    private static let warmUpCount = 3
    private static let sampleCount = 30

    // MARK: - Tests

    func testLoadSummaryPerformanceSmall() async throws {
        try await runMeasurement(size: .small)
    }

    func testLoadSummaryPerformanceMedium() async throws {
        try await runMeasurement(size: .medium)
    }

    func testLoadSummaryPerformanceLarge() async throws {
        try await runMeasurement(size: .large)
    }

    // MARK: - Measurement

    private func runMeasurement(size: FixtureSize) async throws {
        let fixture = try FixtureBuilder.build(size: size)
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("barabri-qr03-\(size.name)-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        // Seed directly into the document (not through the services). This writes the file once.
        let seedStore = JSONFileStore(fileURL: fileURL)
        let document = fixture.document
        try await seedStore.update { stored in
            stored = document
        }

        let warmFacade = Self.makeFacade(store: seedStore, budgetID: fixture.budgetID)
        try await assertCorrect(try await warmFacade.loadSummary(), fixture: fixture)
        let warm = try await measure(samples: Self.sampleCount) {
            try await warmFacade.loadSummary()
        }

        let cold = try await measure(samples: Self.sampleCount) {
            let store = JSONFileStore(fileURL: fileURL)
            return try await Self.makeFacade(store: store, budgetID: fixture.budgetID).loadSummary()
        }
        let coldCheck = Self.makeFacade(store: JSONFileStore(fileURL: fileURL), budgetID: fixture.budgetID)
        try await assertCorrect(try await coldCheck.loadSummary(), fixture: fixture)

        report(size: size, rows: [("warm", warm), ("cold", cold)])
    }

    private func measure(
        samples: Int,
        _ operation: () async throws -> DashboardSummary
    ) async throws -> Stats {
        for _ in 0..<Self.warmUpCount {
            _ = try await operation()
        }
        let clock = ContinuousClock()
        var millis: [Double] = []
        millis.reserveCapacity(samples)
        for _ in 0..<samples {
            let start = clock.now
            _ = try await operation()
            let elapsed = clock.now - start
            let parts = elapsed.components
            millis.append(Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15)
        }
        return Stats(samples: millis)
    }

    private func assertCorrect(_ summary: DashboardSummary, fixture: Fixture) async throws {
        XCTAssertEqual(summary.personalSpending, fixture.personalTotal)
        XCTAssertEqual(summary.budgetRemaining, fixture.budgetLimit - fixture.personalTotal)
        XCTAssertGreaterThanOrEqual(summary.receivables, 0)
        XCTAssertGreaterThanOrEqual(summary.payables, 0)
    }

    private func report(size: FixtureSize, rows: [(String, Stats)]) {
        var lines = [
            "QR-03 loadSummary | size \(size.name) | \(size.sharedCount) shared, "
                + "\(size.personalCount) personal, \(FixtureBuilder.settlementCount) settlements",
            "scenario | samples | min ms | median ms | p95 ms | max ms"
        ]
        for (scenario, stats) in rows {
            let values = [stats.min, stats.median, stats.p95, stats.max].map { String(format: "%.3f", $0) }
            lines.append("\(scenario) | \(stats.count) | " + values.joined(separator: " | "))
        }
        let table = lines.joined(separator: "\n")
        print(table.split(separator: "\n").map { "QR03RESULT \($0)" }.joined(separator: "\n"))

        let attachment = XCTAttachment(string: table)
        attachment.name = "QR-03 loadSummary \(size.name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static func makeFacade(store: JSONFileStore, budgetID: UUID) -> DashboardFacade {
        DashboardFacade(
            user: user,
            budgetID: budgetID,
            budgetService: BudgetService(repository: JSONBudgetRepository(store: store)),
            expenses: JSONExpenseRepository(store: store),
            settlements: JSONSettlementRepository(store: store)
        )
    }
}

// MARK: - Statistics

private struct Stats {
    let count: Int
    let min: Double
    let median: Double
    let p95: Double
    let max: Double

    init(samples: [Double]) {
        let sorted = samples.sorted()
        count = sorted.count
        min = sorted.first ?? 0
        max = sorted.last ?? 0
        let middle = sorted.count / 2
        median = sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        // Nearest-rank p95.
        let rank = Int((0.95 * Double(sorted.count)).rounded(.up))
        p95 = sorted[Swift.max(rank - 1, 0)]
    }
}

// MARK: - Fixture

private enum FixtureSize {
    case small
    case medium
    case large

    var name: String {
        switch self {
        case .small: "small"
        case .medium: "medium"
        case .large: "large"
        }
    }

    var sharedCount: Int {
        switch self {
        case .small: 100
        case .medium: 1_000
        case .large: 5_000
        }
    }

    var personalCount: Int {
        switch self {
        case .small: 50
        case .medium: 500
        case .large: 2_500
        }
    }
}

private struct Fixture {
    let document: StoreDocument
    let budgetID: UUID
    let budgetLimit: Decimal
    /// Arithmetic sum of every personal expense the builder created.
    let personalTotal: Decimal
}

private enum FixtureBuilder {
    static let groupCount = 10
    static let membersPerGroup = 5
    static let settlementCount = 200
    static let budgetLimit: Decimal = 10_000_000
    static let baseDate = Date(timeIntervalSince1970: 1_790_000_000)

    static func build(size: FixtureSize) throws -> Fixture {
        var document = StoreDocument()
        let budget = try makeBudget()
        document.budgets = [budget]
        let (personal, personalTotal) = try makePersonalExpenses(count: size.personalCount, budget: budget)
        document.personalExpenses = personal
        document.groups = makeGroups()
        document.sharedExpenses = try makeSharedExpenses(count: size.sharedCount, groups: document.groups)
        document.settlements = try makeSettlements(expenses: document.sharedExpenses)
        return Fixture(
            document: document,
            budgetID: budget.id,
            budgetLimit: budgetLimit,
            personalTotal: personalTotal
        )
    }

    /// Deterministic UUID: `kind` in the first block, `index` in the last block.
    static func uuid(kind: Int, index: Int) -> UUID {
        let text = String(format: "%08X-0000-0000-0000-%012X", kind, index)
        guard let id = UUID(uuidString: text) else { preconditionFailure("bad UUID \(text)") }
        return id
    }

    private static func makeBudget() throws -> Budget {
        let categories = try (0..<5).map { index in
            BudgetCategory(id: uuid(kind: 2, index: index), name: "Category \(index)", limit: try Money(1_000_000))
        }
        return Budget(id: uuid(kind: 1, index: 0), name: "QR-03 budget", limit: try Money(budgetLimit),
                      categories: categories)
    }

    private static func makePersonalExpenses(
        count: Int,
        budget: Budget
    ) throws -> ([PersonalExpense], Decimal) {
        var total: Decimal = 0
        var expenses: [PersonalExpense] = []
        expenses.reserveCapacity(count)
        for index in 0..<count {
            let amount = Decimal(100 + index % 50)
            total += amount
            expenses.append(PersonalExpense(
                id: uuid(kind: 3, index: index),
                budgetID: budget.id,
                categoryID: budget.categories[index % budget.categories.count].id,
                title: "Personal \(index)",
                amount: try Money(amount),
                recordedAt: baseDate.addingTimeInterval(Double(index))
            ))
        }
        return (expenses, total)
    }

    private static func makeGroups() -> [ExpenseGroup] {
        (0..<groupCount).map { group in
            let others = (1..<membersPerGroup).map { slot in
                Member(id: ParticipantID("g\(group)m\(slot)"), name: "Member \(group)-\(slot)")
            }
            return ExpenseGroup(
                id: uuid(kind: 4, index: group),
                name: "Group \(group)",
                members: [Member(id: ParticipantID("ali"), name: "Ali")] + others
            )
        }
    }

    private static func makeSharedExpenses(count: Int, groups: [ExpenseGroup]) throws -> [SharedExpenseRecord] {
        try (0..<count).map { index in
            let group = groups[index % groupCount]
            let members = group.members.map(\.id)
            let payer = members[(index / groupCount) % membersPerGroup]
            let total = Decimal(500 + 5 * index)
            let expense = try Expense(
                total: total,
                payer: payer,
                allocations: allocations(kind: index % 3, total: total, members: members)
            )
            return try SharedExpenseRecord(
                id: uuid(kind: 5, index: index),
                groupID: group.id,
                title: "Shared \(index)",
                expense: expense,
                recordedAt: baseDate.addingTimeInterval(Double(index))
            )
        }
    }

    /// 0 = equal, 1 = exact, 2 = percentage. Each result sums exactly to `total`.
    static func allocations(kind: Int, total: Decimal, members: [ParticipantID]) -> Allocations {
        let fifth = total / 5
        var result = Allocations()
        switch kind {
        case 0:
            for member in members { result[member] = fifth }
        case 1:
            for member in members { result[member] = fifth }
            result[members[0], default: 0] += 1
            result[members[1], default: 0] -= 1
        default:
            let percentages: [Decimal] = [10, 15, 20, 25, 30]
            for (member, percent) in zip(members, percentages) {
                result[member] = total * percent / 100
            }
        }
        return result
    }

    /// 1 PKR settlements from a non-payer of an equal-split expense to its payer.
    private static func makeSettlements(expenses: [SharedExpenseRecord]) throws -> [Settlement] {
        let equalSplit = expenses.enumerated().filter { $0.offset % 3 == 0 }.map(\.element)
        return try (0..<settlementCount).map { index in
            let expense = equalSplit[index % equalSplit.count]
            let debtors = expense.shares.map(\.participant).filter { $0 != expense.payer }
            let debtor = debtors[(index / equalSplit.count) % debtors.count]
            return Settlement(
                id: uuid(kind: 6, index: index),
                groupID: expense.groupID,
                from: debtor,
                to: expense.payer,
                amount: try Money(1),
                method: .cash,
                status: .completed,
                recordedAt: baseDate.addingTimeInterval(Double(index))
            )
        }
    }
}
