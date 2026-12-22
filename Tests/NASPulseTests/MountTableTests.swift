import XCTest
@testable import NASPulse

final class MountTableTests: XCTestCase {
    private let host = "192.0.2.10"

    private func entry(_ source: String, _ point: String, type: String = "smbfs") -> MountEntry {
        MountEntry(type: type, source: source, mountPoint: point, freeBytes: 5)
    }

    func testFindsShareAtItsRealMountPoint() {
        let entries = [entry("//nasuser@192.0.2.10/other", "/Volumes/other"),
                       entry("//nasuser@192.0.2.10/media", "/Volumes/media-1")]
        let mount = MountMatcher.mount(of: "media", host: host, in: entries)
        XCTAssertEqual(mount?.mountPoint, "/Volumes/media-1")
        XCTAssertEqual(mount?.freeBytes, 5)
    }

    func testHostAndShareIgnoreCaseAndEscapes() {
        let entries = [entry("//nasuser@NAS-Box.local/My%20Files", "/Volumes/My Files")]
        XCTAssertNotNil(MountMatcher.mount(of: "my files", host: "nas-box.LOCAL", in: entries))
    }

    func testIgnoresTimeMachineOtherHostsAndOtherTypes() {
        let entries = [entry("//nasuser@192.0.2.10/x", "/Volumes/.timemachine/192.0.2.10/ID/x"),
                       entry("//nasuser@192.0.2.9/x", "/Volumes/x"),
                       entry("//nasuser@192.0.2.10/x", "/Volumes/x", type: "nfs"),
                       entry("/dev/disk3s5", "/")]
        XCTAssertNil(MountMatcher.mount(of: "x", host: host, in: entries))
    }

    func testSystemTableContainsTheRootVolume() {
        let root = SystemMountTable().entries().first { $0.mountPoint == "/" }
        XCTAssertEqual(root?.type, "apfs")
        XCTAssertGreaterThan(root?.freeBytes ?? 0, 0)
    }
}
