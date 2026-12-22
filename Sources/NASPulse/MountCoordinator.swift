import Foundation

/// Watches the NAS and brings missing shares back. It never unmounts anything on its own.
@MainActor
final class MountCoordinator {
    static let interval: TimeInterval = 30
    /// A first failed check is confirmed quickly instead of after a full interval.
    static let confirmInterval: TimeInterval = 5
    static let retryDelays: [TimeInterval] = [60, 120, 300]
    static let unmountProblemLifetime: TimeInterval = 120

    var config: AppConfig {
        didSet { configChanged(from: oldValue) }
    }
    private(set) var state = NASState()
    var onUpdate: ((NASState) -> Void)?
    /// Shares that became unavailable without the user asking for it, and shares that came back afterwards.
    var onEvent: ((_ lost: [String], _ restored: [String]) -> Void)?

    private struct Record {
        /// Unmounted in the app: stays that way until it is mounted again.
        var held = false
        /// An unmount timed out but may still complete; if it does, the share counts as held.
        var holdWhenGone = false
        var activity: ShareState.Activity?
        var problem: ShareProblem?
        var problemSince: Date?
        var failures = 0
        var nextTry: Date?
        var needsManualMount = false
        var wasAvailable = false
        var lossReported = false
    }

    private let mounter: Mounting
    private let table: MountTableReading
    private let probe: ReachabilityProbing
    private let now: () -> Date
    private var records: [String: Record] = [:]
    private var operations: [UUID: Task<Void, Never>] = [:]
    /// Bumped when host or user change, so results for the old server are dropped.
    private var generation = 0
    private var failedChecks = 0
    private var loopTask: Task<Void, Never>?

    init(config: AppConfig, mounter: Mounting = SystemMounter(), table: MountTableReading = SystemMountTable(),
         probe: ReachabilityProbing = TCPProbe(), now: @escaping () -> Date = Date.init) {
        self.config = config
        self.mounter = mounter
        self.table = table
        self.probe = probe
        self.now = now
    }

    // MARK: Checking

