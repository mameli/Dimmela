@preconcurrency import FluidAudio
import Foundation
import Observation

private let logger = AppLog(category: "speech-model")

/// A speech model Dimmela offers, through FluidAudio.
enum SpeechModelChoice: String, CaseIterable, Identifiable, Sendable {
    enum Engine: Sendable {
        case parakeet(AsrModelVersion)
        case cohere(CohereAsrConfig.Model)
    }

    /// Cohere Transcribe 2.0 Nano (450M, INT8 encoder + FP16 decoder): detects language
    /// automatically across 14 languages and drops fillers and repetitions.
    case cohereNano = "cohere-transcribe-2.0-nano"
    /// Parakeet v3 trained further by moondream: same speed, fewer mistakes (FLEURS mean error
    /// 14.8% → 11.7%), sometimes an unrecognised word (`<unk>`, dropped).
    case ultra = "parakeet-ultra"
    /// NVIDIA Parakeet TDT v3: the default up to 0.2.2.
    case v3 = "parakeet-tdt-0.6b-v3"
    /// Parakeet v3 retrained by moondream with 2-bit weights: less than half the download. Better
    /// than v3 on the mean of FLEURS' languages (13.1% against 14.8%), worse on English, about a
    /// third slower, and macOS 15 or later. The first load compiles it for the Neural Engine: minutes.
    case redux = "parakeet-redux"

    var id: String { rawValue }

    var engine: Engine {
        switch self {
        case .cohereNano: .cohere(.transcribe2Nano)
        case .ultra: .parakeet(.ultra)
        case .v3: .parakeet(.v3)
        case .redux: .parakeet(.redux)
        }
    }

    var name: String {
        switch self {
        case .cohereNano: "Cohere Transcribe 2.0 Nano"
        case .ultra: "Parakeet Ultra"
        case .v3: "Parakeet v3"
        case .redux: "Parakeet Redux"
        }
    }

    var downloadMB: Int {
        switch self {
        case .cohereNano: 556
        case .ultra: 632
        case .v3: 490
        case .redux: 220
        }
    }

    var note: String {
        switch self {
        case .cohereNano: "Recommended: the most accurate, detects language automatically (14 languages, including Italian and English)."
        case .ultra: "Very fast and accurate across 25 European languages; a larger download."
        case .v3: "Very fast and accurate across 25 European languages."
        case .redux: "The smallest download (25 European languages). A little less accurate on English; the first time it is prepared for this Mac it takes several minutes."
        }
    }

    fileprivate static var rootFolder: URL {
        URL.applicationSupportDirectory.appending(path: "Dimmela/Models/fluidaudio", directoryHint: .isDirectory)
    }

    /// FluidAudio downloads into a folder named after the model, under the one it is given.
    var folder: URL {
        switch engine {
        case .parakeet:
            Self.rootFolder.appending(path: rawValue, directoryHint: .isDirectory)
        case .cohere(let cohereModel):
            Self.rootFolder.appending(path: cohereModel.repo.folderName, directoryHint: .isDirectory)
        }
    }

    /// Written next to the model once it is fully downloaded: a download interrupted halfway is
    /// resumed instead of being loaded.
    fileprivate static let downloadedMarker = ".dimmela-downloaded"

    var isDownloaded: Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: Self.downloadedMarker).path(percentEncoded: false))
    }

    /// The one chosen in Settings; Cohere Transcribe 2.0 Nano if none, or one no longer offered.
    static var selected: SpeechModelChoice {
        UserDefaults.standard.string(forKey: AppSettings.speechModelKey).flatMap(Self.init(rawValue:)) ?? .cohereNano
    }

    /// A Mac that never chose a model and already has the previous default (Parakeet v3)
    /// downloaded keeps it, instead of downloading another model at the next launch.
    fileprivate static func keepPreviousDefault() {
        guard UserDefaults.standard.string(forKey: AppSettings.speechModelKey) == nil,
              SpeechModelChoice.v3.isDownloaded
        else { return }
        UserDefaults.standard.set(SpeechModelChoice.v3.rawValue, forKey: AppSettings.speechModelKey)
        logger.info("No speech model chosen, Parakeet v3 is already downloaded: it stays in use")
    }
}

/// The chosen speech model on the Neural Engine through FluidAudio: downloaded once, then kept
/// loaded for as long as Dimmela runs.
@MainActor
@Observable
final class SpeechModel {
    enum State: Equatable {
        case notLoaded
        /// Whole percent of the download.
        case downloading(Int)
        /// Loading; the first time after a download macOS also compiles it for the Neural Engine.
        case preparing(firstTime: Bool)
        case ready
        case failed(String)
    }

