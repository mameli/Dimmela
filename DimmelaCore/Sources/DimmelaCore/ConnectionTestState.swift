import Foundation

/// Captures every setting that affects a Provider profile's Test Connection outcome.
public struct ConnectionTestFingerprint: Equatable, Sendable {
    public let profileID: UUID
    public let baseURL: String
    public let model: String
    public let reasoning: Provider.ReasoningEffort?
    public let extraParameters: String?
    public let keyRevision: Int

    public init(profile: ProviderProfile, keyRevision: Int) {
        self.profileID = profile.id
        self.baseURL = profile.provider.baseURL
        self.model = profile.provider.model
        self.reasoning = profile.provider.reasoning
        self.extraParameters = profile.provider.extraParameters
        self.keyRevision = keyRevision
    }
}

public enum ConnectionTestOutcome: Equatable, Sendable {
    case success(message: String, elapsedSeconds: Double)
    case failure(message: String, elapsedSeconds: Double)

    public var elapsedSeconds: Double {
        switch self {
        case .success(_, let seconds), .failure(_, let seconds): seconds
        }
    }

    public var elapsedText: String {
        let formatted = elapsedSeconds.formatted(.number.precision(.fractionLength(1)))
        return "\(formatted) s"
    }
}

/// Pure state machine that ties Test Connection results to the exact settings that were tested.
/// Any edit, key change, profile switch, profile removal, or newer test invalidates earlier runs
/// so stale results can never overwrite current feedback or leave the editor busy.
public struct ConnectionTestState: Equatable, Sendable {
    public private(set) var activeToken: UUID?
    public private(set) var testedFingerprint: ConnectionTestFingerprint?
    public private(set) var outcome: ConnectionTestOutcome?

    public var isTesting: Bool { activeToken != nil }

    public init() {}

    public mutating func beginTest(for fingerprint: ConnectionTestFingerprint) -> UUID {
        let token = UUID()
        activeToken = token
        testedFingerprint = fingerprint
        outcome = nil
        return token
    }

    public mutating func invalidateIfChanged(_ currentFingerprint: ConnectionTestFingerprint) {
        guard let testedFingerprint, testedFingerprint != currentFingerprint else { return }
        reset()
    }

    public mutating func reset() {
        activeToken = nil
        testedFingerprint = nil
        outcome = nil
    }

    /// Applies a test outcome only if `token` is still the active test.
    @discardableResult
    public mutating func complete(token: UUID, outcome: ConnectionTestOutcome) -> Bool {
        guard activeToken == token else { return false }
        activeToken = nil
        self.outcome = outcome
        return true
    }
}
