import DimmelaCore
import Foundation
import Testing

@Suite("TranscriptCore integration")
struct TranscriptCoreIntegrationTests {
    @Test("Dimmela uses interactive retry schedule and 30 s agent timeout")
    func policies() {
        #expect(ChatClient.retryWaits == [.seconds(1), .seconds(3)])
        #expect(AgentCLI.Runner.timeout == .seconds(30))
        #expect(AppIdentity.dimmela.slug == "dimmela")
    }

    @Test("new profiles from AgentCLI use unified defaults and link back to their CLI", arguments: AgentCLI.allCases)
    func agentProfiles(cli: AgentCLI) {
        let profile = cli.profile()
        #expect(profile.agentCLI == cli)
        #expect(!profile.provider.isOnThisMac)
        #expect(profile.provider.model.isEmpty)
        #expect(profile.provider.reasoning == cli.defaultReasoning)
    }

    @Test("Runner.client(for:) runs with Dimmela's AppIdentity")
    func runnerUsesDimmelaIdentity() async throws {
        let fake = try FakeCLI(.claude, [.init(pattern: "-p*", script: FakeCLI.prints(#"""
            {"type":"result","is_error":false,"result":"OK","usage":{"input_tokens":5,"output_tokens":1}}
            """#))])
        let profile = AgentCLI.claude.profile()
        let reply = try await fake.runner().client(for: profile).complete([
            ChatMessage(role: .system, content: "Clean up."),
            ChatMessage(role: .user, content: "Ciao."),
        ])
        #expect(reply == "OK")
        let run = try #require(fake.calls.first)
        #expect(run.value(after: "--system-prompt") == AppIdentity.dimmela.systemPrompt)
    }

    @Test("Dimmela disables Mu internal retries so its own retry/fallback budget applies")
    func muDisablesInternalRetries() async throws {
        let fake = try FakeCLI(.mu, [.init(pattern: "--no-tools*", script: FakeCLI.prints(#"""
            {"type":"text_delta","text":"OK"}
            {"type":"done","finish_reason":"stop","model":"copilot/gpt-5.6-luna"}
            """#))])
        var profile = AgentCLI.mu.profile()
        profile.provider.model = "copilot/gpt-5.6-luna"
        let reply = try await fake.runner().client(for: profile).complete([
            ChatMessage(role: .system, content: "Clean up."),
            ChatMessage(role: .user, content: "Ciao."),
        ])
        #expect(reply == "OK")
        let run = try #require(fake.calls.first)
        #expect(run.value(after: "--retries") == "0")
        #expect(run.value(after: "--timeout") == "30")
    }
}
