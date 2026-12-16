import DimmelaCore
import Foundation
import Testing

@Suite("Reprocess from failure notification")
@MainActor
struct NotificationReprocessTests {
    private let folder = TemporaryFolder()

    @Test("with A failed and B newer, resolving A targets A and its original Mode")
    func targetsOriginalDictationNotNewest() throws {
        let history = History(directory: folder.url.appending(path: "history", directoryHint: .isDirectory))
        let modeA = Mode(id: folder.write("clean.md", "Clean up.").path(percentEncoded: false))
        let modeB = Mode(id: folder.write("email.md", "Email.").path(percentEncoded: false))
        let idA = UUID()
        let idB = UUID()

        try history.add(id: idA, transcript: "Transcript A", text: "Transcript A", mode: modeA, samples: [0.1])
        try history.add(id: idB, transcript: "Transcript B", text: "Final B", mode: modeB, samples: [0.2])

        let resolved = NotificationReprocessResolver.resolve(
            dictationID: idA,
            entries: history.entries,
            enabledModes: [modeA, modeB]
        )

        guard case .ready(let entry, let mode) = resolved else {
            Issue.record("Expected ready target, got \(resolved)")
            return
        }
        #expect(entry.id == idA)
        #expect(entry.transcript == "Transcript A")
        #expect(mode == modeA)
    }

    @Test("identifier survives restart when History is reloaded from disk")
    func survivesRestart() throws {
        let dir = folder.url.appending(path: "history", directoryHint: .isDirectory)
        let modeA = Mode(id: folder.write("clean.md", "Clean up.").path(percentEncoded: false))
        let idA = UUID()

        let first = History(directory: dir)
        try first.add(id: idA, transcript: "Before restart", text: "Before restart", mode: modeA, samples: [0.1])

        let reloaded = History(directory: dir)
        let resolved = NotificationReprocessResolver.resolve(
            dictationID: idA,
            entries: reloaded.entries,
            enabledModes: [modeA]
        )

        guard case .ready(let entry, let mode) = resolved else {
            Issue.record("Expected ready target after restart, got \(resolved)")
            return
        }
        #expect(entry.id == idA)
        #expect(entry.transcript == "Before restart")
        #expect(mode == modeA)
    }

    @Test("expired entry, unavailable Mode, or missing identifier explains why and never substitutes another Dictation")
    func unavailableCases() throws {
        let history = History(directory: folder.url.appending(path: "history", directoryHint: .isDirectory))
        let modeA = Mode(id: folder.write("clean.md", "Clean up.").path(percentEncoded: false))
        let idA = UUID()
        try history.add(id: idA, transcript: "Transcript A", text: "Transcript A", mode: modeA, samples: [0.1])

        // Missing identifier
        if case .unavailable(let reason) = NotificationReprocessResolver.resolve(
            dictationID: nil,
            entries: history.entries,
            enabledModes: [modeA]
        ) {
            #expect(!reason.isEmpty)
        } else {
            Issue.record("Expected unavailable for nil dictationID")
        }

        // Expired entry
        if case .unavailable(let reason) = NotificationReprocessResolver.resolve(
            dictationID: UUID(),
            entries: history.entries,
            enabledModes: [modeA]
        ) {
            #expect(reason.contains("History"))
        } else {
            Issue.record("Expected unavailable for expired entry")
        }

        // Mode disabled / removed
        if case .unavailable(let reason) = NotificationReprocessResolver.resolve(
            dictationID: idA,
            entries: history.entries,
            enabledModes: []
        ) {
            #expect(reason.contains(modeA.name))
        } else {
            Issue.record("Expected unavailable for disabled Mode")
        }
    }
}
