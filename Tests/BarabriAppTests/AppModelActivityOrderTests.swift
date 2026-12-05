import XCTest
import BarabriCore
@testable import BarabriApp

@MainActor
final class AppModelActivityOrderTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")

    /// Records use `Date()`, so a short pause keeps their timestamps strictly increasing.
    private func pause() async throws {
        try await Task.sleep(nanoseconds: 10_000_000)
    }

    func testActivityIsNewestFirst() async throws {
        let env = try await AppEnvironment.make(fileURL: nil)
        let model = AppModel(environment: env)
        await model.load()
        let groupID = try XCTUnwrap(model.groups.first?.group.id)

        let lunch = await model.addPersonalExpense(title: "Lunch", amountText: "500")
        try await pause()
        let dinner = await model.addGroupExpense(
            groupID: groupID,
            title: "Dinner",
            amountText: "3,000",
            payer: ali,
            split: SplitInput(mode: .equal, participants: [ali, ahmed, sara])
        )
        try await pause()
        let settled = await model.recordSettlement(
            groupID: groupID,
            from: sara,
            to: ali,
            amountText: "1000",
            method: .cash
        )
        try await pause()
        let taxi = await model.addPersonalExpense(title: "Taxi", amountText: "300")

        XCTAssertEqual([lunch, dinner, settled, taxi], [true, true, true, true])
        XCTAssertEqual(model.activity.map(\.title), ["Taxi", "Sara paid You", "Dinner", "Lunch"])
        XCTAssertEqual(model.activity.map(\.kind), [.personal, .settlement, .groupExpense, .personal])
    }

    func testActivityDatesAreDescending() async throws {
        let env = try await AppEnvironment.make(fileURL: nil)
        let model = AppModel(environment: env)
        await model.load()

        _ = await model.addPersonalExpense(title: "First", amountText: "100")
        try await pause()
        _ = await model.addPersonalExpense(title: "Second", amountText: "200")
        try await pause()
        _ = await model.addPersonalExpense(title: "Third", amountText: "300")

        let dates = model.activity.map(\.date)
        XCTAssertEqual(dates, dates.sorted(by: >))
        XCTAssertEqual(model.activity.map(\.title), ["Third", "Second", "First"])
    }
}
