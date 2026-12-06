import XCTest
@testable import BarabriCore

/// Runs `addMember` calls at the same time against the real JSON repository (in memory)
/// and checks that no member is lost and no id is added twice.
final class GroupServiceConcurrencyTests: XCTestCase {
    /// Each scenario repeats with a fresh store and group so an interleaving is very likely to show up.
    private static let rounds = 100
    private static let distinctMemberCount = 20
    private static let sameIDCallCount = 10

    private func makeService() -> GroupService {
        GroupService(repository: JSONGroupRepository(store: JSONFileStore(fileURL: nil)))
    }

    /// Starts every call before awaiting any of them and returns one `Result` per call.
    private func addSimultaneously(
        _ ids: [ParticipantID],
        to groupID: UUID,
        using service: GroupService
    ) async -> [Result<ExpenseGroup, any Error>] {
        await withTaskGroup(of: Result<ExpenseGroup, any Error>.self) { taskGroup in
            for id in ids {
                taskGroup.addTask {
                    do {
                        let group = try await service.addMember(toGroup: groupID, id: id, name: "Name \(id.value)")
                        return .success(group)
                    } catch {
                        return .failure(error)
                    }
                }
            }

            var results: [Result<ExpenseGroup, any Error>] = []
            for await result in taskGroup {
                results.append(result)
            }
            return results
        }
    }

    func testSimultaneousAddMemberWithDifferentIDsKeepsEveryMember() async throws {
        let ids = (1...Self.distinctMemberCount).map { ParticipantID(String(format: "member-%02d", $0)) }

        for round in 1...Self.rounds {
            let service = makeService()
            let group = try await service.createGroup(name: "Flat")

            let results = await addSimultaneously(ids, to: group.id, using: service)

            let failures = results.filter { if case .failure = $0 { return true } else { return false } }
            XCTAssertTrue(failures.isEmpty, "round \(round): \(failures.count) addMember calls failed")

            let stored = try await service.group(id: group.id)
            let storedIDs = stored.members.map(\.id)
            XCTAssertEqual(
                storedIDs.count,
                Self.distinctMemberCount,
                "round \(round): expected \(Self.distinctMemberCount) members, found \(storedIDs.count)"
            )
            XCTAssertEqual(Set(storedIDs), Set(ids), "round \(round): stored member ids do not match")
        }
    }

    func testSimultaneousAddMemberWithSameIDAddsItExactlyOnce() async throws {
        let duplicate = ParticipantID("ali")
        let ids = Array(repeating: duplicate, count: Self.sameIDCallCount)

        for round in 1...Self.rounds {
            let service = makeService()
            let group = try await service.createGroup(name: "Flat")

            let results = await addSimultaneously(ids, to: group.id, using: service)

            var successCount = 0
            var duplicateCount = 0
            for result in results {
                switch result {
                case .success:
                    successCount += 1
                case .failure(let error):
                    XCTAssertEqual(error as? BarabriError, .duplicateMember, "round \(round): unexpected error")
                    if error as? BarabriError == .duplicateMember {
                        duplicateCount += 1
                    }
                }
            }
            XCTAssertEqual(successCount, 1, "round \(round): expected exactly 1 success, got \(successCount)")
            XCTAssertEqual(
                duplicateCount,
                Self.sameIDCallCount - 1,
                "round \(round): expected \(Self.sameIDCallCount - 1) duplicateMember errors, got \(duplicateCount)"
            )

            let stored = try await service.group(id: group.id)
            let matching = stored.members.filter { $0.id == duplicate }
            XCTAssertEqual(matching.count, 1, "round \(round): expected the id once, found \(matching.count)")
        }
    }
}
