import Foundation
import Observation

/// What went wrong in a Dictation, for the user to see. The detail is the underlying error.
public enum DictationProblem: Equatable, Sendable {
    case microphoneUnavailable(String)
    case transcriptionFailed(String)
    case pasteFailed(String)
    /// The Transcript was pasted instead of the LLM's answer.
    case postProcessingFailed(String)
    /// Post-processing a History entry again gave no text.
    case postProcessingAgainFailed(String)
    /// The profile in use failed with the first detail; the fallback profile named answered.
    case postProcessingFellBack(failed: String, detail: String, answeredBy: String)
}

/// A Provider profile as Post-processing tries it: its name, and its client or why there is none.
public struct NamedChatClient: Sendable {
    public let name: String
    public let client: Result<ChatClient, any Error>

    public init(name: String, client: Result<ChatClient, any Error>) {
        self.name = name
        self.client = client
    }

    public init(name: String, _ make: () throws -> ChatClient) {
        self.init(name: name, client: Result(catching: make))
    }
}

/// No Provider profile to send the Transcript to.
public struct NoProviderProfile: LocalizedError, Equatable {
    public init() {}
    public var errorDescription: String? { "No Provider profile: add one in Settings › Post-processing." }
}

/// The platform pieces a Dictation needs, injected so the controller can be driven in tests.
public struct DictationBoundaries {
    public var startRecording: @MainActor () throws -> Void
    /// Stops the microphone and returns what it heard: 16 kHz mono samples.
    public var stopRecording: @MainActor () async -> [Float]
    /// Where the voice activity detector hears speech in the samples, from the first word to the
    /// last; nil if there is none. Throws when the detector is unavailable.
    public var findSpeech: @MainActor ([Float]) async throws -> Range<Int>?
    public var transcribe: @MainActor ([Float]) async throws -> String
    /// Puts the text in the frontmost app.
    public var paste: @MainActor (String) async throws -> Void
    public var report: @MainActor (DictationProblem) -> Void
    /// The Mode every Dictation starts with; nil for the Transcript alone.
    public var defaultMode: @MainActor () -> Mode?
    /// Makes the Mode chosen during a Dictation the Default Mode for the next ones.
    public var setDefaultMode: @MainActor (Mode?) -> Void
    /// The enabled Modes in the user's order; the first nine get the digits 1–9.
    public var enabledModes: @MainActor () -> [Mode]
    /// The user's Vocabulary, read at every Dictation.
    public var vocabulary: @MainActor () -> Vocabulary
    /// The Provider profiles to try, in order: the one in use, then the fallback ones.
    public var chatClients: @MainActor () -> [NamedChatClient]
    /// Default time from the start of Post-processing within which a fallback profile may start.
    public static let defaultFallbackBudget: Duration = .seconds(20)
    /// Per-request timeout when another fallback profile follows: short enough to leave room for
    /// the fallback within `defaultFallbackBudget`.
    public static let fallbackAttemptTimeout: Duration = .seconds(15)

    /// A fallback profile is tried only if Post-processing started less than this long ago.
    public var fallbackBudget: Duration
    /// Where completed Dictations are kept.
    public var history: History
    /// Each Post-processing that reached the provider, answered or failed; not when cancelled.
    public var recordPostProcessing: @MainActor (PostProcessingRecord) -> Void
    /// The pauses before a Post-processing request that failed for a passing reason is sent again.
    public var retryWaits: [Duration]
    /// Waits out one of those pauses; throws when cancelled.
    public var sleep: @Sendable (Duration) async throws -> Void

