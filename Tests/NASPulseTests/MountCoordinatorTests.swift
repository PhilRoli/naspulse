import XCTest
@testable import NASPulse

private let host = "192.0.2.10"

/// Plays NAS, mount table and clock. Its async calls run on the main actor, so parallel mounts cannot race.
private final class FakeNAS: Mounting, MountTableReading, ReachabilityProbing {
    var reachable = true
    var time = Date(timeIntervalSince1970: 0)
    var mountResults: [String: MountResult] = [:]
    var unmountResult = UnmountResult.unmounted
    var mountedShares: Set<String> = []
    var mountCalls: [(share: String, allowUI: Bool)] = []
    var unmountCalls: [(path: String, force: Bool)] = []
    var delay: UInt64 = 0
    var addsMount = true

    func entries() -> [MountEntry] {
        let timeMachine = MountEntry(type: "smbfs", source: "//nasuser@\(host)/a",
                                     mountPoint: "/Volumes/.timemachine/x/a", freeBytes: 0)
        return [timeMachine] + mountedShares.sorted().map {
            MountEntry(type: "smbfs", source: "//nasuser@\(host)/\($0)", mountPoint: "/Volumes/\($0)", freeBytes: 1)
        }
    }

    @MainActor func isReachable(host: String) async -> Bool { reachable }

    @MainActor func mount(_ url: URL, allowUI: Bool) async -> MountResult {
        let share = url.lastPathComponent
        mountCalls.append((share, allowUI))
        if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
        let result = mountResults[share] ?? .mounted
        if result == .mounted, addsMount { mountedShares.insert(share) }
        return result
    }

    @MainActor func unmount(path: String, force: Bool) async -> UnmountResult {
        unmountCalls.append((path, force))
        let result = force ? .unmounted : unmountResult
        if result == .unmounted { mountedShares.remove((path as NSString).lastPathComponent) }
        return result
    }
}

@MainActor
final class MountCoordinatorTests: XCTestCase {
    private let nas = FakeNAS()

    private func make(_ shares: [String] = ["a"], autoMount: Bool = true) -> MountCoordinator {
        var config = AppConfig()
        config.host = host
        config.user = "nasuser"
        config.shares = shares
        config.autoMount = autoMount
        return MountCoordinator(config: config, mounter: nas, table: nas, probe: nas, now: { [nas] in nas.time })
    }

    private func cycle(_ coordinator: MountCoordinator, after seconds: TimeInterval = 0) async {
        nas.time += seconds
        await coordinator.runCycle()
        await coordinator.waitForOperations()
    }

    func testNothingHappensBeforeSetup() async {
        let coordinator = make([])
        await cycle(coordinator)
        XCTAssertFalse(coordinator.state.isConfigured)
        XCTAssertEqual(StatusIcon(coordinator.state), .notSetUp)
        XCTAssertTrue(nas.mountCalls.isEmpty)
    }

    func testMissingSharesAreMountedSilently() async {
        let coordinator = make(["a", "b"])
        nas.mountedShares = ["b"]
        await cycle(coordinator)
        XCTAssertEqual(nas.mountCalls.map(\.share), ["a"])
        XCTAssertEqual(nas.mountCalls.map(\.allowUI), [false])
        XCTAssertTrue(coordinator.state.shares.allSatisfy(\.isMounted))
    }

    func testNothingIsMountedWhenAutomaticIsOffOrNASUnreachable() async {
        await cycle(make(autoMount: false))
        nas.reachable = false
        await cycle(make())
        XCTAssertTrue(nas.mountCalls.isEmpty)
    }

    func testShareEjectedElsewhereComesBack() async {
        let coordinator = make()
        await cycle(coordinator)
        nas.mountedShares = []
        await cycle(coordinator, after: 30)
        XCTAssertEqual(nas.mountCalls.count, 2)
        XCTAssertTrue(coordinator.state.shares[0].isMounted)
    }

    func testShareUnmountedInTheAppStaysUnmountedUntilMounted() async {
        let coordinator = make()
        await cycle(coordinator)
        coordinator.unmount("a")
        await coordinator.waitForOperations()
        coordinator.environmentChanged()
        await cycle(coordinator, after: 600)
        XCTAssertFalse(coordinator.state.shares[0].isMounted)
        XCTAssertEqual(nas.mountCalls.count, 1)

        coordinator.mount("a")
        await coordinator.waitForOperations()
        XCTAssertEqual(nas.mountCalls.last?.allowUI, true)
        nas.mountedShares = []
        await cycle(coordinator, after: 30)
        XCTAssertTrue(coordinator.state.shares[0].isMounted, "automatic mounting applies again")
    }

    func testRetriesBackOffAndResetOnEnvironmentChange() async {
        let coordinator = make()
        nas.mountResults["a"] = .failed(5)
        await cycle(coordinator)
        XCTAssertEqual(coordinator.state.shares[0].problem, .mountFailed(5))
        for (wait, calls) in [(59.0, 1), (1, 2), (119, 2), (1, 3), (299, 3), (1, 4), (299, 4), (1, 5)] {
            await cycle(coordinator, after: wait)
            XCTAssertEqual(nas.mountCalls.count, calls)
        }
        coordinator.environmentChanged()
        await cycle(coordinator)
        XCTAssertEqual(nas.mountCalls.count, 6)
    }

