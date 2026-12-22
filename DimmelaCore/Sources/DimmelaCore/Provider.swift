import Foundation
import TranscriptCore

/// The OpenAI-compatible server Post-processing calls. The API key is not stored here: it
/// lives in the Keychain.
public struct Provider: Codable, Equatable, Hashable, Sendable {
    public typealias ReasoningEffort = TranscriptCore.ReasoningEffort
    public typealias Failure = ProviderEndpoint.ValidationError

    public static let openRouter = Provider(baseURL: "https://openrouter.ai/api/v1", model: "anthropic/claude-haiku-5.5")

    public var baseURL: String
    public var model: String
    /// How much the model reasons before answering; `nil` leaves it to the model.
    public var reasoning: ReasoningEffort?
    /// What the model needs beyond the reasoning level, as the user wrote it: a JSON object added
    /// to every request (see `ExtraParameters`). `nil` without any.
    public var extraParameters: String?

    public init(baseURL: String, model: String, reasoning: ReasoningEffort? = nil, extraParameters: String? = nil) {
        self.baseURL = baseURL
        self.model = model
        self.reasoning = reasoning
        self.extraParameters = extraParameters
    }

    /// Plain HTTP only towards this Mac: to any other machine, even on the local network, the
    /// key and the Transcript would travel readable.
    static let loopbackHosts: Set<String> = ProviderEndpoint.loopbackHosts

    /// A server on this Mac, by its address.
    public var isOnThisMac: Bool {
        ProviderEndpoint.isOnThisMac(baseURL)
    }

    /// The base URL to call, if the provider is usable.
    public func validatedBaseURL() throws -> URL {
        try ProviderEndpoint.validateBaseURL(baseURL, model: model, requireModel: true)
    }
}
