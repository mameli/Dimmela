import DimmelaCore
import Foundation
import Testing

@Suite("Vocabulary snapshot and caching")
@MainActor
struct VocabularySnapshotTests {
    private let folder = TemporaryFolder()

    @Test("unchanged Vocabulary file avoids recompilation across consecutive Dictations")
    func reusesCompiledSnapshotWhenUnchanged() throws {
        let file = folder.write("vocabulary.md", "- Jira = gira, ira | issue tracker\n- Claude = clod\n")
        let store = VocabularyStore(url: file)

        let v1 = try store.load()
        let v2 = try store.load()
        let v3 = try store.load()

        #expect(v1 == v2)
        #expect(v2 == v3)
        #expect(store.compileCount == 1)
        #expect(v1.correct("Open gira with clod") == "Open Jira with Claude")
    }

    @Test("edits, atomic replacement, and removal take effect on the next load")
    func picksUpEditsAtomicReplaceAndRemoval() throws {
        let file = folder.write("vocabulary.md", "- Jira = gira\n")
        let store = VocabularyStore(url: file)

        let v1 = try store.load()
        #expect(v1.correct("gira") == "Jira")
        #expect(store.compileCount == 1)

        // Atomic replacement
        try "- Linear = linia\n".write(to: file, atomically: true, encoding: .utf8)
        let v2 = try store.load()
        #expect(v2.correct("linia") == "Linear")
        #expect(v2.correct("gira") == "gira")
        #expect(store.compileCount == 2)

        // Removal
        try FileManager.default.removeItem(at: file)
        let v3 = try store.load()
        #expect(v3.entries.isEmpty)
        #expect(v3.promptBlock == nil)
    }

    @Test("unreadable file throws instead of silently returning outdated cached terms")
    func unreadableFileThrowsAndClearsCache() throws {
        let file = folder.write("vocabulary.md", "- Jira = gira\n")
        let store = VocabularyStore(url: file)
        let v1 = try store.load()
        #expect(v1.entries.count == 1)

        // Write invalid UTF-8 bytes so reading as UTF-8 fails.
        try Data([0xFF, 0xFE, 0x80]).write(to: file)
        #expect(throws: (any Error).self) {
            _ = try store.load()
        }
    }

    @Test("one Dictation uses the same Vocabulary snapshot for correction and Post-processing even if edited mid-flight")
    func singleSnapshotPerDictation() async throws {
        let vocabFile = folder.write("vocabulary.md", "- Jira = gira | issue tracker\n")
        let mode = Mode(id: folder.write("clean.md", "Clean up.").path(percentEncoded: false))
        let store = VocabularyStore(url: vocabFile)
        let fake = FakeBoundaries()
        fake.defaultMode = mode
        var loadCalls = 0

        let controller = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { fake.samples },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in
                // Edit the vocabulary file during transcription (between snapshot and Post-processing).
                try "- Linear = linia | new tracker\n".write(to: vocabFile, atomically: true, encoding: .utf8)
                return "Check gira please"
            },
            paste: { _ in },
            report: { _ in },
            defaultMode: { fake.defaultMode },
            setDefaultMode: { _ in },
            enabledModes: { [mode] },
            vocabulary: {
                loadCalls += 1
                return try store.load()
            },
            history: fake.history,
            chatClients: { [NamedChatClient(name: "OpenRouter") { FakeBoundaries.client(fake.provider) }] },
            sleep: { _ in }
        ))

        await controller.shortcutDown(at: 10)
        await controller.shortcutUp(at: 11)

        #expect(loadCalls == 1)
        let systemPrompt = fake.provider.message(0, "system") ?? ""
        let userMessage = fake.provider.message(0, "user") ?? ""
        #expect(userMessage == "Check Jira please")
        #expect(systemPrompt.contains("Jira"))
        #expect(!systemPrompt.contains("Linear"))

        // Reprocess uses the updated Vocabulary on disk.
        let entry = try #require(fake.history.entries.first)
        _ = await controller.postProcessAgain(entry, with: mode)
        let reprocessPrompt = fake.provider.message(1, "system") ?? ""
        #expect(reprocessPrompt.contains("Linear"))
        #expect(!reprocessPrompt.contains("Jira"))
    }
}
