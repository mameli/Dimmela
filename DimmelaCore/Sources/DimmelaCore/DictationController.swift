import Foundation
import Observation

/// What went wrong in a Dictation, for the user to see. The detail is the underlying error.
public enum DictationProblem: Equatable, Sendable {
    case microphoneUnavailable(String)
    case transcriptionFailed(String)
    case pasteFailed(String)
    /// Paste was intentionally skipped (e.g. destination app or clipboard changed); text is kept to copy.
    case pasteSkipped(reason: String, text: String)
    /// The Transcript was pasted instead of the LLM's answer.
    case postProcessingFailed(String, dictationID: UUID? = nil)
    /// Post-processing a History entry again gave no text.
    case postProcessingAgainFailed(String)
    /// The profile in use failed with the first detail; the fallback profile named answered.
    case postProcessingFellBack(failed: String, detail: String, answeredBy: String)
    /// The Vocabulary file could not be read; Dictation continued without outdated cached terms.
    case vocabularyUnreadable(String)
    /// Saving or rotating History failed; the dictated text was already delivered.
    case historySaveFailed(String)
}

/// Post-processing with Fallbacks exceeded the overall deadline.
public struct FallbackBudgetExpired: LocalizedError, Equatable, Sendable {
    public let budget: Duration
    public init(budget: Duration) { self.budget = budget }
    public var errorDescription: String? {
        let seconds = Int(budget / .seconds(1))
        return "Post-processing timed out after \(seconds) seconds."
    }
}

/// A Provider profile as Post-processing tries it: its name, and a lazy factory for its client
/// so unused Fallbacks are never initialised or read from the Keychain.
public struct NamedChatClient: Sendable {
    public let name: String
    private let build: @MainActor () -> Result<ChatClient, any Error>

    public init(name: String, client: Result<ChatClient, any Error>) {
        self.name = name
        self.build = { client }
    }

    public init(name: String, _ make: @escaping @MainActor () throws -> ChatClient) {
        self.name = name
        self.build = { Result(catching: make) }
    }

