import Foundation

/// The input for recording a completed settlement: `from` (the debtor) paid `to` (the creditor) `amount`.
public struct SettlementRequest: Sendable, Equatable {
    public let groupID: UUID
    public let from: ParticipantID
    public let to: ParticipantID
    public let amount: Decimal
    public let method: SettlementMethod
    public let recordedAt: Date

    public init(
        groupID: UUID,
        from: ParticipantID,
        to: ParticipantID,
        amount: Decimal,
        method: SettlementMethod,
        recordedAt: Date = Date()
    ) {
        self.groupID = groupID
        self.from = from
        self.to = to
        self.amount = amount
        self.method = method
        self.recordedAt = recordedAt
    }
}
