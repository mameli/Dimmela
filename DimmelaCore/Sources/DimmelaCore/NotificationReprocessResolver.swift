import Foundation

/// Resolves which History entry and Mode a failure notification's Reprocess action should run.
public enum ReprocessTarget: Equatable, Sendable {
    case ready(HistoryEntry, Mode)
    case unavailable(String)
}

public enum NotificationReprocessResolver {
    public static func resolve(
        dictationID: UUID?,
        entries: [HistoryEntry],
        enabledModes: [Mode]
    ) -> ReprocessTarget {
        guard let dictationID else {
            return .unavailable("That notification does not identify a Dictation. Use History to reprocess it.")
        }
        guard let entry = entries.first(where: { $0.id == dictationID }) else {
            return .unavailable("That Dictation is no longer in History.")
        }
        guard let originalMode = entry.mode else {
            return .unavailable("That Dictation had no Mode to reprocess with.")
        }
        guard let liveMode = enabledModes.first(where: { $0 == originalMode }), !liveMode.isMissing else {
            return .unavailable("The Mode \"\(originalMode.name)\" is no longer available.")
        }
        return .ready(entry, liveMode)
    }
}
