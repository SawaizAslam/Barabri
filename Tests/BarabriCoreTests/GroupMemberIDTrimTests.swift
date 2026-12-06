import XCTest
@testable import BarabriCore

private actor TrimTestGroupRepository: AtomicGroupRepository {
    private var storage: [UUID: ExpenseGroup] = [:]

    func save(_ group: ExpenseGroup) async throws {
        storage[group.id] = group
    }

    func group(id: UUID) async throws -> ExpenseGroup? {
        storage[id]
    }

    func groups() async throws -> [ExpenseGroup] {
        Array(storage.values)
    }

    func update(
        groupID: UUID,
        _ change: @Sendable (inout ExpenseGroup) throws -> Void
    ) async throws -> ExpenseGroup {
        guard var group = storage[groupID] else {
            throw BarabriError.groupNotFound
        }
        try change(&group)
        storage[groupID] = group
        return group
    }
}

/// FI-03: `addMember` must trim the member id once, then use the trimmed id
/// for the duplicate check and for the stored member.
final class GroupMemberIDTrimTests: XCTestCase {
    private var repository: TrimTestGroupRepository!
    private var service: GroupService!

    override func setUp() async throws {
        try await super.setUp()
        repository = TrimTestGroupRepository()
        service = GroupService(repository: repository)
    }

    override func tearDown() async throws {
        repository = nil
        service = nil
        try await super.tearDown()
    }

    func testAddMemberStoresTrimmedID() async throws {
        let group = try await service.createGroup(name: "Flat")

        let updated = try await service.addMember(toGroup: group.id, id: ParticipantID("  sara  "), name: "Sara")

        XCTAssertEqual(updated.members.map(\.id), [ParticipantID("sara")])

        let stored = try await repository.group(id: group.id)
        XCTAssertEqual(stored?.members.map(\.id), [ParticipantID("sara")])
    }

    func testAddMemberWithLeadingSpaceIDThrowsDuplicateMember() async throws {
        let group = try await service.createGroup(name: "Flat")
        _ = try await service.addMember(toGroup: group.id, id: ParticipantID("ali"), name: "Ali")

        do {
            _ = try await service.addMember(toGroup: group.id, id: ParticipantID(" ali"), name: "Ali")
            XCTFail("expected .duplicateMember")
        } catch {
            XCTAssertEqual(error as? BarabriError, .duplicateMember)
        }

        let stored = try await repository.group(id: group.id)
        XCTAssertEqual(stored?.members.count, 1)
        XCTAssertEqual(stored?.members.map(\.id), [ParticipantID("ali")])
    }

    func testAddMemberWithTrailingNewlineIDThrowsDuplicateMember() async throws {
        let group = try await service.createGroup(name: "Flat")
        _ = try await service.addMember(toGroup: group.id, id: ParticipantID("ali"), name: "Ali")

        do {
            _ = try await service.addMember(toGroup: group.id, id: ParticipantID("ali\n"), name: "Ali")
            XCTFail("expected .duplicateMember")
        } catch {
            XCTAssertEqual(error as? BarabriError, .duplicateMember)
        }

        let stored = try await repository.group(id: group.id)
        XCTAssertEqual(stored?.members.count, 1)
    }

    func testAddMemberWithBlankIDStillThrowsEmptyName() async throws {
        let group = try await service.createGroup(name: "Flat")

        do {
            _ = try await service.addMember(toGroup: group.id, id: ParticipantID("   "), name: "Sara")
            XCTFail("expected .emptyName")
        } catch {
            XCTAssertEqual(error as? BarabriError, .emptyName)
        }

        let stored = try await repository.group(id: group.id)
        XCTAssertEqual(stored?.members.isEmpty, true)
    }
}
