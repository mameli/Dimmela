import DimmelaCore
import Foundation
import Testing

@Suite("Per-app Default Mode rules")
@MainActor
struct AppModeRulesTests {
    private let folder = TemporaryFolder()

    private let mailApp = TargetApp(processIdentifier: 10, bundleIdentifier: "com.apple.mail", localizedName: "Mail")
    private let terminalApp = TargetApp(processIdentifier: 20, bundleIdentifier: "com.apple.Terminal", localizedName: "Terminal")
    private let notesApp = TargetApp(processIdentifier: 30, bundleIdentifier: "com.apple.Notes", localizedName: "Notes")

    @Test("matching rule chooses its Mode or Transcript-only, otherwise falls back to global Default Mode")
    func ruleResolution() {
        let clean = Mode(id: folder.write("clean.md", "Clean.").path(percentEncoded: false))
        let email = Mode(id: folder.write("email.md", "Email.").path(percentEncoded: false))

        let rules = AppModeRules(rules: [
            AppModeRule(bundleIdentifier: "com.apple.mail", appName: "Mail", modeID: email.id),
            AppModeRule(bundleIdentifier: "com.apple.Terminal", appName: "Terminal", modeID: ""),
        ])

        let mailResult = rules.resolve(for: mailApp, enabledModes: [clean, email], globalDefault: clean)
        #expect(mailResult.mode == email)
        #expect(mailResult.matchedRule)

        let terminalResult = rules.resolve(for: terminalApp, enabledModes: [clean, email], globalDefault: clean)
        #expect(terminalResult.mode == nil)
        #expect(terminalResult.matchedRule)

        let notesResult = rules.resolve(for: notesApp, enabledModes: [clean, email], globalDefault: clean)
        #expect(notesResult.mode == clean)
        #expect(!notesResult.matchedRule)

        // If the rule's Mode is disabled, falls back cleanly to globalDefault.
        let disabledResult = rules.resolve(for: mailApp, enabledModes: [clean], globalDefault: clean)
        #expect(disabledResult.mode == clean)
        #expect(!disabledResult.matchedRule)
    }

    @Test("DictationController uses per-app Mode on start and digit overrides do not mutate global Default Mode")
    func controllerPerAppMode() async {
        let clean = Mode(id: folder.write("clean.md", "Clean.").path(percentEncoded: false))
        let email = Mode(id: folder.write("email.md", "Email.").path(percentEncoded: false))
        let rules = AppModeRules(rules: [
            AppModeRule(bundleIdentifier: "com.apple.mail", appName: "Mail", modeID: email.id),
            AppModeRule(bundleIdentifier: "com.apple.Terminal", appName: "Terminal", modeID: ""),
        ])

        var currentApp: TargetApp? = mailApp
        var globalDefault: Mode? = clean
        let fake = FakeBoundaries()

        let controller = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { fake.samples },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in "Hello" },
            paste: { _ in },
            report: { _ in },
            defaultMode: { globalDefault },
            resolveAppMode: { app in rules.resolve(for: app, enabledModes: [clean, email], globalDefault: globalDefault) },
            setDefaultMode: { globalDefault = $0 },
            enabledModes: { [clean, email] },
            vocabulary: { Vocabulary(text: "") },
            history: fake.history,
            chatClients: { [NamedChatClient(name: "OpenRouter") { FakeBoundaries.client(fake.provider) }] },
            frontmostApp: { currentApp }
        ))

        // In Mail -> starts with Email. Pressing 1 switches this Dictation to Clean without changing globalDefault.
        await controller.shortcutDown(at: 10)
        #expect(controller.mode == email)
        controller.modeDigit(1)
        #expect(controller.mode == clean)
        #expect(globalDefault == clean)
        await controller.escape()

        // In Terminal -> starts with Transcript only (nil).
        currentApp = terminalApp
        await controller.shortcutDown(at: 20)
        #expect(controller.mode == nil)
        await controller.escape()

        // In Notes (no rule) -> starts with globalDefault (Clean), and pressing 2 updates globalDefault to Email.
        currentApp = notesApp
        await controller.shortcutDown(at: 30)
        #expect(controller.mode == clean)
        controller.modeDigit(2)
        #expect(controller.mode == email)
        #expect(globalDefault == email)
        await controller.escape()
    }
}
