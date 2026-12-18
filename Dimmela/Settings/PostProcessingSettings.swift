import AppKit
import DimmelaCore
import SwiftUI

/// Settings › Post-processing: separates the Provider profile list (showing the active profile
/// and numbered Fallback order) from the profile editor, with confirmed removal and settings-bound
/// Test Connection results.
struct PostProcessingSettings: View {
    @AppStorage(AppSettings.providerProfilesKey) private var profiles = ProviderProfiles()
    /// Highlighted row in the list (keyboard or pointer).
    @State private var selectedRowID: UUID?
    /// When non-nil, the dedicated editor view is open for this profile (without activating it).
    @State private var editingID: UUID?
    @State private var showsAdvanced = false
    @State private var pendingRemoval: ProviderProfile?
    @State private var removalError: String?

    var body: some View {
        Group {
            if let editingID, let index = profiles.all.firstIndex(where: { $0.id == editingID }) {
                editorScreen(index: index)
            } else {
                listScreen
            }
        }
        .onAppear {
            if let current = editingID, !profiles.all.contains(where: { $0.id == current }) {
                editingID = nil
            }
            if selectedRowID == nil || !profiles.all.contains(where: { $0.id == selectedRowID }) {
                selectedRowID = profiles.selected?.id
            }
        }
        .task { await warmAgentModels() }
        .alert(
            "Remove \"\(pendingRemoval?.displayName ?? "Profile")\"?",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            presenting: pendingRemoval
        ) { profile in
            Button("Remove", role: .destructive) {
                pendingRemoval = nil
                confirmRemove(profile)
            }
            Button("Cancel", role: .cancel) {
                pendingRemoval = nil
            }
        } message: { profile in
            Text(removalMessage(for: profile))
        }
        .alert(
            "Could not remove Provider profile",
            isPresented: Binding(get: { removalError != nil }, set: { if !$0 { removalError = nil } })
        ) {
        } message: {
            Text(removalError ?? "")
        }
    }

    private var listScreen: some View {
        Form {
            Section {
                if profiles.all.isEmpty {
                    Text("No Provider profile yet. Add one to use Modes.")
                        .foregroundStyle(.secondary)
                } else {
                    List(selection: $selectedRowID) {
                        ForEach(profiles.all) { profile in
                            ProfileRow(
                                profile: profile,
                                isInUse: profile.id == profiles.selected?.id,
                                fallbackPosition: profiles.fallbackPosition(of: profile.id),
                                onEdit: {
                                    selectedRowID = profile.id
                                    editingID = profile.id
                                }
                            )
                            .tag(profile.id)
                        }
                        .onMove { profiles.move(fromOffsets: $0, toOffset: $1) }
                    }
                    .frame(minHeight: CGFloat(max(profiles.all.count, 1)) * 44)
                }
                addAndRemoveBar
            } header: {
                Text("Provider profiles")
            } footer: {
                Text("Post-processing uses the profile marked In use. Without Fallbacks, a busy provider is retried twice and times out after 30 seconds. With Fallbacks, each profile with another following gets 15 seconds, Fallbacks are tried in the numbered order shown (drag to reorder), and the entire chain stops at 20 seconds so the Transcript is pasted.")
                    .foregroundStyle(.secondary)
            }

            Section(isExpanded: $showsAdvanced) {
                PostProcessingLogRows()
            } header: {
                ExpandableSectionHeader(title: "Advanced", isExpanded: $showsAdvanced)
            }
        }
        .formStyle(.grouped)
    }

    private func editorScreen(index: Int) -> some View {
        let profile = profiles.all[index]
        return Form {
            Section {
                HStack {
                    Button {
                        selectedRowID = profile.id
                        editingID = nil
                    } label: {
                        Label("Provider profiles", systemImage: "chevron.left")
                    }
                    .keyboardShortcut(.escape, modifiers: [])
                    Spacer()
                    Button(role: .destructive) {
                        pendingRemoval = profile
                    } label: {
                        Label("Remove…", systemImage: "trash")
                    }
                }
            }

            ProfileEditor(
                profile: $profiles.all[index],
                isInUse: profile.id == profiles.selected?.id,
                fallbackPosition: profiles.fallbackPosition(of: profile.id),
                use: { profiles.selectedID = profile.id }
            )
            .id(profile.id)
        }
        .formStyle(.grouped)
    }

