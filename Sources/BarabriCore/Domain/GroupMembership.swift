import Foundation

extension ExpenseGroup {
    /// Throws `BarabriError.memberNotFound` unless every id is a member of this group.
    public func requireMembers(_ ids: some Sequence<ParticipantID>) throws {
        let memberIDs = Set(members.map(\.id))
        guard ids.allSatisfy({ memberIDs.contains($0) }) else { throw BarabriError.memberNotFound }
    }
}

extension GroupRepository {
    /// Returns the group, or throws `BarabriError.groupNotFound` if it does not exist.
    public func requireGroup(id: UUID) async throws -> ExpenseGroup {
        guard let group = try await group(id: id) else { throw BarabriError.groupNotFound }
        return group
    }
}
