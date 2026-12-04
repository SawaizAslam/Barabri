import XCTest
@testable import BarabriCore

/// FI-02: `Expense.init` must reject any negative share, even when the shares sum to the total.
final class ExpenseShareValidationTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")

    private func decimal(_ text: String) throws -> Decimal {
        try XCTUnwrap(Decimal(string: text))
    }

    // 1. A negative share for a non-payer is rejected, even though the shares sum to the total.
    func testNegativeNonPayerShareIsRejected() {
        XCTAssertThrowsError(
            try Expense(total: 100, payer: ali, allocations: [ali: 150, ahmed: -50])
        ) { error in
            XCTAssertEqual(error as? BarabriError, .invalidAmount)
        }
    }

    // 2. A negative share for the payer is rejected.
    func testNegativePayerShareIsRejected() {
        XCTAssertThrowsError(
            try Expense(total: 100, payer: ali, allocations: [ali: -50, ahmed: 150])
        ) { error in
            XCTAssertEqual(error as? BarabriError, .invalidAmount)
        }
    }

    // 3. Even the smallest negative share is rejected.
    func testTinyNegativeShareIsRejected() throws {
        let negative = try decimal("-0.01")
        let rest = try decimal("100.01")

        XCTAssertThrowsError(
            try Expense(total: 100, payer: ali, allocations: [ali: rest, ahmed: negative])
        ) { error in
            XCTAssertEqual(error as? BarabriError, .invalidAmount)
        }
    }

    // 4. Guard: a zero share is still allowed (exact splits can give someone 0).
    func testZeroShareIsAllowed() throws {
        let expense = try Expense(total: 100, payer: ali, allocations: [ali: 100, ahmed: 0])

        XCTAssertEqual(expense.allocations, [ali: 100, ahmed: 0])
    }

    // 5. Guard: a zero total with a negative share still reports invalidAmount.
    func testZeroTotalWithNegativeShareThrowsInvalidAmount() {
        XCTAssertThrowsError(
            try Expense(total: 0, payer: ali, allocations: [ali: 50, ahmed: -50])
        ) { error in
            XCTAssertEqual(error as? BarabriError, .invalidAmount)
        }
    }
}
