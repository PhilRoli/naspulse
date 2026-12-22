import AppKit
import MenuBarKit
import UserNotifications
import XCTest
@testable import NASPulse

private struct FakeLoginItem: LoginItemManaging {
    var isEnabled = false
    func register() throws {}
    func unregister() throws {}
}

private final class FakeScheduler: NotificationScheduler {
    var requests: [UNNotificationRequest] = []
    func add(_ request: UNNotificationRequest, withCompletionHandler: (@Sendable (Error?) -> Void)?) {
        requests.append(request)
    }
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool { true }
}

@MainActor
final class InterfaceTests: XCTestCase {
    private func makePrefs() -> PreferencesWindowController {
        PreferencesWindowController(config: AppConfig(), loginItem: LoginItemController(manager: FakeLoginItem()))
    }

    func testMenuListsSharesWithTheirActions() {
        let bar = StatusBarController()
        var actions: [ShareAction] = []
        bar.onAction = { action, _ in actions.append(action) }
        bar.render(NASState(reachability: .reachable, shares: [
            ShareState(name: "a", mountPoint: "/Volumes/a", freeBytes: 1), ShareState(name: "b")
        ]))
        bar.rebuild()
        let titles = bar.menu.items.map(\.title)
        XCTAssertEqual(titles.filter { ["Open", "Unmount", "Mount"].contains($0) }, ["Open", "Unmount", "Mount"])
        bar.menu.performActionForItem(at: titles.firstIndex(of: "Mount")!)
        XCTAssertEqual(actions, [.mount])
    }

    func testAddingShares() {
        let prefs = makePrefs()
        var saved: AppConfig?
        prefs.onChange = { saved = $0 }
        prefs.addField.stringValue = "timemachine"
        prefs.addShare()
        XCTAssertFalse(prefs.errorLabel.stringValue.isEmpty)
        XCTAssertNil(saved)
        prefs.addField.stringValue = "guestread"
        prefs.addShare()
        XCTAssertEqual(saved?.shares.last, "guestread")
        XCTAssertEqual(prefs.errorLabel.stringValue, "")
        prefs.addField.stringValue = "GuestRead"
        prefs.addShare()
        XCTAssertEqual(prefs.errorLabel.stringValue, "Already in the list")
    }

    func testInvalidAddressIsNotSaved() {
        let prefs = makePrefs()
        var saves = 0
        prefs.onChange = { _ in saves += 1 }
        prefs.hostField.stringValue = "bad host"
        prefs.userField.stringValue = "nasuser"
        prefs.commitServer()
        XCTAssertEqual(saves, 0)
        prefs.hostField.stringValue = "nas-box.local"
        prefs.commitServer()
        XCTAssertEqual(prefs.config.host, "nas-box.local")
        XCTAssertEqual(saves, 1)
    }

    func testNotifications() {
        let scheduler = FakeScheduler()
        NotificationManager(scheduler: scheduler).notify(lost: ["a", "b"], restored: [])
        XCTAssertEqual(scheduler.requests.map(\.content.body), ["a, b"])
    }
}