    @MainActor
    public func makeClient() -> Result<ChatClient, any Error> {
        build()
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
    /// Puts the text in the frontmost app, verifying the destination and invoking `onKeystrokeSent`
    /// once ⌘V has been posted so Esc can no longer cancel that paste.
    public var pasteWithDestination: @MainActor (_ text: String, _ expectedDestination: TargetApp?, _ onKeystrokeSent: @MainActor () -> Void) async throws -> Void
    /// Identifies the frontmost app at Dictation start; nil if unavailable.
    public var frontmostApp: @MainActor () -> TargetApp?
    public var report: @MainActor (DictationProblem) -> Void
    /// The Mode every Dictation starts with; nil for the Transcript alone.
    public var defaultMode: @MainActor () -> Mode?
    /// Optional per-app Default Mode resolver. When non-nil, overrides `defaultMode` for matching apps.
    public var resolveAppMode: (@MainActor (TargetApp?) -> (mode: Mode?, matchedRule: Bool))?
    /// Makes the Mode chosen during a Dictation the Default Mode for the next ones.
    public var setDefaultMode: @MainActor (Mode?) -> Void
    /// The enabled Modes in the user's order; the first nine get the digits 1–9.
    public var enabledModes: @MainActor () -> [Mode]
    /// The user's Vocabulary, read once per Dictation.
    public var vocabulary: @MainActor () throws -> Vocabulary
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
    /// Waits out the overall fallback deadline when multiple profiles are configured.
    public var fallbackDeadlineSleep: @Sendable (Duration) async throws -> Void
    /// Current wall clock time for recording elapsed duration.
    public var now: @MainActor () -> Date

    public init(
        startRecording: @escaping @MainActor () throws -> Void,
        stopRecording: @escaping @MainActor () async -> [Float],
        findSpeech: @escaping @MainActor ([Float]) async throws -> Range<Int>?,
        transcribe: @escaping @MainActor ([Float]) async throws -> String,
        paste: @escaping @MainActor (String) async throws -> Void,
        report: @escaping @MainActor (DictationProblem) -> Void,
        defaultMode: @escaping @MainActor () -> Mode?,
        resolveAppMode: (@MainActor (TargetApp?) -> (mode: Mode?, matchedRule: Bool))? = nil,
        setDefaultMode: @escaping @MainActor (Mode?) -> Void,
        enabledModes: @escaping @MainActor () -> [Mode],
        vocabulary: @escaping @MainActor () throws -> Vocabulary,
        history: History,
        chatClients: @escaping @MainActor () -> [NamedChatClient],
        fallbackBudget: Duration = DictationBoundaries.defaultFallbackBudget,
        recordPostProcessing: @escaping @MainActor (PostProcessingRecord) -> Void = { _ in },
        retryWaits: [Duration] = ChatClient.retryWaits,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        fallbackDeadlineSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        frontmostApp: @escaping @MainActor () -> TargetApp? = { nil },
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.init(
            startRecording: startRecording,
            stopRecording: stopRecording,
            findSpeech: findSpeech,
            transcribe: transcribe,
            pasteWithDestination: { text, _, onKeystrokeSent in
                try await paste(text)
                onKeystrokeSent()
            },
            frontmostApp: frontmostApp,
            report: report,
            defaultMode: defaultMode,
            resolveAppMode: resolveAppMode,
            setDefaultMode: setDefaultMode,
            enabledModes: enabledModes,
            vocabulary: vocabulary,
            history: history,
            chatClients: chatClients,
            fallbackBudget: fallbackBudget,
            recordPostProcessing: recordPostProcessing,
            retryWaits: retryWaits,
            sleep: sleep,
            fallbackDeadlineSleep: fallbackDeadlineSleep,
            now: now
        )
    }

    public init(
        startRecording: @escaping @MainActor () throws -> Void,
        stopRecording: @escaping @MainActor () async -> [Float],
        findSpeech: @escaping @MainActor ([Float]) async throws -> Range<Int>?,
        transcribe: @escaping @MainActor ([Float]) async throws -> String,
        pasteWithDestination: @escaping @MainActor (_ text: String, _ expectedDestination: TargetApp?, _ onKeystrokeSent: @MainActor () -> Void) async throws -> Void,
        frontmostApp: @escaping @MainActor () -> TargetApp?,
        report: @escaping @MainActor (DictationProblem) -> Void,
        defaultMode: @escaping @MainActor () -> Mode?,
        resolveAppMode: (@MainActor (TargetApp?) -> (mode: Mode?, matchedRule: Bool))? = nil,
        setDefaultMode: @escaping @MainActor (Mode?) -> Void,
        enabledModes: @escaping @MainActor () -> [Mode],
        vocabulary: @escaping @MainActor () throws -> Vocabulary,
        history: History,
        chatClients: @escaping @MainActor () -> [NamedChatClient],
        fallbackBudget: Duration = DictationBoundaries.defaultFallbackBudget,
        recordPostProcessing: @escaping @MainActor (PostProcessingRecord) -> Void = { _ in },
        retryWaits: [Duration] = ChatClient.retryWaits,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        fallbackDeadlineSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.startRecording = startRecording
        self.stopRecording = stopRecording
        self.findSpeech = findSpeech
        self.transcribe = transcribe
        self.pasteWithDestination = pasteWithDestination
        self.frontmostApp = frontmostApp
        self.report = report
        self.defaultMode = defaultMode
        self.resolveAppMode = resolveAppMode
        self.setDefaultMode = setDefaultMode
        self.enabledModes = enabledModes
        self.vocabulary = vocabulary
        self.history = history
        self.chatClients = chatClients
        self.fallbackBudget = fallbackBudget
        self.recordPostProcessing = recordPostProcessing
        self.retryWaits = retryWaits
        self.sleep = sleep
        self.fallbackDeadlineSleep = fallbackDeadlineSleep
        self.now = now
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

    public enum ProcessingStage: Equatable, Sendable {
        case transcribing
        case postProcessing(profile: String?, attempt: Int, maxAttempts: Int)
    }

    public private(set) var phase: Phase = .idle {
        didSet {
            if phase != .recording {
                level = 0
                isModeListVisible = false
                isLocked = false
                recordingStartedAt = nil
            }
            if phase != .processing {
                processingStage = nil
            }
            if phase == .idle {
                mode = nil
                modeChoices = []
                retries = 0
                fallbackProfile = nil
                pasteCommitted = false
                targetApp = nil
                usedAppModeRule = false
            }
        }
    }

    /// The microphone's loudness, 0...1, while recording; 0 otherwise.
    public private(set) var level: Float = 0

    /// The Mode of the Dictation in progress; nil for the Transcript alone.
    public private(set) var mode: Mode?

    /// True while a short-tap Lock Dictation is recording hands-free.
    public private(set) var isLocked = false

    /// Wall-clock time when the current recording started; nil when not recording.
    public private(set) var recordingStartedAt: Date?

    /// What Dimmela is doing while `phase == .processing`; nil otherwise.
    public private(set) var processingStage: ProcessingStage?

    /// How many times this Dictation's Post-processing request was sent again after a failure
    /// that passes by itself; the overlay says Dimmela is retrying.
    public private(set) var retries = 0

    /// The fallback profile this Dictation's Post-processing is trying now; nil for the profile
    /// in use.
    public private(set) var fallbackProfile: String?

    /// Human-readable status for the overlay and menu bar while processing.
    public var processingStatusText: String {
        switch processingStage {
        case .none, .transcribing:
            return "Transcribing…"
        case .postProcessing(let profile, let attempt, let maxAttempts):
            var parts: [String] = []
            if let name = mode?.name { parts.append(name) }
            if let profile { parts.append(profile) }
            if attempt > 1 {
                parts.append("Retry \(attempt)/\(maxAttempts)")
            } else if profile == nil {
                parts.append("Post-processing…")
            }
            return parts.joined(separator: " · ")
        }
    }

    /// Formats elapsed recording seconds as `MM:SS`, expanding to `H:MM:SS` at one hour and beyond.
    public static func formatElapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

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
    /// frontmost app. Once the paste keystroke has been sent, cancellation is no longer offered.
    public var capturesEscape: Bool { phase != .idle && !pasteCommitted }

    /// A release this soon after the press turns the Dictation into a Lock.
    public static let lockThreshold: TimeInterval = 0.3

    /// True once ⌘V has been posted for the current Dictation.
    public private(set) var pasteCommitted = false

    @ObservationIgnored private let boundaries: DictationBoundaries
    @ObservationIgnored private var pressedAt: TimeInterval = 0
    @ObservationIgnored private var targetApp: TargetApp?
    /// True when the current Dictation's starting Mode came from a per-app rule rather than the global Default Mode.
    @ObservationIgnored private var usedAppModeRule = false
    @ObservationIgnored private var levelMeter = LevelMeter()
    /// Monotonic identifier for the active Dictation so late events from an earlier Dictation
    /// cannot mutate a newer one's overlay/processing state.
    @ObservationIgnored private var dictationGeneration: UInt64 = 0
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
                let destination = boundaries.frontmostApp()
                try boundaries.startRecording()
                dictationGeneration &+= 1
                phase = .recording
                pressedAt = time
                recordingStartedAt = boundaries.now()
                isLocked = false
                pasteCommitted = false
                targetApp = destination
                levelMeter = LevelMeter()
                if let resolved = boundaries.resolveAppMode?(destination) {
                    mode = resolved.mode
                    usedAppModeRule = resolved.matchedRule
                } else {
                    mode = boundaries.defaultMode()
                    usedAppModeRule = false
                }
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
        if !usedAppModeRule {
            boundaries.setDefaultMode(mode)
        }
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
        if !usedAppModeRule {
            boundaries.setDefaultMode(mode)
        }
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
            dictationGeneration &+= 1
            _ = await boundaries.stopRecording()
            phase = .idle
        case .processing:
            guard !pasteCommitted else { return }
            dictationGeneration &+= 1
            processing?.cancel()
            processing = nil
            phase = .idle
        }
    }

