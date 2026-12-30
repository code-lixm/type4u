import XCTest
@testable import Type4Me

final class SilentInputFallbackPolicyTests: XCTestCase {
    private func device(_ uid: String, _ name: String, _ category: AudioInputDeviceCategory) -> AudioInputDevice {
        AudioInputDevice(uid: uid, name: name, category: category)
    }

    func testIdleExternalDeviceFallsBackToBuiltInMic() {
        let devices = [
            device("remote", "MiRemoteV 2ch", .external),
            device("builtin", "MacBook Pro麦克风", .builtIn),
        ]
        XCTAssertEqual(
            SilentInputFallbackPolicy.fallbackUID(active: devices[0], devices: devices),
            "builtin"
        )
    }

    func testBuiltInDeviceHasNoFallback() {
        let devices = [
            device("builtin", "MacBook Pro麦克风", .builtIn),
            device("remote", "MiRemoteV 2ch", .external),
        ]
        XCTAssertNil(SilentInputFallbackPolicy.fallbackUID(active: devices[0], devices: devices))
    }

    func testContinuityMicrophoneFallsBackToBuiltInMic() {
        let devices = [
            device("iphone", "iPhone的麦克风", .other),
            device("builtin", "MacBook Pro麦克风", .builtIn),
        ]
        XCTAssertEqual(
            SilentInputFallbackPolicy.fallbackUID(active: devices[0], devices: devices),
            "builtin"
        )
    }

    func testNoFallbackWhenBuiltInMicIsUnavailable() {
        let devices = [device("remote", "MiRemoteV 2ch", .external)]
        XCTAssertNil(SilentInputFallbackPolicy.fallbackUID(active: devices[0], devices: devices))
    }

    func testNoFallbackWithoutAnActiveDevice() {
        let devices = [device("builtin", "MacBook Pro麦克风", .builtIn)]
        XCTAssertNil(SilentInputFallbackPolicy.fallbackUID(active: nil, devices: devices))
    }
}
