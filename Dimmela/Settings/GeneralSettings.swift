import AppKit
import DimmelaCore
import ServiceManagement
import SwiftUI

/// Icon, name and version, at the top of the welcome window and of Settings › General.
struct AppIdentity: View {
    var showsVersion = true

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        VStack(spacing: 6) {
            // From the asset catalog: the icon macOS caches for the app can be an old one (from Takku).
            Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text(verbatim: "Dimmela").font(.title2.weight(.semibold)).foregroundStyle(.primary)
            if showsVersion {
                Text("Version \(version)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Starts Dimmela when the user logs in, as a login item registered with macOS: it also appears,
/// and can be turned off, in System Settings › General › Login Items (from Takku).
struct LaunchAtLoginToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        Toggle("Open at login", isOn: Binding(
            get: { status == .enabled || status == .requiresApproval },
            // A closure, not `setEnabled` itself: Swift 6.3 crashes converting the method.
            set: { setEnabled($0) }
        ))
        // The status can change in System Settings while this window is closed.
        .onAppear { status = SMAppService.mainApp.status }
        if status == .requiresApproval {
            HStack {
                Text("Allow Dimmela in System Settings › Login Items.").foregroundStyle(.secondary)
                Spacer()
                Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        if let error {
            Text(error).foregroundStyle(.secondary)
        }
    }

    private func setEnabled(_ isEnabled: Bool) {
        do {
            if isEnabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        status = SMAppService.mainApp.status
    }
}

/// The daily look at the latest release's appcast (from Takku).
struct UpdatesToggle: View {
    let updates: UpdateChecker
    @AppStorage(AppSettings.checkForUpdatesKey) private var checkForUpdates = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle("Check for updates", isOn: $checkForUpdates)
                .onChange(of: checkForUpdates) { updates.setChecksAutomatically(checkForUpdates) }
            Text("Once a day Dimmela reads the latest version on GitHub; nothing about you or your Dictations is sent. A new version shows in the menu: Dimmela installs it and opens again.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// What Dimmela read from the Vocabulary file (how many terms, the first ones) and a menu of the
/// apps that can edit it, the system's default for Markdown first. Apps that only show text (browsers, Instruments,
/// Pages…) are left out.
struct VocabularyFileRow: View {
    @State private var vocabulary = AppSettings.vocabulary
    @State private var error: String?
    /// The apps that can edit the file, read when the row appears.
    @State private var editors = TextEditors.none

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                switch vocabulary.entries.count {
                case 0: Text("No terms yet")
                case 1: Text("1 term")
                case let count: Text("\(count) terms")
                }
                if let preview = vocabulary.preview {
                    Text(verbatim: preview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer()
            EditWithMenu(title: "Edit Vocabulary With", editors: editors, edit: edit(with:))
        }
        .onAppear {
            try? AppSettings.createVocabularyFileIfNeeded()
            editors = .markdown()
        }
        // Back from the editor: the entries may have changed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vocabulary = AppSettings.vocabulary
        }
        if let error {
            Text(error).foregroundStyle(.secondary)
        }
    }

    private func edit(with app: URL) {
        do {
            try AppSettings.createVocabularyFileIfNeeded()
            TextEditors.open(AppSettings.vocabularyFile, with: app)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct GeneralSettings: View {
    let model: AppModel
    let updates: UpdateChecker

    var body: some View {
        Form {
            Section {
                LaunchAtLoginToggle()
            } footer: {
                Text("Dimmela loads the speech model when it starts, so it is ready for the first Dictation after login.")
                    .foregroundStyle(.secondary)
            }
            HistoryRetentionSection(model: model)
            Section {
                UpdatesToggle(updates: updates)
            }
            PermissionsSection(model: model)
        }
        .formStyle(.grouped)
    }
}

/// Controls whether new Dictations are saved in History, whether audio is kept, and how many
/// Dictations to retain. Never deletes prior data silently.
private struct HistoryRetentionSection: View {
    let model: AppModel
    @State private var mode = AppSettings.historyRetention.mode
    @State private var limit = AppSettings.historyRetention.limit
    @State private var pendingLowerLimit: Int?

    var body: some View {
        Section {
            Picker("Keep History", selection: $mode) {
                ForEach(HistoryRetentionMode.allCases, id: \.self) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .onChange(of: mode) { _, newValue in
                model.applyHistoryRetention(HistoryRetention(mode: newValue, limit: limit), trimExcess: false)
            }

            if mode != .off {
                Picker("History limit", selection: Binding(
                    get: { limit },
                    set: { requested in
                        let excess = model.history.excessCount(forLimit: requested)
                        if requested < limit, excess > 0 {
                            pendingLowerLimit = requested
                        } else {
                            limit = requested
                            model.applyHistoryRetention(HistoryRetention(mode: mode, limit: requested), trimExcess: false)
                        }
                    }
                )) {
                    ForEach(HistoryRetention.allowedLimits, id: \.self) { count in
                        Text("\(count) Dictations").tag(count)
                    }
                }
            }
        } header: {
            Text("History")
        } footer: {
            Text("History stores recent Dictations locally so you can copy, replay or reprocess them. Turning History or audio off keeps existing entries untouched. This is separate from the optional text-only Post-processing log in Settings › Post-processing.")
                .foregroundStyle(.secondary)
        }
        .onAppear {
            let current = AppSettings.historyRetention
            mode = current.mode
            limit = current.limit
        }
        .alert(
            "Reduce History limit?",
            isPresented: Binding(
                get: { pendingLowerLimit != nil },
                set: { if !$0 { pendingLowerLimit = nil } }
            ),
            presenting: pendingLowerLimit
        ) { newLimit in
            let excess = model.history.excessCount(forLimit: newLimit)
            Button("Remove \(excess) Oldest", role: .destructive) {
                limit = newLimit
                pendingLowerLimit = nil
                model.applyHistoryRetention(HistoryRetention(mode: mode, limit: newLimit), trimExcess: true)
            }
            Button("Cancel", role: .cancel) {
                pendingLowerLimit = nil
            }
        } message: { newLimit in
            let excess = model.history.excessCount(forLimit: newLimit)
            Text("You currently have \(model.history.entries.count) saved Dictations. Reducing the limit to \(newLimit) will permanently remove the \(excess) oldest \(excess == 1 ? "entry" : "entries") and any associated audio. The Post-processing log is not affected.")
        }
    }
}

/// What Dimmela is allowed to do, each with the way to allow it: the first place to look when
/// fn space does nothing or no notification arrives.
private struct PermissionsSection: View {
    let model: AppModel

    var body: some View {
        Section {
            row("Microphone", systemImage: "mic.fill", isAllowed: model.microphonePermission == .authorized) {
                if model.microphonePermission == .notDetermined {
                    Button("Allow") { Task { await model.requestMicrophone() } }
                } else {
                    Button("Open System Settings") { model.openMicrophoneSettings() }
                }
            }
            row("Accessibility", systemImage: "accessibility", isAllowed: model.accessibilityGranted) {
                Button("Open System Settings") { model.openAccessibilitySettings() }
            }
            row("Notifications", systemImage: "bell.badge.fill", isAllowed: model.notificationsAllowed) {
                Button("Allow") { Task { await model.requestNotifications() } }
                Button("Open System Settings") { model.openNotificationSettings() }
            }
        } header: {
            Text("Permissions")
        } footer: {
            Text("The microphone to hear you; Accessibility to see fn space in every app and paste the text; notifications to tell you when something goes wrong.")
                .foregroundStyle(.secondary)
        }
        // Back from System Settings, where one may have just been turned on.
        .task { await model.refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshPermissions() }
        }
    }

    private func row(
        _ title: String, systemImage: String, isAllowed: Bool, @ViewBuilder allow: () -> some View
    ) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            if isAllowed {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                allow()
            }
        }
    }
}
