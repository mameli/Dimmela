import AppKit
import DimmelaCore
import SwiftUI
import UniformTypeIdentifiers

/// The Settings tabs. Stored, so other windows can open Settings on one of them.
enum SettingsTab: String {
    case general, transcription, postProcessing, modes, about

    static let key = "settingsTab"

    /// The next time Settings opens, or now if it is open.
    @MainActor static func select(_ tab: SettingsTab) {
        UserDefaults.standard.set(tab.rawValue, forKey: key)
    }
}

struct SettingsView: View {
    let model: AppModel
    @AppStorage(SettingsTab.key) private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: .general) { GeneralSettings(model: model, updates: model.updates) }
            Tab("Transcription", systemImage: "waveform", value: .transcription) { TranscriptionSettings(model: model.speechModel) }
            Tab("Post-processing", systemImage: "sparkles", value: .postProcessing) { PostProcessingSettings() }
            Tab("Modes", systemImage: "list.number", value: .modes) { ModeSettings() }
            Tab("About", systemImage: "info.circle", value: .about) { AboutSettings(updates: model.updates) }
        }
        .frame(minWidth: 580, idealWidth: 640, minHeight: 480, idealHeight: 540)
    }
}

private struct TranscriptionSettings: View {
    let model: SpeechModel
    @State private var error: String?
    /// Changes when a model is deleted, so the rows read the disk again.
    @State private var deletions = 0
    @State private var pendingDeleteChoice: SpeechModelChoice?

    private var otherDownloadedModels: [SpeechModelChoice] {
        SpeechModelChoice.allCases.filter { $0 != model.choice && $0.isDownloaded }
    }