    private var addAndRemoveBar: some View {
        HStack(spacing: 12) {
            Menu {
                Button("New Profile") { add(ProviderProfile(name: "", provider: Provider(baseURL: "", model: ""))) }
                Divider()
                ForEach(ProviderProfile.presets) { preset in
                    Button(preset.name) { add(preset.copy()) }
                }
                let offeredCLIs = AgentCLI.allCases.filter { cli in !profiles.all.contains { $0.agentCLI == cli } }
                if !offeredCLIs.isEmpty {
                    Section("With your coding agent's plan") {
                        ForEach(offeredCLIs, id: \.self) { cli in
                            Button(cli.name) { add(cli.profile()) }
                        }
                    }
                }
            } label: {
                Image(systemName: "plus").accessibilityLabel(Text("Add Profile"))
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add Profile")

            Button {
                guard let id = selectedRowID, let profile = profiles.all.first(where: { $0.id == id }) else { return }
                pendingRemoval = profile
            } label: {
                Image(systemName: "minus").accessibilityLabel(Text("Remove Profile"))
            }
            .buttonStyle(.borderless)
            .disabled(selectedRowID == nil)
            .help("Remove Profile")

            Spacer()

            if let id = selectedRowID, profiles.all.contains(where: { $0.id == id }) {
                Button("Edit Profile") {
                    editingID = id
                }
                .keyboardShortcut(.return, modifiers: [])
            }
        }
    }

    private func removalMessage(for profile: ProviderProfile) -> String {
        var parts: [String] = []
        if profile.id == profiles.selected?.id {
            let remaining = profiles.all.filter { $0.id != profile.id }
            if let next = remaining.first {
                parts.append("This profile is currently in use for Post-processing. \"\(next.displayName)\" will become the active profile.")
            } else {
                parts.append("This is your last Provider profile. Without one, Post-processing will be unavailable until you add another.")
            }
        }
        if profile.agentCLI != nil {
            parts.append("No API key is stored in the Keychain for this CLI profile.")
        } else if Keychain.hasAPIKey(for: profile.id) {
            parts.append("Its saved API key will also be deleted from the macOS Keychain.")
        } else {
            parts.append("No API key is saved in the Keychain for this profile.")
        }
        return parts.joined(separator: " ")
    }

    private func confirmRemove(_ profile: ProviderProfile) {
        if profile.agentCLI == nil {
            do {
                try Keychain.deleteAPIKeyThrowing(for: profile.id)
            } catch {
                removalError = "Could not delete the Keychain key for \"\(profile.displayName)\": \(error.localizedDescription)"
                return
            }
        }
        profiles.remove(profile.id)
        if editingID == profile.id { editingID = nil }
        selectedRowID = profiles.selected?.id
    }

    /// Opened in the editor; in use only if it is the first one, else the user chooses when it works.
    private func add(_ profile: ProviderProfile) {
        profiles.add(profile)
        selectedRowID = profile.id
        editingID = profile.id
    }

    /// Pre-warms the model cache for other agent profiles in the list so switching to them opens
    /// a filled Model menu right away.
    private func warmAgentModels() async {
        let toWarm = profiles.all.compactMap { profile -> AgentCLI? in
            guard profile.id != editingID,
                  let cli = profile.agentCLI,
                  cli.fixedModels == nil,
                  AppSettings.cachedModels(for: cli) == nil
            else { return nil }
            return cli
        }
        guard !toWarm.isEmpty else { return }
        await withTaskGroup(of: (AgentCLI, [AgentCLI.Model]?).self) { group in
            for cli in toWarm {
                group.addTask { (cli, await AgentCLI.Runner(cli).models()) }
            }
            for await (cli, models) in group {
                if let models { AppSettings.saveCachedModels(models, for: cli) }
            }
        }
    }
}

private struct ProfileRow: View {
    let profile: ProviderProfile
    let isInUse: Bool
    let fallbackPosition: Int?
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isInUse ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isInUse ? Color.green : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isInUse {
                Text("In use")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            } else if let fallbackPosition {
                Text("Fallback \(fallbackPosition)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("Edit", action: onEdit)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onEdit)
    }

    private var caption: String {
        let model = profile.provider.model
        switch profile.agentCLI {
        case .codex: return "Your ChatGPT plan, through Codex" + (model.isEmpty ? "" : " · \(model)")
        case .copilot: return "Your GitHub Copilot plan" + (model.isEmpty ? "" : " · \(model)")
        case .claude: return "Your Claude plan, through Claude Code" + (model.isEmpty ? "" : " · \(model)")
        case .opencode: return model.isEmpty ? "To be configured" : "Through OpenCode · \(model)"
        case .pi: return model.isEmpty ? "To be configured" : "Through Pi · \(model)"
        case .mu: return model.isEmpty ? "To be configured" : "Through Mu · \(model)"
        case .antigravity: return "Your Google plan, through Antigravity" + (model.isEmpty ? "" : " · \(model)")
        case nil: return model.isEmpty ? "To be configured" : model
        }
    }
}

private struct ProfileEditor: View {
    @Binding var profile: ProviderProfile
    let isInUse: Bool
    let fallbackPosition: Int?
    let use: () -> Void

