import Foundation
import Network

protocol ReachabilityProbing {
    func isReachable(host: String) async -> Bool
}

/// The NAS counts as reachable when its SMB port accepts a TCP connection.
struct TCPProbe: ReachabilityProbing {
    var port: UInt16 = 445
    var timeout: TimeInterval = 2

    func isReachable(host: String) async -> Bool {
        guard let port = NWEndpoint.Port(rawValue: port) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let queue = DispatchQueue(label: "naspulse.probe")
        return await withCheckedContinuation { continuation in
            var finished = false // only touched on `queue`
            let finish = { (reachable: Bool) in
                guard !finished else { return }
                finished = true
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: reachable)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .cancelled: finish(false)
                default: break // .waiting may still recover, e.g. right after wake
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { finish(false) }
            connection.start(queue: queue)
        }
    }
}

/// Fires `onChange` whenever the system network path changes (interface switch, link or VPN up/down).
final class NetworkChangeObserver {
    private let monitor = NWPathMonitor()
    private var isFirstUpdate = true

    init(onChange: @escaping @MainActor () -> Void) {
        monitor.pathUpdateHandler = { [weak self] _ in
            guard let self else { return }
            // The initial callback only reports the current state; it is not a change.
            if self.isFirstUpdate {
                self.isFirstUpdate = false
                return
            }
            Task { @MainActor in onChange() }
        }
        monitor.start(queue: DispatchQueue(label: "naspulse.path"))
    }

    deinit { monitor.cancel() }
}
