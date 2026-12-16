import DimmelaCore
import Foundation
import os
import Testing

@Suite("History reliability, retention, and explicit deletion")
@MainActor
struct HistoryReliabilityAndRetentionTests {
    private let folder = TemporaryFolder()

    @Test("slow History disk write does not block starting a new Hold or Lock")
    func slowWriteDoesNotBlockNextDictation() async throws {
        let dir = folder.url.appending(path: "history", directoryHint: .isDirectory)
        let writeStarted = OSAllocatedUnfairLock(initialState: false)
        let gate = DispatchSemaphore(value: 0)
        let firstWriteDone = OSAllocatedUnfairLock(initialState: false)

        let history = History(directory: dir) { data, url in
            if url.lastPathComponent == "entry.json", !firstWriteDone.withLock({ $0 }) {
                writeStarted.withLock { $0 = true }
                gate.wait()
                firstWriteDone.withLock { $0 = true }
            }
            try data.write(to: url, options: .atomic)
        }

        var pasteCount = 0
        let controller = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { [0.1, 0.2, 0.3] },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in pasteCount == 0 ? "First" : "Second" },
            paste: { _ in pasteCount += 1 },
            report: { _ in },
            defaultMode: { nil },
            setDefaultMode: { _ in },
            enabledModes: { [] },
            vocabulary: { Vocabulary(text: "") },
            history: history,
            chatClients: { [] }
        ))

        // Start Dictation 1: it pastes, releases controller to .idle, and enters slow disk write.
        await controller.shortcutDown(at: 10)
        let dictation1 = Task { await controller.shortcutUp(at: 11) }
        while !writeStarted.withLock({ $0 }) { await Task.yield() }

        // Controller is ALREADY idle and accepts Dictation 2 while Dictation 1 is still writing!
        #expect(controller.phase == .idle)
        await controller.shortcutDown(at: 12)
        #expect(controller.phase == .recording)

        // Release the slow write gate and finish Dictation 2.
        gate.signal()
        await controller.shortcutUp(at: 13)
        await dictation1.value

        #expect(history.entries.count == 2)
        #expect(history.entries.map(\.text) == ["Second", "First"])
    }

    @Test("incomplete folder (audio written, metadata missing) does not displace good entries or crash load")
    func incompleteWriteIgnoredWithoutDestroyingData() throws {
        let dir = folder.url.appending(path: "history", directoryHint: .isDirectory)
        let history = History(directory: dir)
        try history.add(transcript: "Good entry", text: "Good entry", mode: nil, samples: [0.1, 0.2])

        // Simulate a crash between audio.wav and entry.json
        let partialFolder = dir.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: partialFolder, withIntermediateDirectories: true)
        let partialAudio = partialFolder.appending(path: "audio.wav")
        try Data("RIFF".utf8).write(to: partialAudio)

        let reloaded = History(directory: dir)
        #expect(reloaded.entries.count == 1)
        #expect(reloaded.entries.first?.text == "Good entry")
        // Recoverable partial audio is not silently destroyed on load.
        #expect(FileManager.default.fileExists(atPath: partialAudio.path(percentEncoded: false)))
    }

    @Test("save failure reports historySaveFailed without losing pasted text or publishing partial entry")
    func saveFailureReportedCleanly() async {
        let dir = folder.url.appending(path: "history", directoryHint: .isDirectory)
        let history = History(directory: dir) { _, _ in
            throw Failure()
        }
        var pasted: [String] = []
        var problems: [DictationProblem] = []
        let controller = DictationController(boundaries: DictationBoundaries(
            startRecording: {},
            stopRecording: { [0.1, 0.2] },
            findSpeech: { 0..<$0.count },
            transcribe: { _ in "Delivered text" },
            paste: { pasted.append($0) },
            report: { problems.append($0) },
            defaultMode: { nil },
            setDefaultMode: { _ in },
            enabledModes: { [] },
            vocabulary: { Vocabulary(text: "") },
            history: history,
            chatClients: { [] }
        ))

        await controller.shortcutDown(at: 10)
        await controller.shortcutUp(at: 11)

        #expect(pasted == ["Delivered text "])
        #expect(history.entries.isEmpty)
        #expect(problems.count == 1)
        if case .historySaveFailed = problems.first {
            // expected
        } else {
            Issue.record("Expected historySaveFailed, got \(String(describing: problems.first))")
        }
    }

    @Test("retention modes: off creates no data, textOnly skips audio, transitions never erase existing entries")
    func retentionModesAndTransitions() async throws {
        let dir = folder.url.appending(path: "history", directoryHint: .isDirectory)
        let history = History(directory: dir, retention: HistoryRetention(mode: .textAndAudio, limit: 10))

        // 1. Text and audio
        _ = try await history.save(transcript: "With audio", text: "With audio", mode: nil, samples: [0.1, 0.2])
        let audioEntry = try #require(history.entries.first)
        #expect(history.hasAudio(for: audioEntry))

        // 2. Switch to textOnly -> existing audio stays; new entry has no audio.
        history.retention = HistoryRetention(mode: .textOnly, limit: 10)
        #expect(history.hasAudio(for: audioEntry))
        _ = try await history.save(transcript: "Text only", text: "Text only", mode: nil, samples: [0.1, 0.2])
        let textOnlyEntry = try #require(history.entries.first)
        #expect(textOnlyEntry.text == "Text only")
        #expect(!history.hasAudio(for: textOnlyEntry))
        #expect(history.hasAudio(for: audioEntry))

        // 3. Switch to off -> existing entries remain; new dictation adds nothing.
        history.retention = HistoryRetention(mode: .off, limit: 10)
        _ = try await history.save(transcript: "Not saved", text: "Not saved", mode: nil, samples: [0.1, 0.2])
        #expect(history.entries.count == 2)
    }

    @Test("single and bulk removal delete only confirmed snapshot and preserve concurrent arrivals")
    func explicitRemovalAndConcurrentArrival() async throws {
        let dir = folder.url.appending(path: "history", directoryHint: .isDirectory)
        let history = History(directory: dir, retention: HistoryRetention(mode: .textAndAudio, limit: 10))

        let id1 = UUID()
        let id2 = UUID()
        let id3 = UUID()
        let t0 = Date(timeIntervalSince1970: 1_000)
        _ = try await history.save(id: id1, transcript: "One", text: "One", mode: nil, samples: [0.1], date: t0)
        _ = try await history.save(id: id2, transcript: "Two", text: "Two", mode: nil, samples: [0.2], date: t0.addingTimeInterval(1))

        // Single removal deletes entry + audio and survives restart.
        let entry1 = try #require(history.entries.first { $0.id == id1 })
        let audio1 = history.audioURL(of: entry1)
        #expect(FileManager.default.fileExists(atPath: audio1.path(percentEncoded: false)))
        try history.remove(id: id1)
        #expect(!FileManager.default.fileExists(atPath: audio1.path(percentEncoded: false)))
        #expect(history.entries.map(\.id) == [id2])

        // Snapshot IDs for bulk clear, then a newer Dictation (id3) arrives before confirmation.
        let confirmedSnapshot = Set(history.entries.map(\.id))
        _ = try await history.save(id: id3, transcript: "Three", text: "Three", mode: nil, samples: [0.3], date: t0.addingTimeInterval(2))

        let failures = history.remove(ids: confirmedSnapshot)
        #expect(failures.isEmpty)
        #expect(history.entries.map(\.id) == [id3])

        let reloaded = History(directory: dir)
        #expect(reloaded.entries.map(\.id) == [id3])
    }
}
