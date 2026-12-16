import Foundation
import Observation

/// What Dimmela keeps in History for each new Dictation.
public enum HistoryRetentionMode: String, Codable, CaseIterable, Sendable {
    case textAndAudio
    case textOnly
    case off

    public var displayName: String {
        switch self {
        case .textAndAudio: "Text and audio"
        case .textOnly: "Text only"
        case .off: "Off"
        }
    }
}

/// Retention settings for History. Changing these never silently deletes existing entries or audio.
public struct HistoryRetention: Equatable, Codable, Sendable {
    public static let allowedLimits = [5, 10, 25, 50]
    public static let `default` = HistoryRetention(mode: .textAndAudio, limit: 5)

    public var mode: HistoryRetentionMode
    public var limit: Int

    public init(mode: HistoryRetentionMode = .textAndAudio, limit: Int = 5) {
        self.mode = mode
        self.limit = Self.allowedLimits.contains(limit) ? limit : 5
    }
}

/// A Dictation kept in the History.
public struct HistoryEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let date: Date
    public let transcript: String
    /// What was pasted: the LLM's answer, or the Transcript when there was no Post-processing.
    public let text: String
    public let modeID: String?
    /// The Mode's name when it was used, also shown after its files are gone.
    public let modeName: String?

    public init(
        id: UUID,
        date: Date,
        transcript: String,
        text: String,
        modeID: String?,
        modeName: String?
    ) {
        self.id = id
        self.date = date
        self.transcript = transcript
        self.text = text
        self.modeID = modeID
        self.modeName = modeName
    }

    public var mode: Mode? { modeID.map(Mode.init(id:)) }
}

/// Background actor that converts audio to WAV and writes History entries off the MainActor.
private actor HistoryDiskWriter {
    typealias WriteFile = @Sendable (Data, URL) throws -> Void

    private let writeFile: WriteFile

    init(writeFile: @escaping WriteFile) {
        self.writeFile = writeFile
    }

    func persist(
        entry: HistoryEntry,
        samples: [Float],
        includeAudio: Bool,
        folder: URL,
        audioFileName: String,
        entryFileName: String
    ) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if includeAudio {
            let wavData = History.wav(samples)
            try writeFile(wavData, folder.appending(path: audioFileName))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let jsonData = try encoder.encode(entry)
        // Atomic write ensures an interrupted write never leaves a partial entry.json.
        try writeFile(jsonData, folder.appending(path: entryFileName))
    }

    func removeFolders(_ folders: [URL]) -> [URL: any Error] {
        var failures: [URL: any Error] = [:]
        for folder in folders {
            do {
                if FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
                    try FileManager.default.removeItem(at: folder)
                }
            } catch {
                failures[folder] = error
            }
        }
        return failures
    }
}

/// The last Dictations, newest first, each in its own folder with optional audio: copied or
/// Post-processed again from the menu or History window. Older ones are deleted as new ones arrive.
@MainActor
@Observable
public final class History {
    public static let limit = 5

    public private(set) var entries: [HistoryEntry] = []
    public var retention: HistoryRetention

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let writer: HistoryDiskWriter
    private static let entryFile = "entry.json"
    private static let audioFile = "audio.wav"

    public init(
        directory: URL,
        retention: HistoryRetention = .default,
        writeFile: @escaping @Sendable (Data, URL) throws -> Void = { data, url in
            try data.write(to: url, options: .atomic)
        }
    ) {
        self.directory = directory
        self.retention = retention
        self.writer = HistoryDiskWriter(writeFile: writeFile)
        entries = Self.load(from: directory)
    }

    public func audioURL(of entry: HistoryEntry) -> URL {
        folder(of: entry).appending(path: Self.audioFile)
    }

    public func hasAudio(for entry: HistoryEntry) -> Bool {
        FileManager.default.fileExists(atPath: audioURL(of: entry).path(percentEncoded: false))
    }

