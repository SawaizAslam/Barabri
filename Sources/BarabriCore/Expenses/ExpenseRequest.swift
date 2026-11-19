import Foundation

/// The input for recording a shared expense in a group.
public struct ExpenseRequest: Sendable {
    public let groupID: UUID
    public let title: String
    public let total: Decimal
    public let payer: ParticipantID
    public let participants: [ParticipantID]
    public let split: SplitType
    public let recordedAt: Date

    public init(
        groupID: UUID,
        title: String,
        total: Decimal,
        payer: ParticipantID,
        participants: [ParticipantID],
        split: SplitType,
        recordedAt: Date = Date()
    ) {
        self.groupID = groupID
        self.title = title
        self.total = total
        self.payer = payer
        self.participants = participants
        self.split = split
        self.recordedAt = recordedAt
    }
}
