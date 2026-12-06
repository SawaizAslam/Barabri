import XCTest
import BarabriCore
@testable import BarabriApp

@MainActor
final class AppModelSettlementTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")

    /// A loaded model after Ali paid 3,000 for dinner split equally among Ali, Ahmed and Sara.
    private func makeModelAfterDinner() async throws -> (UUID, AppModel) {
        let env = try await AppEnvironment.make(fileURL: nil)
        let model = AppModel(environment: env)
        await model.load()
        let groupID = try XCTUnwrap(model.groups.first?.group.id)
        let saved = await model.addGroupExpense(
            groupID: groupID,
            title: "Dinner",
            amountText: "3,000",
            payer: ali,
            split: SplitInput(mode: .equal, participants: [ali, ahmed, sara])
        )
        XCTAssertTrue(saved)
        return (groupID, model)
    }

    func testPartialSettlementReducesObligationAndReceivables() async throws {
        let (groupID, model) = try await makeModelAfterDinner()

        let saved = await model.recordSettlement(
            groupID: groupID,
            from: ahmed,
            to: ali,
            amountText: "500",
            method: .easypaisa
        )

        XCTAssertTrue(saved)
        XCTAssertNil(model.errorMessage)
        // Ahmed owed 1000 and paid 500 -> 500 left; Sara still owes 1000.
        XCTAssertEqual(model.groups.first?.obligations, [
            Obligation(debtor: ahmed, creditor: ali, amount: 500),
            Obligation(debtor: sara, creditor: ali, amount: 1000)
        ])
        // Receivables 500 + 1000 = 1500.
        XCTAssertEqual(model.summary?.receivables, 1500)
        XCTAssertEqual(model.groups.first?.settlements.count, 1)
    }

    func testSettlementAppearsFirstInActivity() async throws {
        let (groupID, model) = try await makeModelAfterDinner()

        _ = await model.recordSettlement(
            groupID: groupID,
            from: ahmed,
            to: ali,
            amountText: "500",
            method: .easypaisa
        )

        let item = try XCTUnwrap(model.activity.first)
        XCTAssertEqual(item.kind, .settlement)
        XCTAssertEqual(item.amount, 500)
        // Title uses display names, and Ali is the user, so "You".
        XCTAssertEqual(item.title, "Ahmed paid You")
        XCTAssertEqual(item.subtitle, "Flatmates")
        // Dinner + settlement.
        XCTAssertEqual(model.activity.count, 2)
    }

    func testOverSettlementIsRejectedAndSavesNothing() async throws {
        let (groupID, model) = try await makeModelAfterDinner()

        // Ahmed owes only 1000.
        let saved = await model.recordSettlement(
            groupID: groupID,
            from: ahmed,
            to: ali,
            amountText: "5000",
            method: .cash
        )

        XCTAssertFalse(saved)
        XCTAssertEqual(model.errorMessage, BarabriError.settlementExceedsObligation.localizedDescription)
        await model.load()
        XCTAssertEqual(model.groups.first?.settlements.isEmpty, true)
        XCTAssertEqual(model.summary?.receivables, 2000)
        XCTAssertEqual(model.activity.count, 1)
    }

    func testInvalidSettlementAmountIsRejected() async throws {
        let (groupID, model) = try await makeModelAfterDinner()

        let saved = await model.recordSettlement(
            groupID: groupID,
            from: ahmed,
            to: ali,
            amountText: "abc",
            method: .cash
        )

        XCTAssertFalse(saved)
        XCTAssertEqual(model.errorMessage, BarabriError.invalidAmount.localizedDescription)
    }
}