    func testRejectedPasswordWaitsForManualMount() async {
        let coordinator = make()
        nas.mountResults["a"] = .authenticationFailed
        await cycle(coordinator)
        coordinator.environmentChanged()
        await cycle(coordinator, after: 3600)
        XCTAssertEqual(nas.mountCalls.count, 1)
        nas.mountResults = [:]
        coordinator.mount("a")
        await coordinator.waitForOperations()
        XCTAssertTrue(coordinator.state.shares[0].isMounted)
        XCTAssertNil(coordinator.state.shares[0].problem)
    }

    func testOnlyOneOperationPerShareAtATime() async {
        let coordinator = make()
        nas.delay = 100_000_000
        await coordinator.runCycle()
        XCTAssertEqual(coordinator.state.shares[0].activity, .mounting)
        await coordinator.runCycle()
        coordinator.mount("a")
        await coordinator.waitForOperations()
        XCTAssertEqual(nas.mountCalls.count, 1)
        XCTAssertNil(coordinator.state.shares[0].activity)
    }

    func testUnreachableNeedsTwoFailedChecks() async {
        let coordinator = make()
        await cycle(coordinator)
        nas.reachable = false
        await cycle(coordinator)
        XCTAssertEqual(coordinator.state.reachability, .reachable)
        await cycle(coordinator)
        XCTAssertEqual(coordinator.state.reachability, .unreachable)
        XCTAssertTrue(nas.unmountCalls.isEmpty, "a vanished NAS must not trigger an unmount")
        nas.reachable = true
        await cycle(coordinator)
        XCTAssertEqual(coordinator.state.reachability, .reachable)
    }

    func testBusyShareStaysMountedAndCanBeForced() async {
        let coordinator = make()
        await cycle(coordinator)
        nas.unmountResult = .busy
        coordinator.unmount("a")
        await coordinator.waitForOperations()
        XCTAssertEqual(coordinator.state.shares[0].problem, .busy)
        XCTAssertTrue(coordinator.state.shares[0].isMounted)
        coordinator.unmount("a", force: true)
        await coordinator.waitForOperations()
        XCTAssertEqual(nas.unmountCalls.map(\.force), [false, true])
        XCTAssertFalse(coordinator.state.shares[0].isMounted)
    }

    func testBusyMessageExpires() async {
        let coordinator = make()
        await cycle(coordinator)
        nas.unmountResult = .busy
        coordinator.unmount("a")
        await coordinator.waitForOperations()
        await cycle(coordinator, after: 121)
        XCTAssertNil(coordinator.state.shares[0].problem)
    }

    func testUnmountThatCompletesAfterItsTimeoutIsRespected() async {
        let coordinator = make()
        await cycle(coordinator)
        nas.unmountResult = .timedOut
        coordinator.unmount("a")
        await coordinator.waitForOperations()
        XCTAssertEqual(coordinator.state.shares[0].problem, .unmountTimedOut)
        nas.mountedShares = []
        await cycle(coordinator, after: 30)
        XCTAssertEqual(nas.mountCalls.count, 1)
        XCTAssertFalse(coordinator.state.shares[0].isMounted)
    }

    func testShareMountedUnderAnotherAddressIsReported() async {
        let coordinator = make()
        nas.addsMount = false
        await cycle(coordinator)
        XCTAssertEqual(coordinator.state.shares[0].problem, .mountedUnderOtherAddress)
    }

    func testChangingTheHostDropsResultsForTheOldOne() async {
        let coordinator = make()
        nas.delay = 50_000_000
        nas.mountResults["a"] = .noSuchShare
        await coordinator.runCycle()
        coordinator.config.host = "10.0.0.1"
        await coordinator.waitForOperations()
        XCTAssertNil(coordinator.state.shares[0].problem)
        XCTAssertEqual(coordinator.state.reachability, .unknown)
    }

    func testEvents() async {
        let coordinator = make(["a", "b"])
        var events: [String] = []
        coordinator.onEvent = { events.append("lost \($0) restored \($1)") }
        await cycle(coordinator)
        nas.mountedShares = ["b"]
        await cycle(coordinator, after: 30)
        XCTAssertEqual(events, [], "a remount that works at once is not worth a notification")

        nas.reachable = false
        await cycle(coordinator)
        await cycle(coordinator)
        await cycle(coordinator)
        nas.reachable = true
        await cycle(coordinator)
        XCTAssertEqual(events, [#"lost ["a", "b"] restored []"#, #"lost [] restored ["a", "b"]"#])

        coordinator.unmount("a")
        await coordinator.waitForOperations()
        await cycle(coordinator)
        XCTAssertEqual(events.count, 2, "the user's own unmount is not a loss")
    }
}
