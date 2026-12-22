import Foundation

struct MountEntry: Equatable {
    var type: String
    /// For SMB: `//user@host/share`, percent-escaped.
    var source: String
    var mountPoint: String
    var freeBytes: UInt64
}

protocol MountTableReading {
    func entries() -> [MountEntry]
}

/// Reads the kernel's cached mount table. MNT_NOWAIT never asks the server, so a vanished NAS can't block it.
struct SystemMountTable: MountTableReading {
    func entries() -> [MountEntry] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var buffer: [statfs] = Array(repeating: statfs(), count: Int(count) + 8)
        let size = Int32(buffer.count * MemoryLayout<statfs>.stride)
        let filled = getfsstat(&buffer, size, MNT_NOWAIT)
        return buffer.prefix(max(0, Int(filled))).map { stat in
            MountEntry(type: Self.string(stat.f_fstypename), source: Self.string(stat.f_mntfromname),
                       mountPoint: Self.string(stat.f_mntonname),
                       freeBytes: stat.f_bavail.multipliedReportingOverflow(by: UInt64(stat.f_bsize)).partialValue)
        }
    }

    /// The C strings are imported as fixed-size tuples.
    private static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(bytes: $0.prefix { $0 != 0 }, encoding: .utf8) ?? "" }
    }
}

enum MountMatcher {
    static let timeMachinePrefix = "/Volumes/.timemachine"

    /// The mount of `share` on `host`. Time Machine's own mounts never match.
    static func mount(of share: String, host: String, in entries: [MountEntry]) -> MountEntry? {
        entries.first { entry in
            guard entry.type == "smbfs", !entry.mountPoint.hasPrefix(timeMachinePrefix),
                  let source = parse(entry.source) else { return false }
            return source.host.caseInsensitiveCompare(host) == .orderedSame
                && source.share.caseInsensitiveCompare(share) == .orderedSame
        }
    }

    static func parse(_ source: String) -> (host: String, share: String)? {
        guard source.hasPrefix("//") else { return nil }
        let parts = source.dropFirst(2).split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let host = parts[0].split(separator: "@").last, !parts[1].isEmpty else { return nil }
        let share = String(parts[1])
        return (String(host), share.removingPercentEncoding ?? share)
    }
}
