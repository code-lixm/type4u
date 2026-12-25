import XCTest
import AppKit
@testable import Type4Me

@MainActor
final class FloatingBarDismissTests: XCTestCase {
    func testDismissHidesDoneStatusCapsule() {
        let state = AppState()
        state.barPhase = .done
        state.dismissFloatingBar()
        XCTAssertEqual(state.barPhase, .hidden)
    }

    func testDismissHidesErrorStatusCapsule() {
        let state = AppState()
        state.barPhase = .error
        state.dismissFloatingBar()
        XCTAssertEqual(state.barPhase, .hidden)
    }

    func testDismissLeavesRecordingAlone() {
        let state = AppState()
        state.barPhase = .recording
        state.dismissFloatingBar()
        XCTAssertEqual(state.barPhase, .recording)
    }

    /// A stale collapse animation with no completion block must not leave the
    /// capsule on screen forever: the hide watchdog still orders it out.
    func testHideCompletesEvenWhenCollapseAnimationNeverCallsBack() async throws {
        let state = AppState()
        let controller = FloatingBarController(state: state)
        defer { controller.panel.orderOut(nil) }
        state.barPhase = .done
        controller.show()
        XCTAssertTrue(controller.panel.isVisible)
        let layer = controller.panel.contentView?.layer
        let stale = CABasicAnimation(keyPath: "opacity")
        stale.duration = 60
        stale.isRemovedOnCompletion = false
        layer?.add(stale, forKey: "type4me.exitCollapse")
        controller.hide(style: .standard)
        try await Task.sleep(for: .milliseconds(950))
        XCTAssertFalse(controller.panel.isVisible, "watchdog must order the panel out")
    }
}