    /// The Extra parameters as typed: they reach the profile only when valid.
    @State private var extraParameters = ""
    @State private var extraParametersProblem: String?
    @State private var keySuffix: String?
    @State private var keyRevision = 0
    @State private var isReplacingKey = false
    @State private var newKey = ""
    @State private var keyError: String?
    @State private var testState = ConnectionTestState()
    @State private var testTask: Task<Void, Never>?
    @State private var showsAdvanced = false
    /// An agent's models, read by its rows, for the Reasoning menu in Advanced.
    @State private var agentModels: [AgentCLI.Model]?

    private var currentFingerprint: ConnectionTestFingerprint {
        ConnectionTestFingerprint(profile: profile, keyRevision: keyRevision)
    }

    var body: some View {
        Section {
            LabeledContent("Name") {
                TextField("Name", text: $profile.name, prompt: Text(verbatim: profile.displayName))
                    .labelsHidden()
            }
            if let cli = profile.agentCLI {
                AgentCLIRows(cli: cli, provider: $profile.provider, models: $agentModels)
            } else {
                providerRows
            }
        } header: {
            Text("Profile: \(profile.displayName)")
        } footer: {
            if profile.agentCLI == nil {
                HStack(spacing: 4) {
                    Text("Plain http:// only for a server on this Mac. The key is stored in the macOS Keychain, never in a file.")
                    if profile.provider.baseURL.contains("openrouter.ai") {
                        Link("Get an OpenRouter key", destination: URL(string: "https://openrouter.ai/settings/keys")!)
                    }
                }
                .foregroundStyle(.secondary)
            }
        }

        Section {
            HStack {
                Button("Test Connection") { startTest() }
                    .disabled(testState.isTesting || urlProblem != nil || extraParametersProblem != nil)
                if testState.isTesting {
                    ProgressView().controlSize(.small)
                    Text("Testing…").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if isInUse {
                    Label("In use for Post-processing", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Button("Use for Post-processing") {
                        guard saveKeyIfNeeded() else { return }
                        use()
                    }
                }
            }
            if !isInUse {
                Toggle(fallbackPosition.map { "Use as fallback (Fallback \($0))" } ?? "Use as fallback", isOn: $profile.isFallback)
            }
            switch testState.outcome {
            case .success(let message, _):
                Label {
                    Text("Succeeded: \(message)")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            case .failure(let message, _):
                Label {
                    Text("Failed: \(message)").textSelection(.enabled)
                } icon: {
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                }
            case nil:
                EmptyView()
            }
        } footer: {
            Text("Sends a one-word request to the model with these exact settings. Single-profile Dictations retry twice and time out after 30 seconds; when Fallbacks follow, the entire chain stops at 20 seconds and pastes the Transcript.")
                .foregroundStyle(.secondary)
        }
        .onAppear {
            extraParameters = profile.provider.extraParameters ?? ""
            keySuffix = storedKeySuffix
        }
        .onDisappear {
            testTask?.cancel()
            testTask = nil
            testState.reset()
        }
        .onChange(of: profile.provider) { invalidateTest() }
        .onChange(of: extraParameters) { saveExtraParameters() }
        .onChange(of: keyRevision) { invalidateTest() }

        advanced
    }

    /// An OpenAI-compatible server: its address, model and key.
    @ViewBuilder private var providerRows: some View {
        LabeledContent("Base URL") {
            TextField("Base URL", text: $profile.provider.baseURL, prompt: Text(verbatim: Provider.openRouter.baseURL))
                .labelsHidden()
        }
        if let urlProblem {
            Label(urlProblem, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        }
        LabeledContent("Model") {
            TextField("Model", text: $profile.provider.model, prompt: Text(verbatim: Provider.openRouter.model))
                .labelsHidden()
        }
        apiKeyRow
        if let keyError {
            Text(keyError).font(.caption).foregroundStyle(.red)
        }
    }

    /// Reasoning, Extra parameters and the log, at the bottom and closed: most people need none.
    private var advanced: some View {
        Section(isExpanded: $showsAdvanced) {
            if let cli = profile.agentCLI {
                if cli.reasoningLevels(for: profile.provider.model, in: agentModels) != nil {
                    AgentReasoningPicker(cli: cli, provider: $profile.provider, models: agentModels)
                    caption("Model default is \(cli.name)'s own; the levels are those it offers for the model.")
                }
            } else {
                providerAdvancedRows
            }
            PostProcessingLogRows()
        } header: {
            ExpandableSectionHeader(title: "Advanced", isExpanded: $showsAdvanced)
        }
        // Open when the user set something, so a profile never sends what the editor hides; an
        // agent's reasoning is chosen by Dimmela for a new profile (`AgentCLI.profile()`).
        .onAppear {
            showsAdvanced = profile.agentCLI == nil
                && (profile.provider.reasoning != nil || profile.provider.extraParameters != nil)
        }
    }

    @ViewBuilder private var providerAdvancedRows: some View {
        Picker("Reasoning", selection: $profile.provider.reasoning) {
            Text("Model default").tag(Provider.ReasoningEffort?.none)
            ForEach(Provider.ReasoningEffort.allCases, id: \.self) { effort in
                Text(effort.displayName).tag(Optional(effort))
            }
        }
        caption("Model default sends nothing. OpenRouter gets the level in its own format, every other provider as reasoning_effort, which not every model accepts.")
        LabeledContent("Extra parameters") {
            CodeTextField(placeholder: #"JSON, e.g. {"reasoning_effort": "xhigh"}"#, text: $extraParameters)
        }
        if let extraParametersProblem {
            Text(extraParametersProblem).font(.caption).foregroundStyle(.red)
        }
        caption("Added to every request as written, each key in place of what Dimmela sends for it: for what a model needs beyond the Reasoning menu, see the provider's documentation.")
    }

    @ViewBuilder private var apiKeyRow: some View {
        LabeledContent("API key") {
            if let keySuffix, !isReplacingKey {
                HStack {
                    Text("Saved in the Keychain (…\(keySuffix))")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Button("Replace") { isReplacingKey = true }
                    Button("Remove", role: .destructive, action: removeKey)
                }
            } else {
                HStack {
                    SecureField("API key", text: $newKey, prompt: Text("Paste the key here"))
                        .labelsHidden()
                        .onSubmit(saveKey)
                    Button("Save", action: saveKey)
                        .disabled(newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if isReplacingKey {
                        Button("Cancel") {
                            isReplacingKey = false
                            newKey = ""
                        }
                    }
                }
            }
        }
    }

    private func invalidateTest() {
        testTask?.cancel()
        testTask = nil
        testState.invalidateIfChanged(currentFingerprint)
    }

    /// Saved only when valid: otherwise the field shows the problem and Post-processing keeps the
    /// last valid parameters.
    private func saveExtraParameters() {
        do {
            profile.provider.extraParameters = try ExtraParameters.parse(extraParameters).isEmpty ? nil : extraParameters
            extraParametersProblem = nil
        } catch {
            extraParametersProblem = error.localizedDescription
        }
        invalidateTest()
    }

    /// The last characters of the saved key, so the user can tell which key it is.
    private var storedKeySuffix: String? {
        guard let key = Keychain.apiKey(for: profile.id), !key.isEmpty else { return nil }
        return String(key.suffix(4))
    }

    private var urlProblem: String? {
        guard profile.agentCLI == nil, !profile.provider.baseURL.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        do {
            _ = try Provider(baseURL: profile.provider.baseURL, model: "x").validatedBaseURL()
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }

    private func saveKey() {
        _ = saveKeyIfNeeded()
    }

    /// Saves a key pasted in the field, if any, before *Test Connection* or *Use for Post-processing*
    /// runs so the user does not have to press *Save* first. Returns `false` only if saving failed.
    @discardableResult
    private func saveKeyIfNeeded() -> Bool {
        let key = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return true }
        do {
            try Keychain.setAPIKey(key, for: profile.id)
            keySuffix = storedKeySuffix
            newKey = ""
            isReplacingKey = false
            keyError = nil
            keyRevision += 1
            return true
        } catch {
            keyError = error.localizedDescription
            return false
        }
    }

    private func removeKey() {
        Keychain.deleteAPIKey(for: profile.id)
        keySuffix = nil
        keyError = nil
        keyRevision += 1
    }

    private func startTest() {
        guard saveKeyIfNeeded() else { return }
        testTask?.cancel()
        let snapshotProfile = profile
        let token = testState.beginTest(for: currentFingerprint)
        testTask = Task {
            let start = ContinuousClock.now
            do {
                _ = try await ChatClient.configured(snapshotProfile).complete([
                    ChatMessage(role: .user, content: "Reply with the single word OK."),
                ])
                let elapsed = (ContinuousClock.now - start).components
                let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                let model = snapshotProfile.provider.model.isEmpty ? snapshotProfile.displayName : snapshotProfile.provider.model
                let formatted = seconds.formatted(.number.precision(.fractionLength(1)))
                testState.complete(token: token, outcome: .success(message: "\(model) answered in \(formatted) s", elapsedSeconds: seconds))
            } catch is CancellationError {
                return
            } catch {
                let elapsed = (ContinuousClock.now - start).components
                let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                let formatted = seconds.formatted(.number.precision(.fractionLength(1)))
                let detail = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                testState.complete(token: token, outcome: .failure(message: "\(detail) (\(formatted) s)", elapsedSeconds: seconds))
            }
        }
    }
}

/// A grey line under a row, as wide as the row.
private func caption(_ text: String) -> some View {
    Text(text)
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
}

/// Makes the whole header of a collapsible Section toggle it, not just macOS's chevron.
private struct ExpandableSectionHeader: View {
    let title: LocalizedStringKey
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation {
                isExpanded.toggle()
            }
        } label: {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The Post-processing log, in Advanced: for improving prompts, and it holds what the user dictates.
private struct PostProcessingLogRows: View {
    @AppStorage(AppSettings.keepsPostProcessingLogKey) private var keepsPostProcessingLog = false

    var body: some View {
        Toggle("Keep a Post-processing log", isOn: $keepsPostProcessingLog)
        caption("Each Transcript with the Mode, the prompt version, the model and the LLM's answer, one JSON line per Post-processing in ~/.dimmela/post-processing.jsonl, about 1 MB at most: to improve your Modes' prompts with a model of your choice, adding your own \"comment\" where the answer was not what you wanted. Dimmela only adds lines at the end. It holds what you dictate, so it is never part of Report a Problem.")
        if keepsPostProcessingLog {
            HStack {
                Button("Show in Finder") {
                    let log = AppSettings.postProcessingLog.url
                    if FileManager.default.fileExists(atPath: log.path(percentEncoded: false)) {
                        NSWorkspace.shared.activateFileViewerSelecting([log])
                    } else {
                        NSWorkspace.shared.open(log.deletingLastPathComponent())
                    }
                }
                Spacer()
            }
        }
    }
}