    private enum LoadedEngine {
        case parakeet(AsrManager)
        case cohere(CoherePipeline, CoherePipeline.LoadedModels)
    }

    private(set) var state: State = .notLoaded

    @ObservationIgnored private var loadedEngine: LoadedEngine?
    @ObservationIgnored private var loading: Task<LoadedEngine, Error>?

    /// The model loaded, or being loaded.
    private(set) var choice: SpeechModelChoice

    init() {
        SpeechModelChoice.keepPreviousDefault()
        self.choice = SpeechModelChoice.selected
    }

    /// Downloads the model if needed and loads it. Later calls return at once.
    func prepare() async throws {
        _ = try await loaded()
    }

    /// Removes a model from this Mac; if it is the chosen one, the next Dictation, or `prepare()`,
    /// downloads it again.
    func delete(_ model: SpeechModelChoice? = nil) throws {
        let model = model ?? choice
        if model == choice {
            loading?.cancel()
            loading = nil
            loadedEngine = nil
            state = .notLoaded
        }
        try FileManager.default.removeItem(at: model.folder)
    }

    /// Switches to another model: the one loaded leaves memory (its files stay), the new one is
    /// downloaded if needed and loaded.
    func choose(_ model: SpeechModelChoice) {
        guard model != choice else { return }
        UserDefaults.standard.set(model.rawValue, forKey: AppSettings.speechModelKey)
        loading?.cancel()
        loading = nil
        loadedEngine = nil
        choice = model
        state = .notLoaded
        logger.info("Speech model: \(model.name)")
        Task { try? await prepare() }
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        switch try await loaded() {
        case .parakeet(let asr):
            var decoderState = TdtDecoderState.make()
            return try await asr.transcribe(samples, decoderState: &decoderState).text
        case .cohere(let pipeline, let models):
            return try await pipeline.transcribeLong(
                audio: samples,
                models: models,
                language: nil,
                transcriptMode: .clean
            ).text
        }
    }

    private func loaded() async throws -> LoadedEngine {
        if let loadedEngine { return loadedEngine }
        let model = choice
        let task = loading ?? Task { try await load(model) }
        loading = task
        do {
            let engine = try await task.value
            // Another model was chosen meanwhile: this one is not kept.
            guard model == choice else { return try await loaded() }
            self.loadedEngine = engine
            return engine
        } catch {
            guard model == choice else { return try await loaded() }
            loading = nil
            state = .failed(String(describing: error))
            throw error
        }
    }

    private func load(_ model: SpeechModelChoice) async throws -> LoadedEngine {
        let downloadedNow = !model.isDownloaded
        if downloadedNow {
            state = .downloading(0)
            try FileManager.default.createDirectory(at: SpeechModelChoice.rootFolder, withIntermediateDirectories: true)
            switch model.engine {
            case .parakeet(let version):
                _ = try await AsrModels.download(to: model.folder, version: version) { progress in
                    let percent = Int(progress.fractionCompleted * 100)
                    Task { @MainActor in self.reportDownload(percent) }
                }
            case .cohere(let cohereModel):
                try await ModelHub.download(cohereModel.repo, to: SpeechModelChoice.rootFolder) { progress in
                    // ModelHub.download reserves 0.5–1.0 for compile, which happens on load.
                    let percent = Int(min(progress.fractionCompleted * 2, 1.0) * 100)
                    Task { @MainActor in self.reportDownload(percent) }
                }
            }
            try Task.checkCancellation()
            try Data().write(to: model.folder.appending(path: SpeechModelChoice.downloadedMarker))
            logger.info("Downloaded \(model.name)")
        }
        try Task.checkCancellation()
        state = .preparing(firstTime: downloadedNow)
        let start = ContinuousClock.now
        let engine: LoadedEngine
        switch model.engine {
        case .parakeet(let version):
            let models = try await AsrModels.load(from: model.folder, version: version)
            engine = .parakeet(AsrManager(config: .default, models: models))
        case .cohere(let cohereModel):
            let models = try await CoherePipeline.loadModels(
                encoderDir: model.folder,
                decoderDir: model.folder,
                vocabDir: model.folder,
                model: cohereModel,
                wordTimestamps: false
            )
            engine = .cohere(CoherePipeline(), models)
        }
        logger.info("Loaded \(model.name) in \(ContinuousClock.now - start)")
        try Task.checkCancellation()
        state = .ready
        return engine
    }

    /// Whole percents only, and never backwards: reports arrive many times a second and not
    /// always in order.
    private func reportDownload(_ percent: Int) {
        guard case .downloading(let current) = state, percent > current else { return }
        state = .downloading(percent)
    }
}
