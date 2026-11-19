import XCTest
@testable import BarabriCore

/// White-box basis-path gap cases G1-G6 for `PercentageSplitStrategy.allocate`.
final class PercentageSplitGapTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")

    /// Builds an exact Decimal from a string (a Double literal like 33.33 is not exact).
    private func dec(_ text: String) throws -> Decimal {
        try XCTUnwrap(Decimal(string: text))
    }

    private func roundingCaseResult() throws -> Allocations {
        let strategy = PercentageSplitStrategy(percentages: [
            ali: try dec("33.33"),
            ahmed: try dec("33.33"),
            sara: try dec("33.34")
        ])
        return try strategy.allocate(total: try dec("100.01"), participants: [ali, ahmed, sara])
    }

    // G1: rounding changes shares, so the correction applied to participants[0] is non-zero.
    func testG1RoundingProducesNonZeroCorrection() throws {
        let result = try roundingCaseResult()

        // Hand computation (code: raw = total * pct / 100, rounded to scale 2 with .bankers,
        // difference = total - sum(rounded) added to participants[0]):
        //   ali   raw = 100.01 * 33.33 / 100 = 33.333333 -> 33.33 (third decimal 3, rounds down)
        //   ahmed raw = 100.01 * 33.33 / 100 = 33.333333 -> 33.33
        //   sara  raw = 100.01 * 33.34 / 100 = 33.343334 -> 33.34 (third decimal 3, rounds down)
        //   rounded sum = 33.33 + 33.33 + 33.34 = 100.00
        //   difference  = 100.01 - 100.00 = 0.01 (non-zero) -> participants[0] = ali
        // Expected: shares sum back to the total 100.01, and the result differs from the
        // plain rounded shares (ali gets 33.34, not 33.33).
        XCTAssertEqual(result.values.reduce(0, +), try dec("100.01"))
        XCTAssertNotEqual(result[ali], try dec("33.33"))
        XCTAssertEqual(result.count, 3)
    }

    // G2: same input; check who receives the 0.01 correction.
    func testG2CorrectionGoesToFirstParticipant() throws {
        let result = try roundingCaseResult()

        // Hand computation (see G1): rounded 33.33 / 33.33 / 33.34, difference 0.01 -> ali.
        // Expected: ali 33.33 + 0.01 = 33.34, ahmed 33.33 (unchanged), sara 33.34 (unchanged).
        XCTAssertEqual(result[ali], try dec("33.34"))
        XCTAssertEqual(result[ahmed], try dec("33.33"))
        XCTAssertEqual(result[sara], try dec("33.34"))
    }

    // G3: a participant with 0% is allowed (the non-negative check is >= 0) and gets 0.
    func testG3ZeroPercentParticipantGetsZeroShare() throws {
        let strategy = PercentageSplitStrategy(percentages: [ali: 100, ahmed: 0])
        let result = try strategy.allocate(total: 100, participants: [ali, ahmed])

        // Hand computation: ali raw = 100 * 100 / 100 = 100 -> 100.00; ahmed raw = 100 * 0 / 100 = 0.
        // rounded sum = 100, difference = 0, so nothing is added to ali.
        // Expected: ali 100, ahmed 0.
        XCTAssertEqual(result[ali], 100)
        XCTAssertEqual(result[ahmed], 0)
    }

    // G4a: percentages summing to 99.99 fail the sum == 100 guard.
    func testG4PercentageSumJustBelowHundredIsRejected() throws {
        let strategy = PercentageSplitStrategy(percentages: [ali: 50, ahmed: try dec("49.99")])

        // Hand computation: 50 + 49.99 = 99.99 != 100 -> BarabriError.invalidPercentageTotal.
        XCTAssertThrowsError(try strategy.allocate(total: 100, participants: [ali, ahmed])) { error in
            XCTAssertEqual(error as? BarabriError, .invalidPercentageTotal)
        }
    }

    // G4b: percentages summing to 100.01 fail the sum == 100 guard.
    func testG4PercentageSumJustAboveHundredIsRejected() throws {
        let strategy = PercentageSplitStrategy(percentages: [ali: 50, ahmed: try dec("50.01")])

        // Hand computation: 50 + 50.01 = 100.01 != 100 -> BarabriError.invalidPercentageTotal.
        XCTAssertThrowsError(try strategy.allocate(total: 100, participants: [ali, ahmed])) { error in
            XCTAssertEqual(error as? BarabriError, .invalidPercentageTotal)
        }
    }

    // G5: an extra key in percentages fails the keys == participants guard.
    func testG5ExtraPercentageKeyIsRejected() {
        let strategy = PercentageSplitStrategy(percentages: [ali: 50, ahmed: 50])

        // Hand computation: keys {ali, ahmed} != participants {ali}
        // -> BarabriError.participantNotFound (checked before the sum guard).
        XCTAssertThrowsError(try strategy.allocate(total: 100, participants: [ali])) { error in
            XCTAssertEqual(error as? BarabriError, .participantNotFound)
        }
    }

    // G6: a single participant at 100% receives the whole total.
    func testG6SingleParticipantAtHundredPercentGetsTotal() throws {
        let strategy = PercentageSplitStrategy(percentages: [ali: 100])
        let result = try strategy.allocate(total: 250, participants: [ali])

        // Hand computation: ali raw = 250 * 100 / 100 = 250 -> 250.00; difference = 0.
        // Expected: [ali: 250].
        XCTAssertEqual(result, [ali: 250])
    }
}
