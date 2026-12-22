import XCTest
@testable import NASPulse

final class MenuModelTests: XCTestCase {
    private let mounted = ShareState(name: "a", mountPoint: "/Volumes/a", freeBytes: 422_000_000_000)
    private let missing = ShareState(name: "b")

    func testIcon() {
        XCTAssertEqual(StatusIcon(NASState()), .checking)
        XCTAssertEqual(StatusIcon(NASState(reachability: .reachable, shares: [mounted])), .allMounted)
        XCTAssertEqual(StatusIcon(NASState(reachability: .reachable, shares: [mounted, missing])), .notMounted)
        XCTAssertEqual(StatusIcon(NASState(reachability: .unreachable, shares: [mounted])), .unreachable)
    }

    func testUnreachableIsARedDriveNotADot() {
        XCTAssertTrue(StatusIcon.unreachable.symbol.hasPrefix("externaldrive"))
        XCTAssertTrue(StatusIcon.unreachable.isRed)
        XCTAssertFalse(StatusIcon.notMounted.isRed)
    }

    func testDetail() {
        XCTAssertTrue(MenuModel.detail(mounted, .reachable).hasSuffix("GB free"))
        XCTAssertEqual(MenuModel.detail(mounted, .unreachable), "mounted, not responding")
        XCTAssertEqual(MenuModel.detail(missing, .reachable), "not mounted")
        var share = missing
        share.problem = .noSuchShare
        XCTAssertEqual(MenuModel.detail(share, .reachable), "no such share on the NAS")
        share.activity = .mounting
        XCTAssertEqual(MenuModel.detail(share, .reachable), "mounting…")
        XCTAssertEqual(MenuModel.actions(share, .reachable), [])
    }

    func testActions() {
        XCTAssertEqual(MenuModel.actions(mounted, .reachable), [.open, .unmount])
        XCTAssertEqual(MenuModel.actions(missing, .reachable), [.mount])
        XCTAssertEqual(MenuModel.actions(missing, .unreachable), [])
        XCTAssertEqual(MenuModel.actions(mounted, .unreachable), [.unmount, .forceUnmount])
        var busy = mounted
        busy.problem = .busy
        XCTAssertEqual(MenuModel.actions(busy, .reachable), [.open, .unmount, .forceUnmount])
    }

    func testAllButtons() {
        let state = NASState(reachability: .reachable, shares: [mounted])
        XCTAssertFalse(MenuModel.canMountAll(state))
        XCTAssertTrue(MenuModel.canUnmountAll(state))
    }
}
