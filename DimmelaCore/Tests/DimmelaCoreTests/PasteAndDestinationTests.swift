import DimmelaCore
import Foundation
import Testing

@Suite("Paste cancellation, clipboard protection, and destination identity")
@MainActor
struct PasteAndDestinationTests {
    private let notesApp = TargetApp(
        processIdentifier: 101,
        bundleIdentifier: "com.apple.Notes",
        localizedName: "Notes",
        launchDate: Date(timeIntervalSince1970: 1_000)
    )
    private let terminalApp = TargetApp(
        processIdentifier: 202,
        bundleIdentifier: "com.apple.Terminal",
        localizedName: "Terminal",
        launchDate: Date(timeIntervalSince1970: 1_100)
    )
    private let relaunchedNotesApp = TargetApp(
        processIdentifier: 303,
        bundleIdentifier: "com.apple.Notes",
        localizedName: "Notes",
        launchDate: Date(timeIntervalSince1970: 2_000)
    )

    @MainActor
    private final class FakeClipboard {
        var content = "original-rich-content"
        var changeCount = 1
        var keystrokes = 0
        var restores = 0
        var frontmost: TargetApp?
        var accessibilityGranted = true

        init(frontmost: TargetApp?) {
            self.frontmost = frontmost
        }

        func userCopies(_ text: String) {
            content = text
            changeCount += 1
        }

        func makeEnvironment(
            sleep: @escaping @Sendable (Duration) async throws -> Void
        ) -> PasteEnvironment<String> {
            PasteEnvironment(
                isAccessibilityGranted: { [unowned self] in accessibilityGranted },
                frontmostApp: { [unowned self] in frontmost },
                snapshot: { [unowned self] in content },
                changeCount: { [unowned self] in changeCount },
                writeTransientString: { [unowned self] text in
                    content = text
                    changeCount += 1
                    return changeCount
                },
                restore: { [unowned self] saved in
                    content = saved
                    changeCount += 1
                    restores += 1
                },
                postPasteKeystroke: { [unowned self] in
                    keystrokes += 1
                },
                sleep: sleep,
                prePasteWait: .milliseconds(60),
                restoreWait: .milliseconds(300)
            )
        }
    }

    @Test("normal paste posts ⌘V, invokes onKeystrokeSent, and restores original clipboard after restoreWait")
    func normalPasteAndRestore() async throws {
        let board = FakeClipboard(frontmost: notesApp)
        let coordinator = PasteCoordinator(environment: board.makeEnvironment { _ in })
        var committed = false

        try await coordinator.paste("Hello world ", expectedDestination: notesApp) {
            committed = true
        }
        await coordinator.pendingRestoreTask?.value

        #expect(board.keystrokes == 1)
        #expect(committed)
        #expect(board.restores == 1)
        #expect(board.content == "original-rich-content")
    }

    @MainActor
    private final class PrePasteGate {
        var entered = false
        private var continuation: CheckedContinuation<Void, any Error>?

