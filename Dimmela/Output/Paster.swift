import AppKit
import ApplicationServices
import DimmelaCore

/// Puts text in the frontmost app by pasting it: the text goes on the pasteboard, ⌘V is
/// posted, then the pasteboard gets back what it held before. Posting keystrokes needs
/// Accessibility.
@MainActor
enum Paster {
    private static let vKey: CGKeyCode = 9
    /// Tells clipboard managers not to record the text, which only passes through.
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private static let coordinator = PasteCoordinator<PasteboardSnapshot>(
        environment: PasteEnvironment(
            isAccessibilityGranted: { AXIsProcessTrusted() },
            frontmostApp: { currentFrontmostApp() },
            snapshot: { snapshot(NSPasteboard.general) },
            changeCount: { NSPasteboard.general.changeCount },
            writeTransientString: { text in
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
                pasteboard.setData(Data(), forType: transient)
                return pasteboard.changeCount
            },
            restore: { saved in
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                let items = saved.makePasteboardItems()
                if !items.isEmpty { pasteboard.writeObjects(items) }
            },
            postPasteKeystroke: {
                let source = CGEventSource(stateID: .combinedSessionState)
                for keyDown in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: keyDown)
                    event?.flags = .maskCommand
                    event?.post(tap: .cghidEventTap)
                }
            }
        )
    )

    static func currentFrontmostApp() -> TargetApp? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return TargetApp(
            processIdentifier: app.processIdentifier,
            bundleIdentifier: app.bundleIdentifier,
            localizedName: app.localizedName,
            launchDate: app.launchDate
        )
    }

    static func paste(
        _ text: String,
        expectedDestination: TargetApp?,
        onKeystrokeSent: @MainActor () -> Void = {}
    ) async throws {
        try await coordinator.paste(
            text,
            expectedDestination: expectedDestination,
            onKeystrokeSent: onKeystrokeSent
        )
    }

    /// Value-type snapshot of every item on the pasteboard, in every type it offers.
    private struct PasteboardSnapshot: Sendable {
        struct Item: Sendable {
            let entries: [(typeRawValue: String, data: Data)]
        }

        let items: [Item]

        @MainActor
        func makePasteboardItems() -> [NSPasteboardItem] {
            items.map { item in
                let copy = NSPasteboardItem()
                for entry in item.entries {
                    copy.setData(entry.data, forType: NSPasteboard.PasteboardType(entry.typeRawValue))
                }
                return copy
            }
        }
    }

    private static func snapshot(_ pasteboard: NSPasteboard) -> PasteboardSnapshot {
        let items = (pasteboard.pasteboardItems ?? []).map { item in
            let entries: [(String, Data)] = item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type.rawValue, data)
            }
            return PasteboardSnapshot.Item(entries: entries)
        }
        return PasteboardSnapshot(items: items)
    }
}
