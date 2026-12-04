import XCTest
import BarabriCore
@testable import BarabriApp

@MainActor
final class AppModelEditingTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")

    private func makeLoadedModel() async throws -> (UUID, AppModel) {
        let env = try await AppEnvironment.make(fileURL: nil)
        let model = AppModel(environment: env)
        await model.load()
        return (try XCTUnwrap(model.groups.first?.group.id), model)
    }

    private func members(of groupID: UUID, in model: AppModel) -> [Member] {
        model.groups.first { $0.group.id == groupID }?.group.members ?? []
    }

    // MARK: - Groups

    func testCreateGroupTrimsNameAndAddsTheUser() async throws {
        let (_, model) = try await makeLoadedModel()

        let saved = await model.createGroup(name: "  Naran trip ")

        XCTAssertTrue(saved)
        XCTAssertEqual(model.groups.count, 2)
        let created = try XCTUnwrap(model.groups.first { $0.group.name == "Naran trip" })
        XCTAssertEqual(created.group.members, [Member(id: ali, name: "Ali")])
    }

    // MARK: - Members

    func testAddMemberDerivesIDFromName() async throws {
        let (groupID, model) = try await makeLoadedModel()

        let saved = await model.addMember(groupID: groupID, name: "Zain Ali")

        XCTAssertTrue(saved)
        XCTAssertTrue(members(of: groupID, in: model).contains(Member(id: ParticipantID("zain-ali"), name: "Zain Ali")))
    }

    func testAddingSameMemberAgainIsRejected() async throws {
        let (groupID, model) = try await makeLoadedModel()
        _ = await model.addMember(groupID: groupID, name: "Zain Ali")

        // "zain ali" -> id "zain-ali", which already exists.
        let saved = await model.addMember(groupID: groupID, name: "zain ali")

        XCTAssertFalse(saved)
        XCTAssertEqual(model.errorMessage, BarabriError.duplicateMember.localizedDescription)
        // Ali, Ahmed, Sara + Zain Ali = 4.
        XCTAssertEqual(members(of: groupID, in: model).count, 4)
    }

    func testAddingBlankMemberIsRejected() async throws {
        let (groupID, model) = try await makeLoadedModel()

        let saved = await model.addMember(groupID: groupID, name: "   ")

        XCTAssertFalse(saved)
        XCTAssertEqual(model.errorMessage, BarabriError.emptyName.localizedDescription)
        XCTAssertEqual(members(of: groupID, in: model).count, 3)
    }

    func testRemoveMemberWithoutHistory() async throws {
        let (groupID, model) = try await makeLoadedModel()

        let saved = await model.removeMember(groupID: groupID, id: ahmed)

        XCTAssertTrue(saved)
        XCTAssertFalse(members(of: groupID, in: model).contains { $0.id == ahmed })
    }

    func testRemovingYourselfIsRejected() async throws {
        let (groupID, model) = try await makeLoadedModel()

        let saved = await model.removeMember(groupID: groupID, id: ali)

        XCTAssertFalse(saved)
        XCTAssertEqual(model.errorMessage, AppError.cannotRemoveYourself.localizedDescription)
        XCTAssertTrue(members(of: groupID, in: model).contains { $0.id == ali })
    }

    func testRemovingMemberWithHistoryIsRejected() async throws {
        let (groupID, model) = try await makeLoadedModel()
        let added = await model.addGroupExpense(
            groupID: groupID,
            title: "Dinner",
            amountText: "3,000",
            payer: ali,
            split: SplitInput(mode: .equal, participants: [ali, ahmed, sara])
        )
        XCTAssertTrue(added)

        let saved = await model.removeMember(groupID: groupID, id: sara)

        XCTAssertFalse(saved)
        XCTAssertEqual(model.errorMessage, AppError.memberHasHistory.localizedDescription)
        XCTAssertTrue(members(of: groupID, in: model).contains { $0.id == sara })
    }

    // MARK: - Categories

    func testAddCategoryParsesLimit() async throws {
        let (_, model) = try await makeLoadedModel()

        let saved = await model.addCategory(name: "Food", limitText: "20,000")

        XCTAssertTrue(saved)
        let food = try XCTUnwrap(model.budget?.categories.first { $0.name == "Food" })
        XCTAssertEqual(food.limit.amount, 20000)
    }

    func testCategoryLimitsCannotExceedBudget() async throws {
        let (_, model) = try await makeLoadedModel()
        _ = await model.addCategory(name: "Food", limitText: "20,000")

        // 20000 already allocated + 40000 = 60000 > 50000.
        let saved = await model.addCategory(name: "Rent", limitText: "40000")

        XCTAssertFalse(saved)
        XCTAssertEqual(model.errorMessage, BarabriError.invalidAllocationTotal.localizedDescription)
        XCTAssertEqual(model.budget?.categories.count, 1)
    }

    // MARK: - Personal expenses

    func testPersonalExpenseInCategoryIsTrackedAndListed() async throws {
        let (_, model) = try await makeLoadedModel()
        _ = await model.addCategory(name: "Food", limitText: "20,000")
        let food = try XCTUnwrap(model.budget?.categories.first { $0.name == "Food" })

        let saved = await model.addPersonalExpense(title: "Groceries", amountText: "2,500", categoryID: food.id)

        XCTAssertTrue(saved)
        // "2,500" -> 2500, all in Food.
        XCTAssertEqual(model.budgetSummary?.spentByCategory[food.id], 2500)
        let item = try XCTUnwrap(model.activity.first)
        XCTAssertEqual(item.kind, .personal)
        XCTAssertEqual(item.title, "Groceries")
        XCTAssertEqual(item.subtitle, "Food")
        XCTAssertEqual(item.amount, 2500)
    }

    func testPersonalExpenseWithoutCategoryShowsBudgetName() async throws {
        let (_, model) = try await makeLoadedModel()

        let saved = await model.addPersonalExpense(title: "Lunch", amountText: "500")

        XCTAssertTrue(saved)
        XCTAssertEqual(model.activity.first?.kind, .personal)
        XCTAssertEqual(model.activity.first?.subtitle, "Monthly budget")
    }
}
