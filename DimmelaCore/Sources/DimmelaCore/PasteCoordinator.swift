import Foundation

/// Identifies a running application instance so Dimmela can verify the frontmost app at paste
/// time is the same instance that was frontmost when the Dictation started. A quit and relaunch
/// changes `processIdentifier` and `launchDate`.
public struct TargetApp: Equatable, Hashable, Sendable {
    public let processIdentifier: Int32
    public let bundleIdentifier: String?
    public let localizedName: String?
    public let launchDate: Date?

    public init(
        processIdentifier: Int32,
        bundleIdentifier: String? = nil,
        localizedName: String? = nil,
        launchDate: Date? = nil
    ) {
        self.processIdentifier = processIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
        self.launchDate = launchDate
    }

    public var displayName: String {
        localizedName ?? bundleIdentifier ?? "the original app"
    }
}

/// Reasons a paste did not send ⌘V.
public enum PasteFailure: Error, Equatable, LocalizedError, CustomStringConvertible, Sendable {
    case accessibilityMissing
    case clipboardChanged
    case destinationChanged(expected: TargetApp?, actual: TargetApp?)

    public var description: String {
        switch self {
        case .accessibilityMissing:
            "Dimmela needs Accessibility to paste (System Settings › Privacy & Security › Accessibility)."
        case .clipboardChanged:
            "Your clipboard changed before Dimmela pasted. Copy the result from the menu bar or History."
        case .destinationChanged(let expected, _):
            if let expected {
                "Frontmost app changed from \(expected.displayName). Copy the result from the menu bar or History."
            } else {
                "Could not verify the destination app. Copy the result from the menu bar or History."
            }
        }
    }

    public var errorDescription: String? { description }
}

/// Platform operations needed to paste text via the clipboard and restore it afterwards.
public struct PasteEnvironment<Snapshot: Sendable>: Sendable {
    public var isAccessibilityGranted: @MainActor () -> Bool
    public var frontmostApp: @MainActor () -> TargetApp?
    public var snapshot: @MainActor () -> Snapshot
    public var changeCount: @MainActor () -> Int
    /// Replaces the pasteboard contents with `text` (marked transient) and returns the new changeCount.
    public var writeTransientString: @MainActor (String) -> Int
    public var restore: @MainActor (Snapshot) -> Void
    public var postPasteKeystroke: @MainActor () -> Void
    public var sleep: @Sendable (Duration) async throws -> Void
    public var prePasteWait: Duration
    public var restoreWait: Duration

    public init(
        isAccessibilityGranted: @escaping @MainActor () -> Bool,
        frontmostApp: @escaping @MainActor () -> TargetApp?,
        snapshot: @escaping @MainActor () -> Snapshot,
        changeCount: @escaping @MainActor () -> Int,
        writeTransientString: @escaping @MainActor (String) -> Int,
        restore: @escaping @MainActor (Snapshot) -> Void,
        postPasteKeystroke: @escaping @MainActor () -> Void,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        prePasteWait: Duration = .milliseconds(60),
        restoreWait: Duration = .milliseconds(300)
    ) {
        self.isAccessibilityGranted = isAccessibilityGranted
        self.frontmostApp = frontmostApp
        self.snapshot = snapshot
        self.changeCount = changeCount
        self.writeTransientString = writeTransientString
        self.restore = restore
        self.postPasteKeystroke = postPasteKeystroke
        self.sleep = sleep
        self.prePasteWait = prePasteWait
        self.restoreWait = restoreWait
    }
}

/// Coordinates a safe clipboard-backed paste:
/// 1. Checks Accessibility and destination app before touching the clipboard.
/// 2. Snapshots the clipboard, writes transient text, waits `prePasteWait` honouring cancellation.
/// 3. Re-checks cancellation, clipboard ownership, and destination app right before sending ⌘V.
/// 4. Notifies `onKeystrokeSent` once ⌘V is posted, then restores the clipboard after `restoreWait`
///    only if nothing else modified it in the meantime.
@MainActor
public final class PasteCoordinator<Snapshot: Sendable> {
    private let env: PasteEnvironment<Snapshot>
    /// Tracks the delayed restore task so tests can await it if desired.
    public private(set) var pendingRestoreTask: Task<Void, Never>?

    public init(environment: PasteEnvironment<Snapshot>) {
        self.env = environment
    }

    public func paste(
        _ text: String,
        expectedDestination: TargetApp?,
        onKeystrokeSent: @MainActor () -> Void = {}
    ) async throws {
        try Task.checkCancellation()
        guard env.isAccessibilityGranted() else { throw PasteFailure.accessibilityMissing }

        let currentBefore = env.frontmostApp()
        guard let expected = expectedDestination, currentBefore == expected else {
            throw PasteFailure.destinationChanged(expected: expectedDestination, actual: currentBefore)
        }

        let saved = env.snapshot()
        let ours = env.writeTransientString(text)

        do {
            try await env.sleep(env.prePasteWait)
            try Task.checkCancellation()
        } catch {
            // Esc / cancellation during pre-paste wait: restore only if Dimmela still owns the clipboard.
            if env.changeCount() == ours {
                env.restore(saved)
            }
            throw CancellationError()
        }

        // If the user copied something during the pre-paste wait, keep their new clipboard and abort paste.
        guard env.changeCount() == ours else {
            throw PasteFailure.clipboardChanged
        }

        // Re-verify destination immediately before sending ⌘V.
        let currentNow = env.frontmostApp()
        guard currentNow == expected else {
            if env.changeCount() == ours {
                env.restore(saved)
            }
            throw PasteFailure.destinationChanged(expected: expected, actual: currentNow)
        }

        env.postPasteKeystroke()
        onKeystrokeSent()

        let env = self.env
        pendingRestoreTask = Task { @MainActor in
            try? await env.sleep(env.restoreWait)
            guard env.changeCount() == ours else { return }
            env.restore(saved)
        }
    }
}
