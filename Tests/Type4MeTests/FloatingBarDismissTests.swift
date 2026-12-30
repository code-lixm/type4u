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

    /// The bar grows out of its own center when it first appears, and that
    /// layer animation is cleaned up with the window.
    func testShowStartsEnterExpandAnimationAndHideClearsIt() {
        let state = AppState()
        let controller = FloatingBarController(state: state)
        defer { controller.panel.orderOut(nil) }
        state.barPhase = .done
        controller.show()
        let layer = controller.panel.contentView?.layer
        XCTAssertNotNil(layer?.animation(forKey: "type4me.enterExpand"))
        controller.hide(style: .standard)
        XCTAssertNil(layer?.animation(forKey: "type4me.enterExpand"))
        XCTAssertNotNil(layer?.animation(forKey: "type4me.exitCollapse"))
    }

    /// A test that ends in `.done` must not leave a real capsule on the user's
    /// desktop: AppKit retains a visible window in `NSApp.windows` for the rest
    /// of the process, which looked exactly like a stuck "已完成" capsule for
    /// the whole test run.
    func testPanelNeverReachesTheScreenDuringTests() {
        let state = AppState()
        let controller = FloatingBarController(state: state)
        defer { controller.panel.orderOut(nil) }
        state.barPhase = .done
        controller.show()
        XCTAssertTrue(controller.panel.isVisible)
        XCTAssertFalse(controller.panel.isPresentedOnScreen)
    }
}
