import AppKit
import XCTest

extension XCTestCase {
    /// Waits for the result of an animation instead of its nominal duration,
    /// which a busy machine can exceed. Fails after 10 seconds.
    ///
    /// Not for animations of a window itself (`NSAnimationContext`), such as its
    /// opacity: they stand still while the display is asleep, so the test would
    /// fail on a locked Mac. Use `withInstantWindowAnimations` for those.
    @MainActor
    func waitForAnimation(
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        until condition: () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), message, file: file, line: line)
    }

    /// Makes the window animations that `body` starts take no time, so they reach
    /// the values the code asked for even while the display is asleep.
    @MainActor
    func withInstantWindowAnimations(_ body: () -> Void) throws {
        typealias SetDuration = @convention(c) (NSAnimationContext, Selector, TimeInterval) -> Void
        let selector = #selector(setter: NSAnimationContext.duration)
        let method = try XCTUnwrap(class_getInstanceMethod(NSAnimationContext.self, selector))
        let original = method_getImplementation(method)
        let setDuration = unsafeBitCast(original, to: SetDuration.self)
        let instant: @convention(block) (NSAnimationContext, TimeInterval) -> Void = { context, _ in
            setDuration(context, selector, 0)
        }
        let replacement = imp_implementationWithBlock(instant)
        method_setImplementation(method, replacement)
        defer {
            method_setImplementation(method, original)
            imp_removeBlock(replacement)
        }
        body()
    }
}
