import Network
import XCTest
@testable import NASPulse

final class ReachabilityTests: XCTestCase {
    func testReachableOnlyWhileSomethingListens() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let ready = expectation(description: "listening")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { $0.start(queue: .global()) }
        listener.start(queue: .global())
        await fulfillment(of: [ready], timeout: 2)
        let port = try XCTUnwrap(listener.port?.rawValue)

        let open = await TCPProbe(port: port, timeout: 1).isReachable(host: "127.0.0.1")
        XCTAssertTrue(open)

        listener.cancel()
        try await Task.sleep(nanoseconds: 200_000_000)
        let start = Date()
        let closed = await TCPProbe(port: port, timeout: 0.5).isReachable(host: "127.0.0.1")
        XCTAssertFalse(closed)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }
}