    /// Synchronous convenience used by unit tests; writes atomically and enforces retention.
    public func add(
        id: UUID = UUID(), transcript: String, text: String, mode: Mode?, samples: [Float], date: Date = .now
    ) throws {
        guard retention.mode != .off else { return }
        let entry = HistoryEntry(
            id: id, date: date, transcript: transcript, text: text, modeID: mode?.id, modeName: mode?.name
        )
        let folder = folder(of: entry)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if retention.mode == .textAndAudio {
            try Self.wav(samples).write(to: folder.appending(path: Self.audioFile), options: .atomic)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(entry).write(to: folder.appending(path: Self.entryFile), options: .atomic)

        publish(entry)
        let overflow = overflowEntries()
        if !overflow.isEmpty {
            for old in overflow {
                try FileManager.default.removeItem(at: self.folder(of: old))
            }
            let removedIDs = Set(overflow.map(\.id))
            entries.removeAll { removedIDs.contains($0.id) }
        }
    }

    /// Saves a Dictation off the MainActor (WAV encoding and disk I/O run on a background actor),
    /// then publishes the complete entry in Dictation order and rotates older entries.
    /// Returns any non-fatal rotation error after saving.
    public func save(
        id: UUID = UUID(), transcript: String, text: String, mode: Mode?, samples: [Float], date: Date = .now
    ) async throws -> String? {
        let currentRetention = retention
        guard currentRetention.mode != .off else { return nil }

        let entry = HistoryEntry(
            id: id, date: date, transcript: transcript, text: text, modeID: mode?.id, modeName: mode?.name
        )
        let targetFolder = folder(of: entry)
        try await writer.persist(
            entry: entry,
            samples: samples,
            includeAudio: currentRetention.mode == .textAndAudio,
            folder: targetFolder,
            audioFileName: Self.audioFile,
            entryFileName: Self.entryFile
        )

        publish(entry)

        let overflow = overflowEntries()
        guard !overflow.isEmpty else { return nil }
        let foldersByID = Dictionary(uniqueKeysWithValues: overflow.map { ($0.id, folder(of: $0)) })
        let failures = await writer.removeFolders(Array(foldersByID.values))
        let removedIDs = Set(overflow.compactMap { item -> UUID? in
            guard let url = foldersByID[item.id], failures[url] == nil else { return nil }
            return item.id
        })
        entries.removeAll { removedIDs.contains($0.id) }
        if let firstError = failures.values.first {
            return "Could not remove an old History entry: \(firstError.localizedDescription)"
        }
        return nil
    }

    /// Removes a single entry and its audio from disk and memory.
    public func remove(id: UUID) throws {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let entry = entries[index]
        let target = folder(of: entry)
        if FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: target)
        }
        entries.remove(at: index)
    }

    /// Removes only the confirmed set of entry IDs (so a newer Dictation arriving while a
    /// confirmation alert is open is never touched). Returns any per-entry errors.
    @discardableResult
    public func remove(ids: Set<UUID>) -> [UUID: any Error] {
        var failures: [UUID: any Error] = [:]
        var removed: Set<UUID> = []
        for entry in entries where ids.contains(entry.id) {
            let target = folder(of: entry)
            do {
                if FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) {
                    try FileManager.default.removeItem(at: target)
                }
                removed.insert(entry.id)
            } catch {
                failures[entry.id] = error
            }
        }
        entries.removeAll { removed.contains($0.id) }
        return failures
    }

    /// Explicitly removes oldest entries exceeding `retention.limit` (only after user confirmation).
    @discardableResult
    public func trimToLimit() -> [UUID: any Error] {
        let excess = Set(entries.dropFirst(retention.limit).map(\.id))
        guard !excess.isEmpty else { return [:] }
        return remove(ids: excess)
    }

    /// Number of existing entries that would be removed if trimmed to `newLimit`.
    public func excessCount(forLimit newLimit: Int) -> Int {
        max(0, entries.count - newLimit)
    }

    private func publish(_ entry: HistoryEntry) {
        if let existing = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[existing] = entry
        } else {
            entries.append(entry)
        }
        entries.sort { $0.date > $1.date }
    }

    private func overflowEntries() -> [HistoryEntry] {
        guard entries.count > retention.limit else { return [] }
        return Array(entries.dropFirst(retention.limit))
    }

    private func folder(of entry: HistoryEntry) -> URL {
        directory.appending(path: entry.id.uuidString, directoryHint: .isDirectory)
    }

    private static func load(from directory: URL) -> [HistoryEntry] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return folders
            .compactMap { folder in
                guard let data = try? Data(contentsOf: folder.appending(path: entryFile)) else { return nil }
                return try? JSONDecoder().decode(HistoryEntry.self, from: data)
            }
            .sorted { $0.date > $1.date }
    }

    /// 16 kHz mono, 16-bit PCM: any player opens it, and it is half the size of the floats.
    nonisolated static func wav(_ samples: [Float]) -> Data {
        let sampleRate: UInt32 = 16_000
        let dataSize = UInt32(samples.count * 2)
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(36 + dataSize)
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))  // PCM
        append(UInt16(1))  // mono
        append(sampleRate)
        append(sampleRate * 2)  // bytes per second
        append(UInt16(2))  // bytes per frame
        append(UInt16(16))  // bits per sample
        data.append(contentsOf: Array("data".utf8))
        append(dataSize)
        // All the samples at once: appended one by one, a minute of audio took about 12 ms, now 2.
        let pcm = samples.map { Int16((min(max($0, -1), 1) * Float(Int16.max)).rounded()).littleEndian }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