    var body: some View {
        Form {
            Section {
                Picker("Model", selection: Binding(get: { model.choice }, set: { model.choose($0) })) {
                    ForEach(SpeechModelChoice.allCases) { choice in
                        Text("\(choice.name) (\(choice.downloadMB) MB)").tag(choice)
                    }
                }
                Text(model.choice.note).font(.caption).foregroundStyle(.secondary)
                SpeechModelStatus(model: model)

                if model.state == .ready || model.choice.isDownloaded || !otherDownloadedModels.isEmpty {
                    HStack {
                        Menu("Manage Storage…") {
                            if model.state == .ready || model.choice.isDownloaded {
                                Button("Re-download \(model.choice.name)") {
                                    redownloadCurrentModel()
                                }
                                Button("Delete \(model.choice.name)…", role: .destructive) {
                                    pendingDeleteChoice = model.choice
                                }
                            }
                            if !otherDownloadedModels.isEmpty {
                                Divider()
                                ForEach(otherDownloadedModels) { other in
                                    Button("Delete \(other.name) (\(other.downloadMB) MB)…", role: .destructive) {
                                        pendingDeleteChoice = other
                                    }
                                }
                            }
                        }
                        .fixedSize()
                        Spacer()
                    }
                    .id(deletions)
                }

                if let error {
                    Text(error).foregroundStyle(.red).font(.caption).textSelection(.enabled)
                }
            } header: {
                Text("Speech model")
            } footer: {
                Text("Speech recognition runs locally on this Mac — your audio never leaves your Mac. Each model is downloaded once from Hugging Face and only the chosen model stays in memory. If you use a Mode with a remote Provider, optional Post-processing sends the Transcript and Vocabulary to that Provider.")
                    .foregroundStyle(.secondary)
            }

            Section {
                VocabularyFileRow()
            } header: {
                Text("Vocabulary")
            } footer: {
                Text("In ~/.dimmela/vocabulary.md, one per line: `- Jira = gira, ira | the issue tracker at work`. The variants are fixed in the Transcript; Post-processing gets the terms too. Dimmela reads the file at every Dictation.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .alert(
            "Delete \(pendingDeleteChoice?.name ?? "Model")?",
            isPresented: Binding(
                get: { pendingDeleteChoice != nil },
                set: { if !$0 { pendingDeleteChoice = nil } }
            ),
            presenting: pendingDeleteChoice
        ) { choice in
            Button("Delete", role: .destructive) {
                pendingDeleteChoice = nil
                do {
                    if choice == model.choice {
                        try model.delete()
                    } else {
                        try model.delete(choice)
                    }
                    error = nil
                    deletions += 1
                } catch {
                    self.error = error.localizedDescription
                }
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteChoice = nil
            }
        } message: { choice in
            if choice == model.choice {
                Text("Removes the downloaded files for \(choice.name) (\(choice.downloadMB) MB). It will download again when you next prepare or dictate with this model.")
            } else {
                Text("Removes the downloaded files for \(choice.name) (\(choice.downloadMB) MB). It will download again only if you switch back to it.")
            }
        }
    }

    private func redownloadCurrentModel() {
        do {
            try model.delete()
            error = nil
            deletions += 1
            Task { try? await model.prepare() }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct ModeSettings: View {
    @AppStorage(AppSettings.modeSourcesKey) private var sources = ""
    @AppStorage(AppSettings.enabledModesKey) private var enabled = ""
    @AppStorage(AppSettings.defaultModeKey) private var defaultModeID = ""
    @AppStorage(AppSettings.appModeRulesKey) private var appRules = AppModeRules()
    /// Read again when the window appears, so new files in a source show up.
    @State private var available: [Mode] = []
    /// Read when the tab appears: apps come and go.
    @State private var editors = TextEditors.none
    @State private var pendingDeletion: Mode?
    @State private var trashError: String?

    private var sourceList: [String] { AppSettings.lines(of: sources) }
    private var enabledModes: [Mode] { AppSettings.lines(of: enabled).map(Mode.init(id:)) }

    var body: some View {
        Form {
            Section {
                Picker("Default Mode", selection: $defaultModeID) {
                    Text("None (Transcript only)").tag("")
                    ForEach(enabledModes) { Text($0.name).tag($0.id) }
                }
            }
            AppModeRulesSection(appRules: $appRules, enabledModes: enabledModes, globalDefaultID: defaultModeID)
            Section {
                if enabledModes.isEmpty {
                    Text("No Modes enabled yet. Enable one from Available below.")
                        .foregroundStyle(.secondary)
                } else {
                    List {
                        ForEach(Array(enabledModes.enumerated()), id: \.element.id) { index, mode in
                            ModeRow(
                                mode: mode,
                                isEnabled: true,
                                position: index + 1,
                                editors: editors,
                                trash: { pendingDeletion = mode }
                            ) { toggle(mode) }
                        }
                        .onMove(perform: move)
                    }
                    .frame(minHeight: 80)
                }
            } header: {
                Text("Enabled Modes")
            } footer: {
                Text("Press 1–9 during a Dictation to pick a Mode, or 0 for the Transcript alone. Modes beyond the 9th stay enabled for the menu and History without a digit shortcut. Drag to reorder.")
                    .foregroundStyle(.secondary)
            }
            Section("Available") {
                let others = available.filter { !enabledModes.contains($0) }
                if others.isEmpty {
                    Text(sourceList.isEmpty ? "Add a folder of prompt files or skills." : "Nothing else in the Mode sources.")
                        .foregroundStyle(.secondary)
                }
                ForEach(others) { mode in
                    ModeRow(
                        mode: mode,
                        isEnabled: false,
                        position: nil,
                        editors: editors,
                        trash: { pendingDeletion = mode }
                    ) { toggle(mode) }
                }
            }
            Section {
                ForEach(sourceList, id: \.self) { path in
                    HStack {
                        Text(path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Remove", role: .destructive) { removeSource(path) }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add Folder…", action: addSource)
            } header: {
                Text("Mode sources")
            } footer: {
                Text("Folders of prompt files (Markdown) or skills (folders with a SKILL.md). Built-in Modes live in ~/.dimmela/modes.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            editors = .markdown()
            reload()
        }
        .onChange(of: sources) { reload() }
        // Back from the editor or Finder, where Modes can be added or renamed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .alert(
            pendingDeletion?.isSkill == true
                ? "Move Skill Folder \"\(pendingDeletion?.name ?? "")\" to the Trash?"
                : "Move Prompt File \"\(pendingDeletion?.name ?? "")\" to the Trash?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion
        ) { mode in
            Button(mode.isSkill ? "Move Skill Folder to Trash" : "Move Prompt File to Trash", role: .destructive) {
                pendingDeletion = nil
                moveToTrash(mode)
            }
            Button("Cancel", role: .cancel) {
                pendingDeletion = nil
            }
        } message: { mode in
            let path = mode.url.path(percentEncoded: false)
            if mode.isSkill {
                Text("This moves the entire skill folder at \(path) — including SKILL.md and all files, scripts, and references inside it — to the Trash. You can put it back from the Trash.")
            } else {
                Text("This moves the prompt file at \(path) to the Trash, where you can put it back.")
            }
        }
        .alert("The Mode could not be moved to the Trash", isPresented: Binding(get: { trashError != nil }, set: { if !$0 { trashError = nil } })) {
        } message: {
            Text(trashError ?? "")
        }
    }

    /// The file, or the skill's folder, goes to the Trash; the Mode stops being enabled.
    private func moveToTrash(_ mode: Mode) {
        do {
            try FileManager.default.trashItem(at: mode.url, resultingItemURL: nil)
        } catch {
            trashError = error.localizedDescription
            return
        }
        AppSettings.enabledModes = enabledModes.filter { $0 != mode }
        if defaultModeID == mode.id { defaultModeID = "" }
        reload()
    }

    private func reload() {
        available = AppSettings.availableModes
    }

    private func addSource() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.standardizedFileURL.path(percentEncoded: false)
        guard !sourceList.contains(path) else { return }
        AppSettings.modeSources = sourceList + [path]
    }

    private func removeSource(_ path: String) {
        AppSettings.modeSources = sourceList.filter { $0 != path }
    }

    private func toggle(_ mode: Mode) {
        if enabledModes.contains(mode) {
            AppSettings.enabledModes = enabledModes.filter { $0 != mode }
            if defaultModeID == mode.id { defaultModeID = "" }
        } else {
            AppSettings.enabledModes = enabledModes + [mode]
        }
    }

    private func move(from offsets: IndexSet, to destination: Int) {
        var modes = enabledModes
        modes.move(fromOffsets: offsets, toOffset: destination)
        AppSettings.enabledModes = modes
    }
}

private struct ModeRow: View {
    let mode: Mode
    let isEnabled: Bool
    let position: Int?
    let editors: TextEditors
    let trash: () -> Void
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let position {
                digitBadge(for: position)
            }
            Toggle(isOn: Binding(get: { isEnabled }, set: { _ in toggle() })) {
                VStack(alignment: .leading) {
                    HStack {
                        Text(mode.name)
                        if mode.isMissing {
                            Text("Missing").font(.caption).foregroundStyle(.red)
                        }
                    }
                    Text(mode.isMissing
                        ? "Not found at \(mode.id): the Transcript is pasted instead."
                        : "\(mode.isSkill ? "Skill" : "Prompt file") in \(mode.url.deletingLastPathComponent().lastPathComponent)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            Spacer()
            if !mode.isMissing {
                MoreMenu {
                    EditWithMenu(title: "Edit With", editors: editors) { app in
                        TextEditors.open(mode.editableFile, with: app)
                    }
                    if isEnabled {
                        Button("Disable Mode", action: toggle)
                    }
                    Divider()
                    Button(mode.isSkill ? "Move Skill Folder to Trash…" : "Move Prompt File to Trash…", role: .destructive, action: trash)
                }
            } else if isEnabled {
                Button("Disable Mode", action: toggle)
                    .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder
    private func digitBadge(for position: Int) -> some View {
        if position <= 9 {
            Text(verbatim: "\(position)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary))
                .accessibilityLabel("Mode digit \(position)")
        } else {
            Text("—")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .help("Enabled, but only the first 9 Modes have a digit shortcut.")
                .accessibilityLabel("Enabled, no Mode digit assigned")
        }
    }
}

/// Per-application Default Mode rules in Settings › Modes.
private struct AppModeRulesSection: View {
    @Binding var appRules: AppModeRules
    let enabledModes: [Mode]
    let globalDefaultID: String

    private var runningApps: [(bundleID: String, name: String)] {
        let configured = Set(appRules.rules.map { $0.bundleIdentifier.lowercased() })
        let selfID = Bundle.main.bundleIdentifier?.lowercased()
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (String, String)? in
                guard let id = app.bundleIdentifier, !id.isEmpty else { return nil }
                let key = id.lowercased()
                guard key != selfID, !configured.contains(key), seen.insert(key).inserted else { return nil }
                return (id, app.localizedName ?? id)
            }
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    var body: some View {
        Section {
            if appRules.rules.isEmpty {
                Text("No per-app defaults yet. Every app uses the Default Mode above.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach($appRules.rules) { $rule in
                    HStack(spacing: 10) {
                        appIcon(for: rule.bundleIdentifier)
                            .resizable()
                            .frame(width: 20, height: 20)
                            .accessibilityHidden(true)
                        Text(rule.appName)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                        Picker("Mode for \(rule.appName)", selection: $rule.modeID) {
                            Text("Transcript only").tag("")
                            ForEach(enabledModes) { mode in
                                Text(mode.name).tag(mode.id)
                            }
                            if !rule.modeID.isEmpty, !enabledModes.contains(where: { $0.id == rule.modeID }) {
                                Text("\(Mode(id: rule.modeID).name) (disabled)").tag(rule.modeID)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 180)
                        Button {
                            appRules.remove(bundleIdentifier: rule.bundleIdentifier)
                        } label: {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("Remove \(rule.appName)")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            HStack(spacing: 12) {
                Menu("Add App…") {
                    let running = runningApps
                    if !running.isEmpty {
                        Section("Running apps") {
                            ForEach(running, id: \.bundleID) { app in
                                Button(app.name) {
                                    appRules.upsert(AppModeRule(
                                        bundleIdentifier: app.bundleID,
                                        appName: app.name,
                                        modeID: globalDefaultID
                                    ))
                                }
                            }
                        }
                        Divider()
                    }
                    Button("Choose Application…") { chooseApplication() }
                }
                .fixedSize()
                Spacer()
            }
        } header: {
            Text("Default Mode by App")
        } footer: {
            Text("When you start a Dictation in one of these apps, Dimmela uses its Mode instead of the global Default Mode. Pressing 0–9 during a Dictation still overrides it for that Dictation.")
                .foregroundStyle(.secondary)
        }
    }

    private func appIcon(for bundleID: String) -> Image {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return Image(nsImage: NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false)))
        }
        return Image(systemName: "app")
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier, !bundleID.isEmpty else { return }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        appRules.upsert(AppModeRule(bundleIdentifier: bundleID, appName: name, modeID: globalDefaultID))
    }
}
