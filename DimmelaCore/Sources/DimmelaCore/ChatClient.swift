import Foundation

public struct ChatMessage: Codable, Equatable, Sendable {
    public enum Sender: String, Codable, Sendable {
        case system, user, assistant
    }

    public let role: Sender
    public let content: String

    public init(role: Sender, content: String) {
        self.role = role
        self.content = content
    }
}

/// Client for any server with an OpenAI-compatible API (`POST {baseURL}/chat/completions`):
/// remote providers such as OpenRouter and local servers such as LM Studio or Ollama.
public struct ChatClient: Sendable {
    public enum Failure: LocalizedError, Equatable {
        /// The provider answered with an error: HTTP status and message as it sent them. When it
        /// refused the request (400, 422), also what Settings added to it, which may be the cause:
        /// the reasoning level if it was sent, and whether there were Extra parameters.
        case http(status: Int, message: String, reasoning: Provider.ReasoningEffort? = nil, hasExtraParameters: Bool = false)
        /// No usable text in the reply.
        case emptyReply
        /// The model stopped at the length limit: the reply is cut in half.
        case truncated
        /// Nothing answers at a server's address on this Mac (`host:port`): it is not running, or
        /// not installed, since Dimmela does not install it. The program is named by its default
        /// port, the only thing that tells them apart.
        case localServerNotRunning(address: String, port: Int?)

        public var errorDescription: String? {
            switch self {
            case .http(let status, let message, let reasoning, let hasExtraParameters):
                Self.withSettings("The provider answered with error \(status): \(message)", reasoning, hasExtraParameters)
            case .emptyReply:
                "The provider returned no text."
            case .truncated:
                "The model's reply was cut off by the length limit."
            case .localServerNotRunning(let address, 11434):
                "Nothing answers at \(address): Ollama is not open. Ollama is a separate app that Dimmela does not install: get it from ollama.com, open it, then try again."
            case .localServerNotRunning(let address, 1234):
                "Nothing answers at \(address): LM Studio's server is not running. Start it in LM Studio's Developer tab, then try again."
            case .localServerNotRunning(let address, _):
                "Nothing answers at \(address): the server on this Mac (llama.cpp, Ollama or LM Studio) is not running. Dimmela does not install it: start it, then try again."
            }
        }

        /// The error with what Settings adds beyond a plain request, never the parameters
        /// themselves: the message also goes to the log, which *Report a Problem…* includes.
        private static func withSettings(_ error: String, _ reasoning: Provider.ReasoningEffort?, _ hasExtraParameters: Bool) -> String {
            let settings: String? = switch (reasoning, hasExtraParameters) {
            case (let reasoning?, true): "Settings › Post-processing sets Reasoning: \(reasoning.displayName) and Extra parameters."
            case (let reasoning?, false): "Settings › Post-processing sets Reasoning: \(reasoning.displayName)."
            case (nil, true): "Settings › Post-processing sets Extra parameters."
            case (nil, false): nil
            }
            guard let settings else { return error }
            // A message cut at 300 characters ends with "…": no full stop after it.
            return error + (error.last.map { ".!?…".contains($0) } == true ? " " : ". ") + settings
        }
    }

    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private let baseURL: URL
    private let apiKey: String?
    public let model: String
    public let reasoning: Provider.ReasoningEffort?
    private let extraParameters: String?
    private var transport: Transport

