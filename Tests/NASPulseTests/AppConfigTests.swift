import XCTest
@testable import NASPulse

final class AppConfigTests: XCTestCase {
    func testDefaults() {
        let config = AppConfig()
        XCTAssertEqual(config.host, "192.0.2.10")
        XCTAssertEqual(config.shares, ["media", "nasuser"])
        XCTAssertTrue(config.autoMount)
        XCTAssertFalse(config.notificationsEnabled)
    }

    func testOldSettingsWithMissingFieldsStillLoad() throws {
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"host":"nas.local"}"#.utf8))
        XCTAssertEqual(config.host, "nas.local")
        XCTAssertEqual(config.shares, AppConfig().shares)
        XCTAssertTrue(config.autoMount)
    }

    func testShareNames() {
        XCTAssertEqual(AppConfig.parseShare("  guestread "), "guestread")
        XCTAssertEqual(AppConfig.parseShare("My Files"), "My Files")
        for bad in ["", "  ", "a/b", "..", "timemachine", "TimeMachine "] {
            XCTAssertNil(AppConfig.parseShare(bad), bad)
        }
    }

    func testHostAndUser() {
        XCTAssertEqual(AppConfig.parseHost(" nas-box.local "), "nas-box.local")
        for bad in ["", "a b", "smb://x", "x/y", "-x"] { XCTAssertNil(AppConfig.parseHost(bad), bad) }
        XCTAssertEqual(AppConfig.parseUser(" nasuser "), "nasuser")
        for bad in ["", "a@b", "a:b", "a/b"] { XCTAssertNil(AppConfig.parseUser(bad), bad) }
    }

    func testNormalizeDropsTimeMachineAndDuplicates() {
        var config = AppConfig()
        config.host = "bad host"
        config.shares = ["a", "timemachine", "A", "b"]
        config.normalize()
        XCTAssertEqual(config.host, AppConfig.defaultHost)
        XCTAssertEqual(config.shares, ["a", "b"])
    }

    func testURLIsEscaped() {
        XCTAssertEqual(AppConfig().url(share: "My Files")?.absoluteString, "smb://nasuser@192.0.2.10/My%20Files")
    }
}
