import XCTest
import BarabriCore
@testable import BarabriApp

@MainActor
final class AppModelLoadTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")

    private func makeLoadedModel() async throws -> (AppEnvironment, AppModel) {
        let env = try await AppEnvironment.make(fileURL: nil)
        let model = AppModel(environment: env)
        await model.load()
        return (env, model)
    }

    func testLoadPublishesSeededBudget() async throws {
        let (_, model) = try await makeLoadedModel()

        XCTAssertEqual(model.budget?.name, "Monthly budget")
        XCTAssertEqual(model.budgetSummary?.spent, 0)
        XCTAssertNotNil(model.summary)
        XCTAssertNil(model.errorMessage)
    }

    func testLoadPublishesSeededGroupWithNoObligations() async throws {
        let (_, model) = try await makeLoadedModel()

        XCTAssertEqual(model.groups.count, 1)
        XCTAssertEqual(model.groups.first?.group.name, "Flatmates")
        XCTAssertEqual(model.groups.first?.obligations.isEmpty, true)
        XCTAssertEqual(model.groups.first?.expenses.isEmpty, true)
        XCTAssertEqual(model.groups.first?.settlements.isEmpty, true)
    }

    func testLoadOnFreshEnvironmentHasNoActivity() async throws {
        let (_, model) = try await makeLoadedModel()

        XCTAssertTrue(model.activity.isEmpty)
    }

    func testDisplayNameShowsYouForTheUser() async throws {
        let (_, model) = try await makeLoadedModel()
        let group = try XCTUnwrap(model.groups.first?.group)

        XCTAssertEqual(model.displayName(of: ali, in: group), "You")
    }

    func testDisplayNameShowsMemberName() async throws {
        let (_, model) = try await makeLoadedModel()
        let group = try XCTUnwrap(model.groups.first?.group)

        XCTAssertEqual(model.displayName(of: ahmed, in: group), "Ahmed")
    }

    func testDisplayNameFallsBackToRawIDForUnknownMember() async throws {
        let (_, model) = try await makeLoadedModel()
        let group = try XCTUnwrap(model.groups.first?.group)

        XCTAssertEqual(model.displayName(of: ParticipantID("zed"), in: group), "zed")
    }

    func testEnvironmentExposesUserName() async throws {
        let (env, _) = try await makeLoadedModel()

        XCTAssertEqual(env.userName, "Ali")
    }
}
