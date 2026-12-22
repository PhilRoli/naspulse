import DiskArbitration
import Foundation
import NetFS

enum MountResult: Equatable {
    case mounted, noSuchShare, authenticationFailed, unreachable, cancelled
    case failed(Int32)

    /// `NetFSMountURLSync` returns 0, a POSIX errno, or a negative OSStatus.
    init(code: Int32) {
        switch code {
        case 0, EEXIST: self = .mounted
        case ENOENT: self = .noSuchShare
        case EAUTH, EACCES, EPERM, ENEEDAUTH: self = .authenticationFailed
        case ETIMEDOUT, EHOSTUNREACH, EHOSTDOWN, ENETUNREACH, ENETDOWN, ECONNREFUSED: self = .unreachable
        case -128, ECANCELED: self = .cancelled
        default: self = .failed(code)
        }
    }
}

enum UnmountResult: Equatable {
    case unmounted, busy, timedOut
    case failed(UInt32)

    /// DiskArbitration reports its own codes or a wrapped errno (0xC000 | errno).
    init(status: UInt32) {
        switch status {
        case 0, 0xF8DA_0007, 0xC000 | UInt32(EINVAL): self = .unmounted // 0xF8DA0007: not mounted
        case 0xF8DA_0002, 0xC000 | UInt32(EBUSY): self = .busy
        default: self = .failed(status)
        }
    }
}

protocol Mounting {
    /// `allowUI` lets macOS ask for a missing password; background mounts must never do that.
    func mount(_ url: URL, allowUI: Bool) async -> MountResult
    func unmount(path: String, force: Bool) async -> UnmountResult
}

/// Blocking system calls run on their own queue: a dead server may hold them for a long time.
final class SystemMounter: Mounting {
    private let queue = DispatchQueue(label: "naspulse.mount", attributes: .concurrent)
    private let unmountTimeout: TimeInterval

    init(unmountTimeout: TimeInterval = 20) {
        self.unmountTimeout = unmountTimeout
    }

    func mount(_ url: URL, allowUI: Bool) async -> MountResult {
        await withCheckedContinuation { continuation in
            queue.async {
                let options = NSMutableDictionary()
                options[kNAUIOptionKey as String] = allowUI ? kNAUIOptionAllowUI : kNAUIOptionNoUI
                let code = NetFSMountURLSync(url as CFURL, nil, nil, nil, options, nil, nil)
                continuation.resume(returning: MountResult(code: code))
            }
        }
    }

    /// Uses DiskArbitration because plain `unmount(2)` blocks indefinitely in a packaged app.
    func unmount(path: String, force: Bool) async -> UnmountResult {
        await withCheckedContinuation { continuation in
            let request = UnmountRequest(continuation)
            queue.asyncAfter(deadline: .now() + unmountTimeout) { request.finish(.timedOut) }
            queue.async {
                guard let session = DASessionCreate(nil),
                      let disk = DADiskCreateFromVolumePath(nil, session, URL(fileURLWithPath: path) as CFURL)
                else { return request.finish(.failed(0)) }
                request.session = session
                DASessionSetDispatchQueue(session, DispatchQueue(label: "naspulse.unmount"))
                let options = force ? kDADiskUnmountOptionForce : kDADiskUnmountOptionDefault
                DADiskUnmount(disk, DADiskUnmountOptions(options), { _, dissenter, context in
                    let request = Unmanaged<UnmountRequest>.fromOpaque(context!).takeRetainedValue()
                    let status = dissenter.map { UInt32(bitPattern: DADissenterGetStatus($0)) } ?? 0
                    request.finish(UnmountResult(status: status))
                }, Unmanaged.passRetained(request).toOpaque())
            }
        }
    }
}

/// Resumes its continuation once, whichever of callback and timeout comes first.
private final class UnmountRequest: @unchecked Sendable {
    var session: DASession?
    private var continuation: CheckedContinuation<UnmountResult, Never>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<UnmountResult, Never>) { self.continuation = continuation }

    func finish(_ result: UnmountResult) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: result)
    }
}