    public init(
        startRecording: @escaping @MainActor () throws -> Void,
        stopRecording: @escaping @MainActor () async -> [Float],
        findSpeech: @escaping @MainActor ([Float]) async throws -> Range<Int>?,
        transcribe: @escaping @MainActor ([Float]) async throws -> String,
        paste: @escaping @MainActor (String) async throws -> Void,
        report: @escaping @MainActor (DictationProblem) -> Void,
        defaultMode: @escaping @MainActor () -> Mode?,
        setDefaultMode: @escaping @MainActor (Mode?) -> Void,
        enabledModes: @escaping @MainActor () -> [Mode],
        vocabulary: @escaping @MainActor () -> Vocabulary,
        history: History,
        chatClients: @escaping @MainActor () -> [NamedChatClient],
        fallbackBudget: Duration = DictationBoundaries.defaultFallbackBudget,
        recordPostProcessing: @escaping @MainActor (PostProcessingRecord) -> Void = { _ in },
        retryWaits: [Duration] = ChatClient.retryWaits,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.startRecording = startRecording
        self.stopRecording = stopRecording
        self.findSpeech = findSpeech
        self.transcribe = transcribe
        self.paste = paste
        self.report = report
        self.defaultMode = defaultMode
        self.setDefaultMode = setDefaultMode
        self.enabledModes = enabledModes
        self.vocabulary = vocabulary
        self.history = history
        self.chatClients = chatClients
        self.fallbackBudget = fallbackBudget
        self.recordPostProcessing = recordPostProcessing
        self.retryWaits = retryWaits
        self.sleep = sleep
    }
}

/// Runs Dictations from the shortcut events: from the start of recording to the text pasted
/// in the frontmost app. Times are in seconds from any fixed reference (the event timestamps).
@MainActor
@Observable
public final class DictationController {
    public enum Phase: Equatable, Sendable {
        case idle
        case recording
        case processing
    }

    public private(set) var phase: Phase = .idle {
        didSet {
            if phase != .recording { level = 0 }
            if phase != .recording { isModeListVisible = false }
            if phase == .idle {
                mode = nil
                modeChoices = []
                retries = 0
                fallbackProfile = nil
            }
        }
    }

    /// The microphone's loudness, 0...1, while recording; 0 otherwise.
    public private(set) var level: Float = 0

    /// The Mode of the Dictation in progress; nil for the Transcript alone.
    public private(set) var mode: Mode?

    /// How many times this Dictation's Post-processing request was sent again after a failure
    /// that passes by itself; the overlay says Dimmela is retrying.
    public private(set) var retries = 0

    /// The fallback profile this Dictation's Post-processing is trying now; nil for the profile
    /// in use.
    public private(set) var fallbackProfile: String?

    /// The Modes the digits 1–9 choose during this Dictation, in order.
    public private(set) var modeChoices: [Mode] = []

    /// Whether the overlay lists the Mode choices: opened and closed with `shift` while
    /// recording, closed by a digit or `Return`.
    public private(set) var isModeListVisible = false

    /// Whether the digit keys belong to Dimmela right now (they choose the Mode) instead of the
    /// frontmost app.
    public var capturesDigits: Bool { phase == .recording }

    /// Whether the arrows and `Return` belong to Dimmela right now (they move through the Mode
    /// list) instead of the frontmost app.
    public var capturesModeListKeys: Bool { isModeListVisible }

    /// Whether `Esc` belongs to Dimmela right now (it cancels the Dictation) instead of the
    /// frontmost app.
    public var capturesEscape: Bool { phase != .idle }

    /// A release this soon after the press turns the Dictation into a Lock.
    public static let lockThreshold: TimeInterval = 0.3

    @ObservationIgnored private let boundaries: DictationBoundaries
    @ObservationIgnored private var pressedAt: TimeInterval = 0
    @ObservationIgnored private var isLocked = false
    @ObservationIgnored private var levelMeter = LevelMeter()
    /// The current Dictation's processing, cancelled by `Esc`.
    @ObservationIgnored private var processing: Task<Void, Never>?

    public init(boundaries: DictationBoundaries) {
        self.boundaries = boundaries
    }

    /// Starts a Dictation, or ends a Lock. When it ends one, returns once the Dictation is over.
    public func shortcutDown(at time: TimeInterval) async {
        switch phase {
        case .idle:
            do {
                try boundaries.startRecording()
                phase = .recording
                pressedAt = time
                isLocked = false
                levelMeter = LevelMeter()
                mode = boundaries.defaultMode()
                modeChoices = Array(boundaries.enabledModes().prefix(9))
            } catch {
                boundaries.report(.microphoneUnavailable(String(describing: error)))
            }
        case .recording where isLocked:
            await finish()
        case .recording, .processing:
            return
        }
    }

