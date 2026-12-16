import DimmelaCore
import Foundation
import os
import Testing

@Suite("Fallback deadline and lazy fallback setup")
@MainActor
struct FallbackBudgetAndLazyTests {
    private let folder = TemporaryFolder()

    @MainActor
    private final class ControlledClock {
        private var continuation: CheckedContinuation<Void, any Error>?
        var isWaiting = false

        func wait() async throws {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    self.isWaiting = true
                    self.continuation = continuation
                }
            } onCancel: {
                Task { @MainActor in
                    self.continuation?.resume(throwing: CancellationError())
                    self.continuation = nil
                }
            }
        }

        func fire() {
            continuation?.resume()
            continuation = nil
        }
    }

    @MainActor
    private final class SlowTransport {
        private var continuation: CheckedContinuation<(Data, HTTPURLResponse), any Error>?
        var started = false
        var wasCancelled = false

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    self.started = true
                    self.continuation = continuation
                }
            } onCancel: {
                Task { @MainActor in
                    self.wasCancelled = true
                    self.continuation?.resume(throwing: CancellationError())
                    self.continuation = nil
                }
            }
        }
    }

    @Test("a slow last profile is cancelled at the 20s deadline and the Transcript is pasted once")
    func slowLastProfileCancelledAtDeadline() async {
        let mode = Mode(id: folder.write("clean.md", "Clean up.").path(percentEncoded: false))
        let clock = ControlledClock()
        let slowFallback = SlowTransport()
        let primary = StubTransport()
        primary.status = 401
        let fake = FakeBoundaries()
        fake.defaultMode = mode

        var pasted: [String] = []
        var problems: [DictationProblem] = []
        let controller = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { fake.samples },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in "Original transcript" },
            paste: { pasted.append($0) },
            report: { problems.append($0) },
            defaultMode: { fake.defaultMode },
            setDefaultMode: { _ in },
            enabledModes: { [mode] },
            vocabulary: { Vocabulary(text: "") },
            history: fake.history,
            chatClients: {
                [
                    NamedChatClient(name: "Primary") { FakeBoundaries.client(primary) },
                    NamedChatClient(name: "SlowFallback") {
                        ChatClient(
                            baseURL: URL(string: "https://example.com/v1")!,
                            apiKey: "k",
                            model: "m",
                            transport: { request in try await slowFallback.send(request) }
                        )
                    },
                ]
            },
            fallbackBudget: .seconds(20),
            sleep: { _ in },
            fallbackDeadlineSleep: { _ in try await clock.wait() }
        ))

        await controller.shortcutDown(at: 10)
        let up = Task { await controller.shortcutUp(at: 11) }
        while !slowFallback.started || !clock.isWaiting { await Task.yield() }

        clock.fire()
        await up.value

        #expect(slowFallback.wasCancelled)
        #expect(pasted == ["Original transcript "])
        #expect(problems.count == 1)
    }

    @Test("a single profile is not cut off by the 20s fallback deadline")
    func singleProfileIgnoresFallbackDeadline() async {
        let mode = Mode(id: folder.write("clean.md", "Clean up.").path(percentEncoded: false))
        let primary = StubTransport()
        primary.reply = "Single profile answer"
        let fake = FakeBoundaries()
        fake.defaultMode = mode
        let deadlineCalled = OSAllocatedUnfairLock(initialState: false)
        var pasted: [String] = []
        var problems: [DictationProblem] = []

        let controller = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { fake.samples },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in "Original transcript" },
            paste: { pasted.append($0) },
            report: { problems.append($0) },
            defaultMode: { fake.defaultMode },
            setDefaultMode: { _ in },
            enabledModes: { [mode] },
            vocabulary: { Vocabulary(text: "") },
            history: fake.history,
            chatClients: { [NamedChatClient(name: "OnlyOne") { FakeBoundaries.client(primary) }] },
            fallbackBudget: .seconds(20),
            fallbackDeadlineSleep: { _ in
                deadlineCalled.withLock { $0 = true }
            }
        ))

        await controller.shortcutDown(at: 10)
        await controller.shortcutUp(at: 11)

        #expect(!deadlineCalled.withLock { $0 })
        #expect(pasted == ["Single profile answer "])
        #expect(problems.isEmpty)
    }

    @Test("Esc during a slow fallback cancels without pasting")
    func escapeDuringSlowFallback() async {
        let mode = Mode(id: folder.write("clean.md", "Clean up.").path(percentEncoded: false))
        let clock = ControlledClock()
        let slowPrimary = SlowTransport()
        let unusedFallback = StubTransport()
        let fake = FakeBoundaries()
        fake.defaultMode = mode
        var fallbackSetupCount = 0
        var pasted: [String] = []
        var problems: [DictationProblem] = []

        let controller = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { fake.samples },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in "Original transcript" },
            paste: { pasted.append($0) },
            report: { problems.append($0) },
            defaultMode: { fake.defaultMode },
            setDefaultMode: { _ in },
            enabledModes: { [mode] },
            vocabulary: { Vocabulary(text: "") },
            history: fake.history,
            chatClients: {
                [
                    NamedChatClient(name: "Primary") {
                        ChatClient(
                            baseURL: URL(string: "https://example.com/v1")!,
                            apiKey: "k",
                            model: "m",
                            transport: { request in try await slowPrimary.send(request) }
                        )
                    },
                    NamedChatClient(name: "Fallback") {
                        fallbackSetupCount += 1
                        return FakeBoundaries.client(unusedFallback)
                    },
                ]
            },
            fallbackBudget: .seconds(20),
            fallbackDeadlineSleep: { _ in try await clock.wait() }
        ))

        await controller.shortcutDown(at: 10)
        let up = Task { await controller.shortcutUp(at: 11) }
        while !slowPrimary.started { await Task.yield() }

        await controller.escape()
        await up.value

        #expect(slowPrimary.wasCancelled)
        #expect(fallbackSetupCount == 0)
        #expect(pasted.isEmpty)
        #expect(problems.isEmpty)
    }

    @Test("lazy fallback setup: first success never builds later profiles, Retry reuses client, failure builds only next")
    func lazyFallbackSetupCounts() async {
        let mode = Mode(id: folder.write("clean.md", "Clean up.").path(percentEncoded: false))
        let fake = FakeBoundaries()
        fake.defaultMode = mode

        // Case 1: First succeeds after a Retry -> primary built once, fallbacks built 0 times.
        let primary = StubTransport()
        primary.statuses = [503]
        primary.reply = "Retried primary"
        let fb1 = StubTransport()
        let fb2 = StubTransport()
        var setupOrder: [String] = []
        var pasted: [String] = []
        var problems: [DictationProblem] = []

        let controller = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { fake.samples },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in "Hello" },
            paste: { pasted.append($0) },
            report: { problems.append($0) },
            defaultMode: { fake.defaultMode },
            setDefaultMode: { _ in },
            enabledModes: { [mode] },
            vocabulary: { Vocabulary(text: "") },
            history: fake.history,
            chatClients: {
                [
                    NamedChatClient(name: "Primary") {
                        setupOrder.append("Primary")
                        return FakeBoundaries.client(primary)
                    },
                    NamedChatClient(name: "Fallback1") {
                        setupOrder.append("Fallback1")
                        return FakeBoundaries.client(fb1)
                    },
                    NamedChatClient(name: "Fallback2") {
                        setupOrder.append("Fallback2")
                        return FakeBoundaries.client(fb2)
                    },
                ]
            },
            sleep: { _ in }
        ))

        await controller.shortcutDown(at: 10)
        await controller.shortcutUp(at: 11)

        #expect(setupOrder == ["Primary"])
        #expect(primary.requests.count == 2)
        #expect(pasted == ["Retried primary "])

        // Case 2: Primary setup fails -> Fallback1 is built and answers -> Fallback2 is never built.
        setupOrder = []
        fb1.reply = "From Fallback1"
        let controller2 = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { fake.samples },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in "Hello" },
            paste: { pasted.append($0) },
            report: { problems.append($0) },
            defaultMode: { fake.defaultMode },
            setDefaultMode: { _ in },
            enabledModes: { [mode] },
            vocabulary: { Vocabulary(text: "") },
            history: fake.history,
            chatClients: {
                [
                    NamedChatClient(name: "Primary") {
                        setupOrder.append("Primary")
                        throw Failure()
                    },
                    NamedChatClient(name: "Fallback1") {
                        setupOrder.append("Fallback1")
                        return FakeBoundaries.client(fb1)
                    },
                    NamedChatClient(name: "Fallback2") {
                        setupOrder.append("Fallback2")
                        return FakeBoundaries.client(fb2)
                    },
                ]
            },
            sleep: { _ in }
        ))

        await controller2.shortcutDown(at: 20)
        await controller2.shortcutUp(at: 21)

        #expect(setupOrder == ["Primary", "Fallback1"])
        #expect(pasted.last == "From Fallback1 ")
    }
}
