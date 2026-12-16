import AVFoundation
import DimmelaCore
import Observation
import SwiftUI

/// Plays a single History entry's WAV file and stops cleanly when switching entries, deleting,
/// or closing the History window.
@MainActor
@Observable
final class HistoryAudioPlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var playingEntryID: UUID?
    private(set) var error: String?
    @ObservationIgnored private var player: AVAudioPlayer?

    func togglePlay(for entry: HistoryEntry, url: URL) {
        if playingEntryID == entry.id {
            stop()
            return
        }
        stop()
        do {
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer.delegate = self
            guard audioPlayer.play() else {
                error = "Could not start audio playback."
                return
            }
            player = audioPlayer
            playingEntryID = entry.id
            error = nil
        } catch {
            self.error = "Audio is unavailable or could not be played: \(error.localizedDescription)"
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playingEntryID = nil
    }

    func clearError() {
        error = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.player = nil
            self.playingEntryID = nil
        }
    }
}

/// Window for inspecting saved Dictations: compare Transcript and final result, copy either,
/// play audio when present, reprocess with any enabled Mode, and delete one or all entries.
struct HistoryWindowView: View {
    static let windowID = "history"

    let model: AppModel
    @AppStorage(AppSettings.enabledModesKey) private var enabledModesRaw = ""
    @State private var selectedID: UUID?
    @State private var player = HistoryAudioPlayer()
    @State private var pendingDeleteEntry: HistoryEntry?
    @State private var pendingClearIDs: Set<UUID>?
    @State private var deleteError: String?

    private var modes: [Mode] {
        AppSettings.lines(of: enabledModesRaw).map(Mode.init(id:))
    }

