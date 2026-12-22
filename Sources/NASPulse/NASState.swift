import Foundation

enum ShareProblem: Equatable {
    case noSuchShare, authenticationFailed, serverUnreachable, mountedUnderOtherAddress
    case mountFailed(Int32)
    case busy, unmountTimedOut, unmountFailed

    var isAboutUnmounting: Bool {
        switch self {
        case .busy, .unmountTimedOut, .unmountFailed: true
        default: false
        }
    }
}

struct ShareState: Equatable {
    enum Activity { case mounting, unmounting }
    var name: String
    var mountPoint: String?
    var freeBytes: UInt64?
    var activity: Activity?
    var problem: ShareProblem?

    var isMounted: Bool { mountPoint != nil }
}

struct NASState: Equatable {
    enum Reachability { case unknown, reachable, unreachable }
    var isConfigured = true
    var reachability: Reachability = .unknown
    var shares: [ShareState] = []
}