    /// The loudness of a block of audio from the recorder, in dB; shown only while recording.
    public func microphoneLoudness(_ decibels: Float) {
        guard phase == .recording else { return }
        level = levelMeter.level(for: decibels)
    }

    /// Chooses this Dictation's Mode, which also becomes the Default Mode, and closes the list:
    /// 0 for none, 1–9 for the Mode at that position. A digit with no Mode is ignored.
    public func modeDigit(_ digit: Int) {
        guard phase == .recording else { return }
        if digit == 0 {
            mode = nil
        } else if modeChoices.indices.contains(digit - 1) {
            mode = modeChoices[digit - 1]
        } else {
            return
        }
        boundaries.setDefaultMode(mode)
        isModeListVisible = false
    }

    /// Opens the Mode list, or closes it if open.
    public func shiftPressed() {
        guard phase == .recording, !modeChoices.isEmpty else { return }
        isModeListVisible.toggle()
    }

    /// Moves the choice up (negative) or down the open list: Transcript first, then the Modes.
    public func moveModeSelection(by offset: Int) {
        guard isModeListVisible else { return }
        let rows: [Mode?] = [nil] + modeChoices
        let current = rows.firstIndex(of: mode) ?? 0
        mode = rows[min(max(current + offset, 0), rows.count - 1)]
        boundaries.setDefaultMode(mode)
    }

    /// Keeps the chosen Mode and closes the list.
    public func confirmModeList() {
        isModeListVisible = false
    }

    /// Ends a Hold, or turns a short tap into a Lock. Returns when the Dictation is over: its
    /// text pasted, the problem reported, or cancelled.
    public func shortcutUp(at time: TimeInterval) async {
        guard phase == .recording, !isLocked else { return }
        if time - pressedAt < Self.lockThreshold {
            isLocked = true
            return
        }
        await finish()
    }

    /// Cancels the Dictation in progress: nothing is pasted.
    public func escape() async {
        switch phase {
        case .idle:
            return
        case .recording:
            _ = await boundaries.stopRecording()
            phase = .idle
        case .processing:
            processing?.cancel()
            processing = nil
            phase = .idle
        }
    }

    private func finish() async {
        phase = .processing
        let mode = mode
        let task = Task { await process(with: mode) }
        processing = task
        await task.value
    }

    /// Once cancelled it leaves everything alone: a new Dictation may already be running.
    private func process(with mode: Mode?) async {
        let recorded = await boundaries.stopRecording()
        // Nothing at all, not even silence: the microphone did not deliver.
        guard !recorded.isEmpty else {
            guard !Task.isCancelled else { return }
            boundaries.report(.microphoneUnavailable("No audio came from the microphone."))
            return end()
        }
        // The silence before and after the speech is cut. Without a detector, all of it is kept.
        var samples = recorded
        do {
            guard let speech = try await boundaries.findSpeech(recorded) else { return end() }
            samples = Array(recorded[speech.clamped(to: recorded.indices)])
        } catch {}
        guard !Task.isCancelled else { return }
        let vocabulary = boundaries.vocabulary()
        let transcript: String
        do {
            transcript = Fillers.remove(from: vocabulary.correct(UnknownWords.remove(from: try await boundaries.transcribe(samples))))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            guard !Task.isCancelled else { return }
            boundaries.report(.transcriptionFailed(String(describing: error)))
            return end()
        }
        guard !Task.isCancelled else { return }
        guard !transcript.isEmpty else { return end() }

        // Shared by the History entry and the Post-processing log, which also gives it to the
        // Post-processing again of the same Dictation.
        let dictationID = UUID()
        var text = transcript
        if let mode {
            do {
                text = try await postProcess(transcript, with: mode, dictationID: dictationID)
            } catch {
                guard !Task.isCancelled else { return }
                boundaries.report(.postProcessingFailed(Self.describe(error)))
            }
            guard !Task.isCancelled else { return }
        }

        // Pasted first, then kept: the History's audio takes a moment to write. Kept even if the
        // paste fails: the text can still be copied from the History.
        do {
            try await boundaries.paste(text + " ")
        } catch {
            boundaries.report(.pasteFailed(String(describing: error)))
        }
        try? boundaries.history.add(id: dictationID, transcript: transcript, text: text, mode: mode, samples: samples)
        end()
    }

