import Foundation
import MenuBarKit

struct AppConfig: Codable, Equatable, DefaultInitializable {
    /// Empty until the user enters an address.
    var host = ""
    var user = NSUserName()
    var shares: [String] = []
    var autoMount = true
    var notificationsEnabled = false

    var isConfigured: Bool { !host.isEmpty && !shares.isEmpty }

    /// Trimmed share name, or nil when it can't be managed. Time Machine's share belongs to backupd.
    static func parseShare(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), name != ".", name != "..",
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              name.caseInsensitiveCompare("timemachine") != .orderedSame
        else { return nil }
        return name
    }

    /// Trimmed host name or IPv4 address, nil when unusable.
    static func parseHost(_ text: String) -> String? {
        let host = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = "^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$"
        return host.range(of: pattern, options: .regularExpression) == nil ? nil : host
    }

    static func parseUser(_ text: String) -> String? {
        let user = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet(charactersIn: "/@:").union(.controlCharacters)
        return user.isEmpty || user.rangeOfCharacter(from: forbidden) != nil ? nil : user
    }

    func contains(share: String) -> Bool {
        shares.contains { $0.caseInsensitiveCompare(share) == .orderedSame }
    }

    /// Repairs unusable values, so a hand-edited config can never make the app manage the Time Machine share.
    mutating func normalize() {
        host = Self.parseHost(host) ?? ""
        user = Self.parseUser(user) ?? NSUserName()
        let names = shares.compactMap(Self.parseShare)
        shares = []
        for name in names where !contains(share: name) { shares.append(name) }
    }

    func url(share: String) -> URL? {
        guard !host.isEmpty else { return nil }
        var parts = URLComponents()
        parts.scheme = "smb"
        parts.user = user
        parts.host = host
        parts.path = "/" + share
        return parts.url
    }
}

extension AppConfig {
    /// Per-field fallback so adding a field later never wipes a user's saved settings.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppConfig()
        host = try container.decodeIfPresent(String.self, forKey: .host) ?? defaults.host
        user = try container.decodeIfPresent(String.self, forKey: .user) ?? defaults.user
        shares = try container.decodeIfPresent([String].self, forKey: .shares) ?? defaults.shares
        autoMount = try container.decodeIfPresent(Bool.self, forKey: .autoMount) ?? defaults.autoMount
        notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled)
            ?? defaults.notificationsEnabled
    }
}

typealias AppConfigStore = JSONDefaultsStore<AppConfig>