    private func finish() async {
        let generation = dictationGeneration
        phase = .processing
        processingStage = .transcribing
        let mode = mode
        let destination = targetApp
        let task = Task { await process(with: mode, expectedDestination: destination, generation: generation) }
        processing = task
        await task.value
    }

    /// Once cancelled it leaves everything alone: a new Dictation may already be running.
    private func process(with mode: Mode?, expectedDestination: TargetApp?, generation: UInt64) async {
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
        let vocabulary = loadVocabularySnapshot()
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
        var postProcessingFailure: String?
        if let mode {
            beginPostProcessing(generation: generation)
            do {
                text = try await postProcess(transcript, with: mode, vocabulary: vocabulary, dictationID: dictationID, generation: generation)
            } catch {
                guard !Task.isCancelled else { return }
                postProcessingFailure = Self.describe(error)
            }
            guard !Task.isCancelled else { return }
        }

        // Pasted first, then kept: the History's audio takes a moment to write. Kept even if the
        // paste fails or is skipped: the text can still be copied from the menu bar or History.
        var pasteProblem: DictationProblem?
        do {
            try await boundaries.pasteWithDestination(text + " ", expectedDestination) { [weak self] in
                self?.pasteCommitted = true
            }
        } catch is CancellationError {
            return
        } catch let failure as PasteFailure {
            guard !Task.isCancelled else { return }
            switch failure {
            case .clipboardChanged, .destinationChanged:
                pasteProblem = .pasteSkipped(reason: failure.description, text: text)
            case .accessibilityMissing:
                pasteProblem = .pasteFailed(failure.description)
            }
        } catch {
            guard !Task.isCancelled else { return }
            pasteProblem = .pasteFailed(String(describing: error))
        }
        guard !Task.isCancelled else { return }

        // Release the controller before disk I/O so a new Hold or Lock can start immediately
        // even on slow storage.
        let saveDate = boundaries.now()
        end()

        do {
            if let rotationWarning = try await boundaries.history.save(
                id: dictationID, transcript: transcript, text: text, mode: mode, samples: samples, date: saveDate
            ) {
                boundaries.report(.historySaveFailed(rotationWarning))
            }
        } catch {
            boundaries.report(.historySaveFailed(Self.describe(error)))
        }

        if let postProcessingFailure {
            boundaries.report(.postProcessingFailed(postProcessingFailure, dictationID: dictationID))
        }
        if let pasteProblem {
            boundaries.report(pasteProblem)
        }
    }

