import XCTest
@testable import Type4Me

final class PreRollEligibilityTests: XCTestCase {
    func testBuiltInMicIsEligibleWithoutQueryingAggregate() {
        var aggregateQueries = 0
        let eligible = RecognitionSession.isPreRollEligible(
            category: .builtIn,
            isAggregate: false,
            aggregateContainsBluetooth: {
                aggregateQueries += 1
                // Fail-safe lookup returns true for non-aggregate devices; it must not run.
                return true
            }
        )
        XCTAssertTrue(eligible)
        XCTAssertEqual(aggregateQueries, 0)
    }

    func testExternalMicIsEligible() {
        let eligible = RecognitionSession.isPreRollEligible(
            category: .external,
            isAggregate: false,
            aggregateContainsBluetooth: { XCTFail("must not query aggregate for external device"); return true }
        )
        XCTAssertTrue(eligible)
    }

    func testBluetoothDeviceIsNotEligible() {
        let eligible = RecognitionSession.isPreRollEligible(
            category: .bluetooth,
            isAggregate: false,
            aggregateContainsBluetooth: { XCTFail("must not query aggregate for bluetooth device"); return true }
        )
        XCTAssertFalse(eligible)
    }

    func testVirtualDeviceIsEligibleUnlessAggregateHasBluetooth() {
        XCTAssertTrue(
            RecognitionSession.isPreRollEligible(
                category: .virtual,
                isAggregate: false,
                aggregateContainsBluetooth: { XCTFail("must not query aggregate for non-aggregate virtual device"); return true }
            )
        )
        XCTAssertFalse(
            RecognitionSession.isPreRollEligible(
                category: .virtual,
                isAggregate: true,
                aggregateContainsBluetooth: { true }
            )
        )
        XCTAssertTrue(
            RecognitionSession.isPreRollEligible(
                category: .virtual,
                isAggregate: true,
                aggregateContainsBluetooth: { false }
            )
        )
    }

    func testOtherDeviceIsNotEligible() {
        XCTAssertFalse(
            RecognitionSession.isPreRollEligible(
                category: .other,
                isAggregate: false,
                aggregateContainsBluetooth: { XCTFail("must not query aggregate for other device"); return true }
            )
        )
    }
}
