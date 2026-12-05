import Foundation
import BarabriCore

/// What the user typed in the split section of the group expense form.
struct SplitInput: Equatable {
    /// How the total is divided.
    enum Mode: String, CaseIterable, Identifiable {
        case equal, exact, percentage

        var id: String { rawValue }
    }

    var mode: Mode = .equal
    var participants: [ParticipantID]
    /// Amount text (exact mode) or percent text (percentage mode), keyed by participant.
    var values: [ParticipantID: String] = [:]

    /// Turns the typed input into a split. Values for people who are not participants are ignored.
    /// - Throws: `BarabriError.noParticipants` when there are no participants, and
    ///   `BarabriError.invalidAmount` when an exact or percentage value is missing, blank, zero or not a number.
    func makeSplit() throws -> SplitType {
        guard !participants.isEmpty else { throw BarabriError.noParticipants }
        switch mode {
        case .equal:
            return .equal
        case .exact:
            var allocations = Allocations()
            for participant in participants {
                allocations[participant] = try AmountParser.parse(values[participant] ?? "")
            }
            return .exact(allocations)
        case .percentage:
            var percentages: [ParticipantID: Decimal] = [:]
            for participant in participants {
                percentages[participant] = try AmountParser.parse(values[participant] ?? "")
            }
            return .percentage(percentages)
        }
    }
}