    /// Post-processes a History entry's Transcript with `mode`; nil, with the problem reported,
    /// if it fails.
    public func postProcessAgain(_ entry: HistoryEntry, with mode: Mode) async -> String? {
        let vocabulary = loadVocabularySnapshot()
        do {
            return try await postProcess(entry.transcript, with: mode, vocabulary: vocabulary, dictationID: entry.id, isAgain: true)
        } catch {
            boundaries.report(.postProcessingAgainFailed(Self.describe(error)))
            return nil
        }
    }

    private func loadVocabularySnapshot() -> Vocabulary {
        do {
            return try boundaries.vocabulary()
        } catch {
            boundaries.report(.vocabularyUnreadable(Self.describe(error)))
            return Vocabulary(text: "")
        }
    }

    private func postProcess(
        _ transcript: String, with mode: Mode, vocabulary: Vocabulary, dictationID: UUID, isAgain: Bool = false, generation: UInt64 = 0
    ) async throws -> String {
        let modeInstructions = try mode.instructions()
        let instructions = [modeInstructions, vocabulary.promptBlock]
            .compactMap { $0 }.joined(separator: "\n\n")
        let routes = boundaries.chatClients()
        guard !routes.isEmpty else { throw NoProviderProfile() }

        let budget = boundaries.fallbackBudget
        let firstFailureBox = FirstFailureBox()

        if routes.count > 1, budget > .zero {
            let deadlineSleep = boundaries.fallbackDeadlineSleep
            let chainTask = Task { @MainActor in
                try await self.runPostProcessChain(
                    routes: routes, transcript: transcript, instructions: instructions,
                    mode: mode, modeInstructions: modeInstructions, dictationID: dictationID,
                    isAgain: isAgain, generation: generation, budget: budget, firstFailureBox: firstFailureBox
                )
            }
            let expired = ExpiredFlag()
            let watchdog = Task {
                do {
                    try await deadlineSleep(budget)
                    expired.markExpired()
                    chainTask.cancel()
                } catch {}
            }
            defer { watchdog.cancel() }
            return try await withTaskCancellationHandler {
                do {
                    let result = try await chainTask.value
                    watchdog.cancel()
                    return result
                } catch is CancellationError {
                    watchdog.cancel()
                    if Task.isCancelled { throw CancellationError() }
                    if expired.isExpired {
                        if let failure = firstFailureBox.first {
                            throw failure.error
                        }
                        throw FallbackBudgetExpired(budget: budget)
                    }
                    throw CancellationError()
                }
            } onCancel: {
                watchdog.cancel()
                chainTask.cancel()
            }
        }

        return try await runPostProcessChain(
            routes: routes, transcript: transcript, instructions: instructions,
            mode: mode, modeInstructions: modeInstructions, dictationID: dictationID,
            isAgain: isAgain, generation: generation, budget: budget, firstFailureBox: firstFailureBox
        )
    }

