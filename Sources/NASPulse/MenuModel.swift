import Foundation

enum ShareAction: Equatable {
    case open, mount, unmount, forceUnmount

    var title: String {
        switch self {
        case .open: "Open"
        case .mount: "Mount"
        case .unmount: "Unmount"
        case .forceUnmount: "Force Unmount…"
        }
    }
}

enum StatusIcon: Equatable {
    case notSetUp, checking, allMounted, notMounted, unreachable

    init(_ state: NASState) {
        guard state.isConfigured else {
            self = .notSetUp
            return
        }
        switch state.reachability {
        case .unknown: self = .checking
        case .unreachable: self = .unreachable
        case .reachable: self = state.shares.allSatisfy(\.isMounted) ? .allMounted : .notMounted
        }
    }

    /// Always a drive: InternetCheck already uses a red dot for "offline".
    var symbol: String { self == .notMounted ? "externaldrive.badge.xmark" : "externaldrive.fill" }

    var isRed: Bool { self == .unreachable }

    var label: String {
        switch self {
        case .notSetUp: "NAS not set up"
        case .checking: "Checking NAS"
        case .allMounted: "NAS mounted"
        case .notMounted: "NAS not fully mounted"
        case .unreachable: "NAS unreachable"
        }
    }
}

enum MenuModel {
    static func header(_ state: NASState) -> String {
        guard state.isConfigured else { return "Add your NAS and shares in Preferences" }
        return switch state.reachability {
        case .unknown: "Checking NAS…"
        case .reachable: "NAS reachable"
        case .unreachable: "NAS unreachable"
        }
    }

    static func detail(_ share: ShareState, _ reachability: NASState.Reachability) -> String {
        switch share.activity {
        case .mounting: return "mounting…"
        case .unmounting: return "unmounting…"
        case nil: break
        }
        if let problem = share.problem { return text(problem) }
        guard share.isMounted else { return "not mounted" }
        if reachability == .unreachable { return "mounted, not responding" }
        guard let free = share.freeBytes else { return "mounted" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: free), countStyle: .file) + " free"
    }

    static func text(_ problem: ShareProblem) -> String {
        switch problem {
        case .noSuchShare: "no such share on the NAS"
        case .authenticationFailed: "sign-in needed, click Mount"
        case .serverUnreachable: "NAS didn't answer"
        case .mountedUnderOtherAddress: "already mounted under another address"
        case let .mountFailed(code): "mount failed (\(code))"
        case .busy: "in use, close its files first"
        case .unmountTimedOut: "unmount is taking too long"
        case .unmountFailed: "unmount failed"
        }
    }

    static func actions(_ share: ShareState, _ reachability: NASState.Reachability) -> [ShareAction] {
        guard share.activity == nil else { return [] }
        let unreachable = reachability == .unreachable
        guard share.isMounted else { return unreachable ? [] : [.mount] }
        // Opening a share whose server is gone would only hang Finder.
        let canForce = unreachable || share.problem?.isAboutUnmounting == true
        return (unreachable ? [] : [.open]) + [.unmount] + (canForce ? [.forceUnmount] : [])
    }

    static func canMountAll(_ state: NASState) -> Bool {
        state.shares.contains { actions($0, state.reachability).contains(.mount) }
    }

    static func canUnmountAll(_ state: NASState) -> Bool {
        state.shares.contains { actions($0, state.reachability).contains(.unmount) }
    }
}