    /// Post-processes a History entry's Transcript with `mode`; nil, with the problem reported,
    /// if it fails.
    public func postProcessAgain(_ entry: HistoryEntry, with mode: Mode) async -> String? {
        do {
            return try await postProcess(entry.transcript, with: mode, dictationID: entry.id, isAgain: true)
        } catch {
            boundaries.report(.postProcessingAgainFailed(Self.describe(error)))
            return nil
        }
    }

    private func postProcess(
        _ transcript: String, with mode: Mode, dictationID: UUID, isAgain: Bool = false
    ) async throws -> String {
        let modeInstructions = try mode.instructions()
        let instructions = [modeInstructions, boundaries.vocabulary().promptBlock]
            .compactMap { $0 }.joined(separator: "\n\n")
        let routes = boundaries.chatClients()
        guard !routes.isEmpty else { throw NoProviderProfile() }
        let start = ContinuousClock.now
        var firstFailure: (name: String, error: any Error)?
        for (index, route) in routes.enumerated() {
            if index > 0 {
                guard ContinuousClock.now - start < boundaries.fallbackBudget else { break }
                if !isAgain { useFallback(route.name) }
            }
            do {
                let client = try route.client.get()
                let text = try await send(
                    transcript, instructions: instructions, to: client, profile: route.name,
                    mode: mode, modeInstructions: modeInstructions, dictationID: dictationID, isAgain: isAgain
                )
                if let firstFailure {
                    boundaries.report(.postProcessingFellBack(failed: firstFailure.name, detail: Self.describe(firstFailure.error), answeredBy: route.name))
                }
                return text
            } catch {
                if Task.isCancelled || error is CancellationError { throw error }
                if firstFailure == nil { firstFailure = (route.name, error) }
            }
        }
        throw firstFailure!.error
    }

    /// One profile's attempt, Retries included, recorded in the Post-processing log.
    private func send(
        _ transcript: String, instructions: String, to client: ChatClient, profile: String,
        mode: Mode, modeInstructions: String, dictationID: UUID, isAgain: Bool
    ) async throws -> String {
        let attempts = Attempts()
        let sleep = boundaries.sleep
        let retrying = client.retrying(after: boundaries.retryWaits) { [weak self] wait in
            await attempts.add()
            if !isAgain { await self?.willRetry() }
            try await sleep(wait)
        }
        let start = ContinuousClock.now
        func record(text: String?, error: String?) {
            let elapsed = (ContinuousClock.now - start).components
            boundaries.recordPostProcessing(PostProcessingRecord(
                dictationID: dictationID, mode: mode, instructions: modeInstructions, client: client, isAgain: isAgain, transcript: transcript,
                text: text, error: error, seconds: Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18, attempts: attempts.count,
                profile: profile
            ))
        }
        do {
            let text = try await retrying.complete([
                ChatMessage(role: .system, content: instructions),
                ChatMessage(role: .user, content: transcript),
            ])
            record(text: text, error: nil)
            return text
        } catch {
            if !Task.isCancelled { record(text: nil, error: Self.describe(error)) }
            throw error
        }
    }

    private func useFallback(_ name: String) {
        guard phase == .processing else { return }
        fallbackProfile = name
        retries = 0
    }

    private func willRetry() {
        guard phase == .processing else { return }
        retries += 1
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }

    private func end() {
        guard !Task.isCancelled else { return }
        processing = nil
        phase = .idle
    }
}

/// The requests one Post-processing sent, the first and those sent again.
@MainActor
private final class Attempts {
    private(set) var count = 1
    func add() { count += 1 }
}