        func wait() async throws {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    self.entered = true
                    self.continuation = continuation
                }
            } onCancel: {
                Task { @MainActor in
                    self.continuation?.resume(throwing: CancellationError())
                    self.continuation = nil
                }
            }
        }
    }

    @Test("Esc during pre-paste wait sends no keystroke, adds no History, and restores original clipboard if owned")
    func escapeDuringPrePasteWait() async {
        let board = FakeClipboard(frontmost: notesApp)
        let gate = PrePasteGate()

        let coordinator = PasteCoordinator(environment: board.makeEnvironment { duration in
            if duration == .milliseconds(60) {
                try await gate.wait()
            }
        })

        let fake = FakeBoundaries()
        let controller = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { fake.samples },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in "Should not paste" },
            pasteWithDestination: { text, expected, onKeystrokeSent in
                try await coordinator.paste(text, expectedDestination: expected, onKeystrokeSent: onKeystrokeSent)
            },
            frontmostApp: { [board] in board.frontmost },
            report: { _ in },
            defaultMode: { nil },
            setDefaultMode: { _ in },
            enabledModes: { [] },
            vocabulary: { Vocabulary(text: "") },
            history: fake.history,
            chatClients: { [] }
        ))

        await controller.shortcutDown(at: 10)
        let upTask = Task { await controller.shortcutUp(at: 11) }
        while !gate.entered { await Task.yield() }

        #expect(controller.capturesEscape)
        await controller.escape()
        await upTask.value

        #expect(board.keystrokes == 0)
        #expect(board.content == "original-rich-content")
        #expect(board.restores == 1)
        #expect(fake.history.entries.isEmpty)
        #expect(controller.phase == .idle)

        // A new Dictation after Esc succeeds normally.
        let fastCoordinator = PasteCoordinator(environment: board.makeEnvironment { _ in })
        let controller2 = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { fake.samples },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in "Second dictation" },
            pasteWithDestination: { text, expected, onKeystrokeSent in
                try await fastCoordinator.paste(text, expectedDestination: expected, onKeystrokeSent: onKeystrokeSent)
            },
            frontmostApp: { [board] in board.frontmost },
            report: { _ in },
            defaultMode: { nil },
            setDefaultMode: { _ in },
            enabledModes: { [] },
            vocabulary: { Vocabulary(text: "") },
            history: fake.history,
            chatClients: { [] }
        ))
        await controller2.shortcutDown(at: 20)
        await controller2.shortcutUp(at: 21)
        await fastCoordinator.pendingRestoreTask?.value

        #expect(board.keystrokes == 1)
        #expect(fake.history.entries.count == 1)
        #expect(fake.history.entries.first?.text == "Second dictation")
    }

    @Test("user copy during pre-paste wait stops paste and keeps the new clipboard")
    func clipboardChangedBeforeKeystroke() async {
        let board = FakeClipboard(frontmost: notesApp)
        let coordinator = PasteCoordinator(environment: board.makeEnvironment { duration in
            if duration == .milliseconds(60) {
                await MainActor.run { board.userCopies("user-fresh-copy") }
            }
        })

        await #expect(throws: PasteFailure.clipboardChanged) {
            try await coordinator.paste("Dictated text ", expectedDestination: notesApp)
        }
        #expect(board.keystrokes == 0)
        #expect(board.restores == 0)
        #expect(board.content == "user-fresh-copy")
    }

    @Test("user copy after keystroke survives delayed restoration")
    func clipboardChangedAfterKeystroke() async throws {
        let board = FakeClipboard(frontmost: notesApp)
        let coordinator = PasteCoordinator(environment: board.makeEnvironment { duration in
            if duration == .milliseconds(300) {
                await MainActor.run { board.userCopies("copied-after-paste") }
            }
        })

        try await coordinator.paste("Dictated text ", expectedDestination: notesApp)
        await coordinator.pendingRestoreTask?.value

        #expect(board.keystrokes == 1)
        #expect(board.restores == 0)
        #expect(board.content == "copied-after-paste")
    }

    @Test("once keystroke is sent, Esc is no longer captured for that paste")
    func escapeDisabledOnceKeystrokeSent() async {
        let board = FakeClipboard(frontmost: notesApp)
        var capturesEscapeAfterKeystroke: Bool?
        var controllerRef: DictationController?
        let coordinator = PasteCoordinator(environment: board.makeEnvironment { _ in })
        let fake = FakeBoundaries()

        let controller = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { fake.samples },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in "Committed" },
            pasteWithDestination: { text, expected, onKeystrokeSent in
                try await coordinator.paste(text, expectedDestination: expected) {
                    onKeystrokeSent()
                    capturesEscapeAfterKeystroke = controllerRef?.capturesEscape
                }
            },
            frontmostApp: { [board] in board.frontmost },
            report: { _ in },
            defaultMode: { nil },
            setDefaultMode: { _ in },
            enabledModes: { [] },
            vocabulary: { Vocabulary(text: "") },
            history: fake.history,
            chatClients: { [] }
        ))
        controllerRef = controller

        await controller.shortcutDown(at: 10)
        await controller.shortcutUp(at: 11)

        #expect(capturesEscapeAfterKeystroke == false)
    }

    @Test("switching app before paste sends no keystroke, preserves clipboard, and reports pasteSkipped")
    func destinationSwitchedDuringProcessing() async {
        let board = FakeClipboard(frontmost: notesApp)
        let coordinator = PasteCoordinator(environment: board.makeEnvironment { _ in })
        let fake = FakeBoundaries()
        var problems: [DictationProblem] = []

        let controller = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { fake.samples },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in
                board.frontmost = terminalApp
                return "Meant for Notes"
            },
            pasteWithDestination: { text, expected, onKeystrokeSent in
                try await coordinator.paste(text, expectedDestination: expected, onKeystrokeSent: onKeystrokeSent)
            },
            frontmostApp: { [board] in board.frontmost },
            report: { problems.append($0) },
            defaultMode: { nil },
            setDefaultMode: { _ in },
            enabledModes: { [] },
            vocabulary: { Vocabulary(text: "") },
            history: fake.history,
            chatClients: { [] }
        ))

        await controller.shortcutDown(at: 10)
        await controller.shortcutUp(at: 11)

        #expect(board.keystrokes == 0)
        #expect(board.content == "original-rich-content")
        #expect(fake.history.entries.first?.text == "Meant for Notes")
        #expect(problems.count == 1)
        if case .pasteSkipped(_, let text) = problems.first {
            #expect(text == "Meant for Notes")
        } else {
            Issue.record("Expected pasteSkipped problem, got \(String(describing: problems.first))")
        }
    }

    @Test("switching app during pre-paste wait restores clipboard and sends no keystroke")
    func destinationSwitchedDuringPrePasteWait() async {
        let board = FakeClipboard(frontmost: notesApp)
        let coordinator = PasteCoordinator(environment: board.makeEnvironment { duration in
            if duration == .milliseconds(60) {
                await MainActor.run { board.frontmost = terminalApp }
            }
        })

        await #expect(throws: PasteFailure.destinationChanged(expected: notesApp, actual: terminalApp)) {
            try await coordinator.paste("Too late ", expectedDestination: notesApp)
        }
        #expect(board.keystrokes == 0)
        #expect(board.restores == 1)
        #expect(board.content == "original-rich-content")
    }

    @Test("relaunched app or missing destination does not count as the original instance")
    func relaunchedOrMissingDestination() async {
        let board = FakeClipboard(frontmost: relaunchedNotesApp)
        let coordinator = PasteCoordinator(environment: board.makeEnvironment { _ in })

        await #expect(throws: PasteFailure.destinationChanged(expected: notesApp, actual: relaunchedNotesApp)) {
            try await coordinator.paste("Relaunched ", expectedDestination: notesApp)
        }
        #expect(board.keystrokes == 0)

        board.frontmost = nil
        await #expect(throws: PasteFailure.destinationChanged(expected: nil, actual: nil)) {
            try await coordinator.paste("Missing ", expectedDestination: nil)
        }
        #expect(board.keystrokes == 0)
    }
}
