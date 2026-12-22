import Foundation
@_exported import TranscriptCore

extension AppIdentity {
    public static let dimmela = AppIdentity(
        name: "Dimmela",
        slug: "dimmela",
        systemPrompt: """
            You write text for Dimmela, an app for dictation. You have no tools and you are not working \
            on code: reply only with the text the instructions ask for, nothing before or after it.
            """
    )
}

extension AgentCLI {
    /// A new Provider profile for this CLI, using its unified low-latency defaults.
    public func profile() -> ProviderProfile {
        ProviderProfile(name: name, provider: Provider(baseURL: baseURL, model: "", reasoning: defaultReasoning))
    }

    public func executable(refresh: Bool = false) async -> URL? {
        await executable(identity: .dimmela, refresh: refresh)
    }
}

extension AgentCLI.Runner {
    /// As long as a remote Provider's request may take: the user is waiting for the paste.
    public static let timeout: Duration = .seconds(30)

    public init(
        _ cli: AgentCLI,
        locate: (@Sendable () async -> URL?)? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        timeout: Duration = AgentCLI.Runner.timeout,
        retries: Int? = 0,
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.init(
            cli,
            identity: .dimmela,
            locate: locate,
            environment: environment,
            timeout: timeout,
            retries: retries,
            log: log
        )
    }

    public func client(for profile: ProviderProfile) -> ChatClient {
        client(model: profile.provider.model, reasoning: profile.provider.reasoning)
    }
}

extension Provider {
    public var agentCLI: AgentCLI? { AgentCLI.from(baseURL: baseURL) }
}

extension ProviderProfile {
    public var agentCLI: AgentCLI? { provider.agentCLI }
}

extension ChatClient {
    /// Short retry pauses for interactive dictation: the user is waiting for the paste.
    public static let retryWaits: [Duration] = RetryPolicy.interactive.waits

    public func retrying(
        after waits: [Duration] = ChatClient.retryWaits,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) -> ChatClient {
        retrying(policy: RetryPolicy(waits: waits, longestWait: RetryPolicy.interactive.longestWait), sleep: sleep)
    }
}

extension Vocabulary {
    public static let example = Vocabulary.example(term: "Jira = gira, ira | the issue tracker at work")
    public static let fileTemplate = Vocabulary.fileTemplate(example: "Jira = gira, ira | the issue tracker at work")
}