    private func runPostProcessChain(
        routes: [NamedChatClient],
        transcript: String,
        instructions: String,
        mode: Mode,
        modeInstructions: String,
        dictationID: UUID,
        isAgain: Bool,
        generation: UInt64,
        budget: Duration,
        firstFailureBox: FirstFailureBox
    ) async throws -> String {
        let start = ContinuousClock.now
        for (index, route) in routes.enumerated() {
            if Task.isCancelled { throw CancellationError() }
            if index > 0 {
                guard ContinuousClock.now - start < budget else { break }
                if !isAgain { useFallback(route.name, generation: generation) }
            }
            do {
                let client = try route.makeClient().get()
                if Task.isCancelled { throw CancellationError() }
                let text = try await send(
                    transcript, instructions: instructions, to: client, profile: route.name,
                    mode: mode, modeInstructions: modeInstructions, dictationID: dictationID,
                    isAgain: isAgain, generation: generation
                )
                if let firstFailure = firstFailureBox.first {
                    boundaries.report(.postProcessingFellBack(failed: firstFailure.name, detail: Self.describe(firstFailure.error), answeredBy: route.name))
                }
                return text
            } catch {
                if Task.isCancelled || error is CancellationError { throw error }
                firstFailureBox.recordIfNeeded(name: route.name, error: error)
            }
        }
        throw firstFailureBox.first!.error
    }

    /// One profile's attempt, Retries included, recorded in the Post-processing log.
    private func send(
        _ transcript: String, instructions: String, to client: ChatClient, profile: String,
        mode: Mode, modeInstructions: String, dictationID: UUID, isAgain: Bool, generation: UInt64
    ) async throws -> String {
        let attempts = Attempts()
        let sleep = boundaries.sleep
        let retrying = client.retrying(after: boundaries.retryWaits) { [weak self] wait in
            await attempts.add()
            if !isAgain { await self?.willRetry(generation: generation) }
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

    private func beginPostProcessing(generation: UInt64) {
        guard phase == .processing, generation == dictationGeneration else { return }
        retries = 0
        fallbackProfile = nil
        processingStage = .postProcessing(profile: nil, attempt: 1, maxAttempts: boundaries.retryWaits.count + 1)
    }

    private func useFallback(_ name: String, generation: UInt64) {
        guard phase == .processing, generation == dictationGeneration else { return }
        fallbackProfile = name
        retries = 0
        processingStage = .postProcessing(profile: name, attempt: 1, maxAttempts: boundaries.retryWaits.count + 1)
    }

    private func willRetry(generation: UInt64) {
        guard phase == .processing, generation == dictationGeneration else { return }
        retries += 1
        processingStage = .postProcessing(profile: fallbackProfile, attempt: retries + 1, maxAttempts: boundaries.retryWaits.count + 1)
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

private final class ExpiredFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isExpired: Bool { lock.withLock { value } }
    func markExpired() { lock.withLock { value = true } }
}

@MainActor
private final class FirstFailureBox {
    private(set) var first: (name: String, error: any Error)?

    func recordIfNeeded(name: String, error: any Error) {
        if first == nil { first = (name, error) }
    }
}