    func start() { restart() }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
    }

    /// Wake or network change: earlier failures say nothing about the new situation.
    func environmentChanged() {
        for name in records.keys {
            records[name]?.failures = 0
            records[name]?.nextTry = nil
        }
        if state.reachability != .unreachable { failedChecks = 0 }
        if loopTask != nil { restart() }
    }

    private func restart() {
        loopTask?.cancel()
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.runCycle()
                let delay = self.failedChecks == 1 ? Self.confirmInterval : Self.interval
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    func runCycle() async {
        guard config.isConfigured else { return refresh() }
        let current = generation
        let reachable = await probe.isReachable(host: config.host)
        guard !Task.isCancelled, current == generation else { return }
        failedChecks = reachable ? 0 : failedChecks + 1
        if reachable {
            state.reachability = .reachable
        } else if failedChecks >= 2 {
            state.reachability = .unreachable
        }
        refresh()
        if reachable, config.autoMount {
            for share in state.shares where shouldAutoMount(share) { startMount(share.name, allowUI: false) }
        }
        reportChanges()
    }

    private func shouldAutoMount(_ share: ShareState) -> Bool {
        let record = records[share.name] ?? Record()
        return !share.isMounted && record.activity == nil && !record.held && !record.needsManualMount
            && (record.nextTry ?? .distantPast) <= now()
    }

    // MARK: User actions

    func mount(_ name: String) {
        guard config.shares.contains(name) else { return }
        update(name) {
            $0.held = false
            $0.holdWhenGone = false
            $0.needsManualMount = false
            $0.failures = 0
            $0.nextTry = nil
        }
        startMount(name, allowUI: true)
    }

    func unmount(_ name: String, force: Bool = false) {
        guard let path = state.shares.first(where: { $0.name == name })?.mountPoint,
              records[name]?.activity == nil else { return }
        perform(name, .unmounting) { [mounter] in
            let result = await mounter.unmount(path: path, force: force)
            return { $0.finishUnmount(name, result) }
        }
    }

    func mountAll() {
        for share in state.shares where !share.isMounted { mount(share.name) }
    }

    func unmountAll() {
        for share in state.shares where share.isMounted { unmount(share.name) }
    }

    /// Waits for running mounts and unmounts (tests).
    func waitForOperations() async {
        while let task = operations.values.first { await task.value }
    }

    // MARK: Operations

    private func startMount(_ name: String, allowUI: Bool) {
        guard records[name]?.activity == nil, let url = config.url(share: name) else { return }
        perform(name, .mounting) { [mounter] in
            let result = await mounter.mount(url, allowUI: allowUI)
            return { $0.finishMount(name, result) }
        }
    }

    /// Runs one operation for a share; the returned closure applies its result unless the server changed meanwhile.
    private func perform(_ name: String, _ activity: ShareState.Activity,
                         _ work: @escaping () async -> (MountCoordinator) -> Void) {
        update(name) {
            $0.activity = activity
            $0.problem = nil
        }
        refresh()
        let current = generation
        let id = UUID()
        operations[id] = Task { [weak self] in
            let apply = await work()
            guard let self else { return }
            self.operations[id] = nil
            guard current == self.generation, self.config.shares.contains(name) else { return }
            self.update(name) { $0.activity = nil }
            apply(self)
            self.refresh()
            self.reportChanges()
        }
    }

    private func finishMount(_ name: String, _ result: MountResult) {
        let problem: ShareProblem
        switch result {
        case .mounted:
            // NetFS also reports success when the share is mounted under another name of the same server.
            if MountMatcher.mount(of: name, host: config.host, in: table.entries()) != nil { return }
            problem = .mountedUnderOtherAddress
        case .noSuchShare: problem = .noSuchShare
        case .authenticationFailed, .cancelled: problem = .authenticationFailed
        case .unreachable: problem = .serverUnreachable
        case let .failed(code): problem = .mountFailed(code)
        }
        update(name) {
            $0.problem = problem
            $0.needsManualMount = problem == .authenticationFailed
            $0.nextTry = now().addingTimeInterval(Self.retryDelays[min($0.failures, Self.retryDelays.count - 1)])
            $0.failures += 1
        }
    }

    private func finishUnmount(_ name: String, _ result: UnmountResult) {
        update(name) {
            $0.problemSince = now()
            switch result {
            case .unmounted: $0.held = true
            case .busy: $0.problem = .busy
            case .timedOut:
                $0.problem = .unmountTimedOut
                $0.holdWhenGone = true
            case .failed: $0.problem = .unmountFailed
            }
        }
    }

    // MARK: State

    private func update(_ name: String, _ change: (inout Record) -> Void) {
        change(&records[name, default: Record()])
    }

    /// Rebuilds the visible state from the mount table and the records.
    func refresh() {
        let entries = table.entries()
        records = records.filter { config.shares.contains($0.key) }
        state.isConfigured = config.isConfigured
        state.shares = config.shares.map { name in
            let mount = MountMatcher.mount(of: name, host: config.host, in: entries)
            update(name) { settle(&$0, isMounted: mount != nil) }
            return ShareState(name: name, mountPoint: mount?.mountPoint, freeBytes: mount?.freeBytes,
                              activity: records[name]?.activity, problem: records[name]?.problem)
        }
        onUpdate?(state)
    }

    /// Drops what the current mount status has made obsolete.
    private func settle(_ record: inout Record, isMounted: Bool) {
        guard record.activity == nil else { return }
        let aboutUnmounting = record.problem?.isAboutUnmounting == true
        if isMounted {
            record.held = false
            record.needsManualMount = false
            record.failures = 0
            record.nextTry = nil
            let age = record.problemSince.map { now().timeIntervalSince($0) } ?? 0
            if !aboutUnmounting || age > Self.unmountProblemLifetime {
                record.problem = nil
                record.holdWhenGone = false
            }
        } else {
            if record.holdWhenGone { record.held = true }
            record.holdWhenGone = false
            if aboutUnmounting { record.problem = nil }
        }
    }

    private func reportChanges() {
        var lost: [String] = []
        var restored: [String] = []
        let unreachable = state.reachability == .unreachable
        for share in state.shares {
            update(share.name) { record in
                if record.held {
                    record.wasAvailable = false
                    record.lossReported = false
                } else if share.isMounted, !unreachable {
                    if record.lossReported { restored.append(share.name) }
                    record.wasAvailable = true
                    record.lossReported = false
                } else if record.wasAvailable, !record.lossReported, share.activity == nil,
                          unreachable || !config.autoMount || share.problem != nil {
                    // While an automatic remount may still fix it, stay quiet.
                    lost.append(share.name)
                    record.lossReported = true
                }
            }
        }
        if !lost.isEmpty || !restored.isEmpty { onEvent?(lost, restored) }
    }

    private func configChanged(from old: AppConfig) {
        guard config != old else { return }
        if config.host != old.host || config.user != old.user {
            generation += 1
            records = [:]
            failedChecks = 0
            state.reachability = .unknown
        }
        refresh()
        if loopTask != nil { restart() }
    }
}
