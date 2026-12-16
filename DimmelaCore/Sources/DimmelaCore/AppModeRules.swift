import Foundation

/// A per-application Default Mode rule: when a Dictation starts in the app identified by
/// `bundleIdentifier`, Dimmela starts with `modeID` (or Transcript only when `modeID` is empty)
/// instead of the global Default Mode.
public struct AppModeRule: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var bundleIdentifier: String
    public var appName: String
    /// Empty string means Transcript only (no Post-processing).
    public var modeID: String

    public var id: String { bundleIdentifier }

    public init(bundleIdentifier: String, appName: String, modeID: String = "") {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.modeID = modeID
    }
}

/// Collection of per-app Default Mode rules, stored as JSON in UserDefaults so `@AppStorage` can
/// bind to it directly.
public struct AppModeRules: Codable, Equatable, Sendable, RawRepresentable {
    public var rules: [AppModeRule]

    public init(rules: [AppModeRule] = []) {
        self.rules = rules
    }

    /// Returns the rule matching `app`'s bundle identifier (case-insensitive), if any.
    public func rule(for app: TargetApp?) -> AppModeRule? {
        guard let bundleID = app?.bundleIdentifier?.lowercased(), !bundleID.isEmpty else { return nil }
        return rules.first { $0.bundleIdentifier.lowercased() == bundleID }
    }

    /// Resolves the starting Mode for a Dictation in `app`.
    /// - Returns `(mode, matchedRule)`: `matchedRule` is true when a valid per-app rule decided the Mode.
    /// - If a rule points to a Mode that is no longer enabled, falls back to `globalDefault` with `matchedRule = false`.
    public func resolve(
        for app: TargetApp?,
        enabledModes: [Mode],
        globalDefault: Mode?
    ) -> (mode: Mode?, matchedRule: Bool) {
        guard let rule = rule(for: app) else {
            return (globalDefault, false)
        }
        if rule.modeID.isEmpty {
            return (nil, true)
        }
        if let enabled = enabledModes.first(where: { $0.id == rule.modeID }) {
            return (enabled, true)
        }
        return (globalDefault, false)
    }

    public mutating func upsert(_ rule: AppModeRule) {
        let key = rule.bundleIdentifier.lowercased()
        if let index = rules.firstIndex(where: { $0.bundleIdentifier.lowercased() == key }) {
            rules[index] = rule
        } else {
            rules.append(rule)
        }
    }

    public mutating func remove(bundleIdentifier: String) {
        let key = bundleIdentifier.lowercased()
        rules.removeAll { $0.bundleIdentifier.lowercased() == key }
    }

    private enum CodingKeys: String, CodingKey { case rules }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rules = try container.decode([AppModeRule].self, forKey: .rules)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(rules, forKey: .rules)
    }

    public init?(rawValue: String) {
        guard let decoded = try? JSONDecoder().decode(Self.self, from: Data(rawValue.utf8)) else { return nil }
        self = decoded
    }

    public var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}
