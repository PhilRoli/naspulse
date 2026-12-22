import XCTest
@testable import NASPulse

final class MounterTests: XCTestCase {
    func testMountCodes() {
        let expected: [(Int32, MountResult)] = [
            (0, .mounted), (17, .mounted), (2, .noSuchShare), (80, .authenticationFailed), (13, .authenticationFailed),
            (60, .unreachable), (65, .unreachable), (-128, .cancelled), (-6600, .failed(-6600))
        ]
        for (code, result) in expected { XCTAssertEqual(MountResult(code: code), result, "\(code)") }
    }

    func testUnmountCodes() {
        XCTAssertEqual(UnmountResult(status: 0), .unmounted)
        XCTAssertEqual(UnmountResult(status: 0xF8DA_0007), .unmounted)
        XCTAssertEqual(UnmountResult(status: 0xF8DA_0002), .busy)
        XCTAssertEqual(UnmountResult(status: 0xC010), .busy)
        XCTAssertEqual(UnmountResult(status: 0xF8DA_0008), .failed(0xF8DA_0008))
    }

    func testUnmountingAPathThatIsNoVolumeFails() async {
        let result = await SystemMounter().unmount(path: "/nonexistent-naspulse", force: false)
        XCTAssertNotEqual(result, .unmounted)
    }
}