    private var selectedEntry: HistoryEntry? {
        guard let selectedID else { return nil }
        return model.history.entries.first { $0.id == selectedID }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .frame(minWidth: 680, minHeight: 420)
        .onAppear {
            if selectedID == nil {
                selectedID = model.history.entries.first?.id
            }
        }
        .onChange(of: selectedID) { _, _ in
            player.stop()
            player.clearError()
        }
        .onChange(of: model.history.entries) { _, entries in
            // Preserve selection when a new Dictation arrives; if the selected entry was removed,
            // fall back to the newest remaining entry.
            if let current = selectedID, !entries.contains(where: { $0.id == current }) {
                if player.playingEntryID == current { player.stop() }
                selectedID = entries.first?.id
            } else if selectedID == nil {
                selectedID = entries.first?.id
            }
        }
        .onDisappear {
            player.stop()
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button(role: .destructive) {
                    let snapshot = Set(model.history.entries.map(\.id))
                    if !snapshot.isEmpty { pendingClearIDs = snapshot }
                } label: {
                    Label("Clear History…", systemImage: "trash")
                }
                .disabled(model.history.entries.isEmpty)
            }
        }
        .alert(
            "Delete this Dictation?",
            isPresented: Binding(
                get: { pendingDeleteEntry != nil },
                set: { if !$0 { pendingDeleteEntry = nil } }
            ),
            presenting: pendingDeleteEntry
        ) { entry in
            Button("Delete", role: .destructive) {
                pendingDeleteEntry = nil
                deleteSingle(entry)
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteEntry = nil
            }
        } message: { entry in
            let snippet = entry.text.count > 60 ? String(entry.text.prefix(60)) + "…" : entry.text
            let audioNote = model.history.hasAudio(for: entry)
                ? "Its saved audio recording will also be permanently deleted."
                : "No audio recording is stored for this entry."
            Text("\"\(snippet)\" (\(entry.date.formatted(date: .abbreviated, time: .shortened))). \(audioNote) The Post-processing log is not affected.")
        }
        .alert(
            "Clear History?",
            isPresented: Binding(
                get: { pendingClearIDs != nil },
                set: { if !$0 { pendingClearIDs = nil } }
            ),
            presenting: pendingClearIDs
        ) { ids in
            Button("Delete \(ids.count) \(ids.count == 1 ? "Entry" : "Entries")", role: .destructive) {
                pendingClearIDs = nil
                deleteBulk(ids)
            }
            Button("Cancel", role: .cancel) {
                pendingClearIDs = nil
            }
        } message: { ids in
            Text("This will permanently remove \(ids.count) saved \(ids.count == 1 ? "Dictation" : "Dictations") and any associated audio recordings. Newer Dictations arriving after this dialog opened and the Post-processing log are not affected.")
        }
    }

    private var sidebar: some View {
        Group {
            if model.history.entries.isEmpty {
                ContentUnavailableView(
                    "No History Yet",
                    systemImage: "clock",
                    description: Text("Completed Dictations appear here when History is enabled.")
                )
            } else {
                List(model.history.entries, selection: $selectedID) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(entry.date.formatted(date: .omitted, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let modeName = entry.modeName {
                                Text(modeName)
                                    .font(.caption)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(.quaternary))
                            }
                            Spacer(minLength: 0)
                            if model.history.hasAudio(for: entry) {
                                Image(systemName: "waveform")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Audio available")
                            }
                        }
                        Text(entry.text)
                            .font(.callout)
                            .lineLimit(2)
                    }
                    .padding(.vertical, 2)
                    .tag(entry.id)
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
    }

    private var detail: some View {
        Group {
            if let entry = selectedEntry {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let deleteError {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                Text(deleteError).font(.callout)
                                Spacer()
                                Button("Dismiss") { self.deleteError = nil }
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 8).fill(.orange.opacity(0.12)))
                        }

                        header(for: entry)
                        if model.history.hasAudio(for: entry) {
                            audioBar(for: entry)
                        }
                        textComparison(for: entry)
                        actionBar(for: entry)
                    }
                    .padding(20)
                }
            } else {
                ContentUnavailableView(
                    "Select a Dictation",
                    systemImage: "text.quote",
                    description: Text("Choose a Dictation from the list to inspect, copy, replay or reprocess it.")
                )
            }
        }
    }

    private func header(for entry: HistoryEntry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.date.formatted(date: .abbreviated, time: .standard))
                    .font(.headline)
                Text(entry.modeName.map { "Mode: \($0)" } ?? "Transcript only")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(role: .destructive) {
                pendingDeleteEntry = entry
            } label: {
                Label("Delete…", systemImage: "trash")
            }
        }
    }

    private func audioBar(for entry: HistoryEntry) -> some View {
        let isPlaying = player.playingEntryID == entry.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    player.togglePlay(for: entry, url: model.history.audioURL(of: entry))
                } label: {
                    Label(isPlaying ? "Stop Audio" : "Play Audio", systemImage: isPlaying ? "stop.fill" : "play.fill")
                }
                Text(isPlaying ? "Playing recording…" : "Local audio recording")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            if let error = player.error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
    }

    private func textComparison(for entry: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if entry.text != entry.transcript {
                textBox(title: "Final Result", text: entry.text) {
                    model.copy(entry.text)
                }
                textBox(title: "Transcript", text: entry.transcript) {
                    model.copy(entry.transcript)
                }
            } else {
                textBox(title: "Transcript", text: entry.transcript) {
                    model.copy(entry.text)
                }
            }
        }
    }

    private func textBox(title: String, text: String, onCopy: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Copy", action: onCopy)
            }
            Text(text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(.background))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        }
    }

    private func actionBar(for entry: HistoryEntry) -> some View {
        HStack(spacing: 10) {
            if !modes.isEmpty {
                Menu("Reprocess With…") {
                    ForEach(modes) { mode in
                        Button(mode.name) {
                            model.postProcessAgain(entry, with: mode)
                        }
                    }
                }
            }
            Spacer()
        }
    }

    private func deleteSingle(_ entry: HistoryEntry) {
        if player.playingEntryID == entry.id { player.stop() }
        do {
            try model.history.remove(id: entry.id)
            deleteError = nil
        } catch {
            deleteError = "Could not delete Dictation: \(error.localizedDescription)"
        }
    }

    private func deleteBulk(_ ids: Set<UUID>) {
        if let playing = player.playingEntryID, ids.contains(playing) { player.stop() }
        let failures = model.history.remove(ids: ids)
        if let first = failures.values.first {
            deleteError = "Could not delete \(failures.count) \(failures.count == 1 ? "entry" : "entries"): \(first.localizedDescription)"
        } else {
            deleteError = nil
        }
    }
}
