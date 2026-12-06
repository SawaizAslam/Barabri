import XCTest
import BarabriCore
@testable import BarabriApp

@MainActor
final class SplitInputTests: XCTestCase {
    private let ali = ParticipantID("ali")
    private let ahmed = ParticipantID("ahmed")
    private let sara = ParticipantID("sara")
    private let zed = ParticipantID("zed")

    private var everyone: [ParticipantID] { [ali, ahmed, sara] }

    private func assertThrows(
        _ input: SplitInput,
        _ expected: BarabriError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try input.makeSplit(), file: file, line: line) { error in
            XCTAssertEqual(error as? BarabriError, expected, file: file, line: line)
        }
    }

    // MARK: - Equal

    func testEqualModeMakesEqualSplit() throws {
        let input = SplitInput(mode: .equal, participants: everyone)

        let split = try input.makeSplit()

        guard case .equal = split else {
            return XCTFail("Expected .equal, got \(split)")
        }
    }

    // MARK: - Exact

    func testExactModeParsesAmountsWithSeparators() throws {
        let input = SplitInput(
            mode: .exact,
            participants: everyone,
            values: [ali: "1,000", ahmed: "1500", sara: "500"]
        )

        let split = try input.makeSplit()

        guard case .exact(let allocations) = split else {
            return XCTFail("Expected .exact, got \(split)")
        }
        // "1,000" -> 1000 (separator ignored), "1500" -> 1500, "500" -> 500.
        XCTAssertEqual(allocations, [ali: 1000, ahmed: 1500, sara: 500])
    }

    func testExactModeWithMissingValueThrowsInvalidAmount() {
        let input = SplitInput(mode: .exact, participants: everyone, values: [ali: "1000", ahmed: "2000"])

        assertThrows(input, .invalidAmount)
    }

    func testExactModeWithNonNumericValueThrowsInvalidAmount() {
        let input = SplitInput(
            mode: .exact,
            participants: everyone,
            values: [ali: "1000", ahmed: "abc", sara: "500"]
        )

        assertThrows(input, .invalidAmount)
    }

    func testExactModeWithZeroValueThrowsInvalidAmount() {
        let input = SplitInput(
            mode: .exact,
            participants: everyone,
            values: [ali: "1000", ahmed: "0", sara: "500"]
        )

        assertThrows(input, .invalidAmount)
    }

    func testExactModeIgnoresValuesForNonParticipants() throws {
        let input = SplitInput(
            mode: .exact,
            participants: [ali, ahmed],
            values: [ali: "1000", ahmed: "2000", zed: "700"]
        )

        let split = try input.makeSplit()

        guard case .exact(let allocations) = split else {
            return XCTFail("Expected .exact, got \(split)")
        }
        // zed is not a participant, so only ali and ahmed are allocated.
        XCTAssertEqual(allocations, [ali: 1000, ahmed: 2000])
    }

    // MARK: - Percentage

    func testPercentageModeMakesPercentageSplit() throws {
        let input = SplitInput(
            mode: .percentage,
            participants: everyone,
            values: [ali: "50", ahmed: "30", sara: "20"]
        )

        let split = try input.makeSplit()

        guard case .percentage(let percentages) = split else {
            return XCTFail("Expected .percentage, got \(split)")
        }
        XCTAssertEqual(percentages, [ali: 50, ahmed: 30, sara: 20])
    }

    func testPercentageModeWithMissingValueThrowsInvalidAmount() {
        let input = SplitInput(mode: .percentage, participants: everyone, values: [ali: "50", ahmed: "50"])

        assertThrows(input, .invalidAmount)
    }

    func testPercentageModeIgnoresValuesForNonParticipants() throws {
        let input = SplitInput(
            mode: .percentage,
            participants: [ali, sara],
            values: [ali: "60", sara: "40", zed: "10"]
        )

        let split = try input.makeSplit()

        guard case .percentage(let percentages) = split else {
            return XCTFail("Expected .percentage, got \(split)")
        }
        XCTAssertEqual(percentages, [ali: 60, sara: 40])
    }

    // MARK: - No participants

    func testEmptyParticipantsThrowsNoParticipantsInEveryMode() {
        for mode in SplitInput.Mode.allCases {
            let input = SplitInput(mode: mode, participants: [], values: [ali: "100"])

            XCTAssertThrowsError(try input.makeSplit(), "mode \(mode)") { error in
                XCTAssertEqual(error as? BarabriError, .noParticipants, "mode \(mode)")
            }
        }
    }
}