    public init(
        baseURL: URL, apiKey: String?, model: String, reasoning: Provider.ReasoningEffort? = nil,
        extraParameters: String? = nil, transport: @escaping Transport
    ) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.reasoning = reasoning
        self.extraParameters = extraParameters
        self.transport = transport
    }

    /// Whether requests carry Extra parameters, without saying which.
    public var hasExtraParameters: Bool {
        !((try? ExtraParameters.parse(extraParameters ?? "").isEmpty) ?? true)
    }

    /// The coding agent CLI backing this client, or `nil` for an HTTP Provider.
    public var agentCLI: AgentCLI? {
        AgentCLI.allCases.first { $0.baseURL == baseURL.absoluteString }
    }

    /// The pauses before a request that failed for a passing reason is sent again: twice more.
    /// Short, unlike Takku's: the user is waiting for the paste.
    public static let retryWaits: [Duration] = [.seconds(1), .seconds(3)]
    /// A provider asking to wait longer than this is not waited for: the Transcript is pasted.
    static let longestRetryWait: Duration = .seconds(5)

    /// The same client, sending a request again after each of `waits` when it failed for a reason
    /// that passes by itself: the connection missing or lost, the provider busy or over its rate
    /// (408, 429, 5xx). The seconds the provider asks for in `Retry-After` are waited when they
    /// are more than the pause, unless they are over `longestRetryWait`: then its error is the
    /// answer, as it is once the pauses are used up. Not sent again: a timeout, which already
    /// took long, and what the request itself causes (400, 401). Cancelling the task ends the wait.
    public func retrying(
        after waits: [Duration] = ChatClient.retryWaits,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) -> ChatClient {
        var client = self
        let transport = self.transport
        client.transport = { request in
            var pauses = waits[...]
            while true {
                let wait: Duration
                do {
                    let (data, response): (Data, HTTPURLResponse)
        do {
            (data, response) = try await transport(request)
        } catch let error as URLError where error.code == .cannotConnectToHost {
            // Refused: on this Mac that means no server, which the system's message does not say.
            guard let host = baseURL.host(), Provider.loopbackHosts.contains(host.lowercased()) else { throw error }
            throw Failure.localServerNotRunning(address: host + (baseURL.port.map { ":\($0)" } ?? ""), port: baseURL.port)
        }
                    guard Self.passesByItself(status: response.statusCode), let pause = pauses.popFirst(),
                          case let asked = Self.retryAfter(response) ?? .zero, asked <= Self.longestRetryWait
                    else { return (data, response) }
                    wait = max(pause, asked)
                } catch let error as URLError where Self.passingErrors.contains(error.code) {
                    guard let pause = pauses.popFirst() else { throw error }
                    wait = pause
                }
                try await sleep(wait)
            }
        }
        return client
    }

    private static func passesByItself(status: Int) -> Bool {
        status == 408 || status == 429 || (500..<600).contains(status)
    }

    private static let passingErrors: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost,
    ]

    /// The seconds a provider asks to wait in `Retry-After`; its other form, a date, is not read.
    private static func retryAfter(_ response: HTTPURLResponse) -> Duration? {
        guard let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap({ Double($0.trimmingCharacters(in: .whitespaces)) }),
              seconds >= 0
        else { return nil }
        return .seconds(min(seconds, 86_400))
    }

    public func complete(_ messages: [ChatMessage]) async throws -> String {
        let extra = try ExtraParameters.parse(extraParameters ?? "")
        var request = URLRequest(url: baseURL.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body = RequestBody(model: model, messages: messages, reasoning: reasoning, openRouter: Self.isOpenRouter(baseURL))
        request.httpBody = try ExtraParameters.applying(extra, to: JSONEncoder().encode(body))

        let (data, response): (Data, HTTPURLResponse)
        do {
            (data, response) = try await transport(request)
        } catch let error as URLError where error.code == .cannotConnectToHost {
            // Refused: on this Mac that means no server, which the system's message does not say.
            guard let host = baseURL.host(), Provider.loopbackHosts.contains(host.lowercased()) else { throw error }
            throw Failure.localServerNotRunning(address: host + (baseURL.port.map { ":\($0)" } ?? ""), port: baseURL.port)
        }
        guard (200..<300).contains(response.statusCode) else {
            let refused = [400, 422].contains(response.statusCode)
            // The menu's level is not named when the Extra parameters replaced it: it was not sent.
            let sentReasoning = extra[body.reasoningKey.stringValue] == nil ? reasoning : nil
            throw Failure.http(
                status: response.statusCode, message: Self.errorMessage(in: data),
                reasoning: refused ? sentReasoning : nil, hasExtraParameters: refused && !extra.isEmpty
            )
        }
        let choice = (try? JSONDecoder().decode(ResponseBody.self, from: data))?.choices.first
        guard choice?.finishReason != "length" else { throw Failure.truncated }
        guard let content = choice?.message.content,
              case let reply = Self.removingThinking(content).trimmingCharacters(in: .whitespacesAndNewlines),
              !reply.isEmpty
        else {
            throw Failure.emptyReply
        }
        return reply
    }

    /// OpenRouter takes the reasoning in its own format; every other provider as OpenAI does.
    private static func isOpenRouter(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return host == "openrouter.ai" || host.hasSuffix(".openrouter.ai")
    }

    /// Some models write their reasoning in the reply, between `<think>` tags (`<thinking>` for
    /// others), and the opening tag is sometimes missing: only what follows the last closing tag
    /// is the answer.
    private static func removingThinking(_ reply: String) -> String {
        let ends = ["</think>", "</thinking>"].compactMap { reply.range(of: $0, options: .backwards)?.upperBound }
        return ends.max().map { String(reply[$0...]) } ?? reply
    }

    /// The error message in the OpenAI format (`{"error":{"message":…}}`), otherwise the raw text,
    /// cut at 300 characters: some providers put whole JSON bodies in it, and what Settings sets,
    /// added after it, must stay readable in the notification.
    private static func errorMessage(in data: Data) -> String {
        struct ErrorBody: Decodable {
            struct Detail: Decodable { let message: String }
            let error: Detail
        }
        let message = ((try? JSONDecoder().decode(ErrorBody.self, from: data))?.error.message ?? String(decoding: data, as: UTF8.self))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return message.count > 300 ? message.prefix(300).trimmingCharacters(in: .whitespacesAndNewlines) + "…" : message
    }

    private struct RequestBody: Encodable {
        struct Reasoning: Encodable {
            let effort: Provider.ReasoningEffort
        }
        let model: String
        let messages: [ChatMessage]
        /// OpenRouter: `"reasoning": {"effort": "high"}`.
        let reasoning: Reasoning?
        /// Everyone else, as OpenAI: `"reasoning_effort": "high"`. Both are left out when `nil`.
        let reasoningEffort: Provider.ReasoningEffort?
        /// The key the reasoning level goes under for this provider.
        let reasoningKey: CodingKeys

        init(model: String, messages: [ChatMessage], reasoning: Provider.ReasoningEffort?, openRouter: Bool) {
            self.model = model
            self.messages = messages
            self.reasoning = openRouter ? reasoning.map(Reasoning.init) : nil
            reasoningEffort = openRouter ? nil : reasoning
            reasoningKey = openRouter ? .reasoning : .reasoningEffort
        }

        enum CodingKeys: String, CodingKey {
            case model, messages, reasoning
            case reasoningEffort = "reasoning_effort"
        }
    }

    private struct ResponseBody: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                let content: String?

                /// Mistral, when the model reasons, sends a list of chunks instead of the text:
                /// the answer is in the `text` chunks, the reasoning in the `thinking` ones.
                struct Chunk: Decodable {
                    let type: String
                    let text: String?
                }

                enum CodingKeys: String, CodingKey { case content }

                init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    if let text = try? container.decodeIfPresent(String.self, forKey: .content) {
                        content = text
                    } else if let chunks = try? container.decodeIfPresent([Chunk].self, forKey: .content) {
                        content = chunks.filter { $0.type == "text" }.compactMap(\.text).joined()
                    } else {
                        content = nil
                    }
                }
            }
            let message: Message
            let finishReason: String?

            enum CodingKeys: String, CodingKey {
                case message
                case finishReason = "finish_reason"
            }
        }
        let choices: [Choice]
    }
}
