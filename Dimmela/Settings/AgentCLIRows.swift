import AppKit
import DimmelaCore
import SwiftUI

/// The editor's rows for a coding agent's CLI (ADR 0005): it needs no key, being the user's own,
/// signed in with their plan. Only the model and how much it reasons can change; an empty model is
/// the agent's own default. From Takku's Profile editor.
struct AgentCLIRows: View {
    let cli: AgentCLI
    @Binding var provider: Provider

    /// Why the CLI cannot be used now (not installed, not signed in), `nil` when it can.
    @State private var problem: String?
    /// The models the agent offers, `nil` when they could not be read; the Reasoning menu, in
    /// Advanced, reads them too.
    @Binding var models: [AgentCLI.Model]?
    /// The model is typed (*Other…*) rather than chosen in the menu.
    @State private var typesModel = false
    /// The executable Dimmela runs and its version, to tell two installs apart.
    @State private var install: (path: String, version: String?)?
    /// Shown while the model list is being read for the first time (no cache yet).
    @State private var isLoadingModels = false

    var body: some View {
        Text(description)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            // On a row always there: the status row below is empty until the first check.
            .task(id: cli) {
                models = cli.fixedModels ?? AppSettings.cachedModels(for: cli)
                await check(refreshModels: true)
            }
            // Here, not in Advanced, which may be closed: a level the new model refuses would make
            // every Post-processing fail.
            .onChange(of: cli.reasoningLevels(for: provider.model, in: models), initial: true) { _, levels in
                if let reasoning = provider.reasoning, let levels, !levels.contains(reasoning) { provider.reasoning = nil }
            }
            // Back from Terminal after the CLI's login.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await check(refreshModels: false) }
            }
        if let groups = providerGroups {
            groupedModelMenu(groups)
        } else {
            HStack {
                Picker("Model", selection: modelChoice) {
                    if cli.hasDefaultModel {
                        Text("\(cli.name)'s default model").tag(ModelChoice.agentDefault)
                    } else if provider.model.isEmpty && !typesModel {
                        Text("Choose a model").tag(ModelChoice.unset)
                    }
                    ForEach(models ?? [], id: \.name) { model in
                        Text(verbatim: model.name).tag(ModelChoice.named(model.name))
                    }
                    Text("Other…").tag(ModelChoice.other)
                }
                if isLoadingModels { ProgressView().controlSize(.small) }
            }
        }
        if modelChoice.wrappedValue == .other {
            LabeledContent("Model name") {
                TextField("Model name", text: $provider.model, prompt: Text("As \(cli.name) names it"))
                    .labelsHidden()
            }
        } else if cli.hasDefaultModel && provider.model.isEmpty {
            Text("\(cli.name)'s own default, not the model chosen in your \(cli.name) settings: Dimmela does not read them.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Group {
            if let problem {
                Text(problem).foregroundStyle(.orange)
            } else if let install {
                if let version = install.version {
                    Text("Runs \(install.path), version \(version).")
                } else {
                    Text("Runs \(install.path).")
                }
            }
        }
        .font(.caption)
        .foregroundStyle(problem == nil ? .secondary : .primary)
        .textSelection(.enabled)
    }

    /// Two lines: whose plan pays and where the Transcript goes, with no settings or tools kept.
    private var description: String {
        switch cli {
        case .codex:
            "Uses the ChatGPT plan you signed in to Codex with: no key here, about 6 s per Dictation. Sends the Transcript to OpenAI, with no tools and none of your Codex settings."
        case .copilot:
            "Uses your GitHub Copilot plan (costs premium requests): no key here, 3–7 s per Dictation. Sends the Transcript to GitHub and its providers, with no tools and none of your Copilot settings."
        case .claude:
            "Uses the Claude plan you signed in to Claude Code with: no key here, about 3 s per Dictation. Sends the Transcript to Anthropic, with no tools and none of your Claude Code settings."
        case .opencode:
            "Uses a plan you signed in to through OpenCode: no key here, 2–3 s per Dictation. Uses none of your OpenCode settings, and deletes its session afterwards."
        case .pi:
            "Uses a plan you signed in to through Pi: no key here, 1–2 s per Dictation. Uses no tools and none of your extensions, skills or instructions."
        case .mu:
            "Uses a plan you signed in to through Mu: no key here, about 1 s per Dictation. Uses no tools, session or settings."
        case .antigravity:
            "Uses the Google plan you signed in to Antigravity (agy) with: no key here. Sends the Transcript to Google, with no tools and none of your Antigravity settings."
        }
    }

    private enum ModelChoice: Hashable {
        case agentDefault, named(String), other, unset
    }

    /// OpenCode's and Pi's `provider/model` lists run to hundreds: one submenu per provider.
    private var providerGroups: [(provider: String, models: [AgentCLI.Model])]? {
        guard let models, models.count > 20, models.allSatisfy({ $0.name.contains("/") }) else { return nil }
        return Dictionary(grouping: models) { String($0.name.prefix { $0 != "/" }) }
            .sorted { $0.key < $1.key }
            .map { (provider: $0.key, models: $0.value) }
    }

    @ViewBuilder private func groupedModelMenu(_ groups: [(provider: String, models: [AgentCLI.Model])]) -> some View {
        let choice = modelChoice
        LabeledContent("Model") {
            Menu {
                if cli.hasDefaultModel {
                    Button("\(cli.name)'s default model") { choice.wrappedValue = .agentDefault }
                }
                ForEach(groups, id: \.provider) { group in
                    Menu(group.provider) {
                        ForEach(group.models, id: \.name) { model in
                            Button { choice.wrappedValue = .named(model.name) } label: {
                                Text(verbatim: String(model.name.dropFirst(group.provider.count + 1)))
                            }
                        }
                    }
                }
                Divider()
                Button("Other…") { choice.wrappedValue = .other }
            } label: {
                switch choice.wrappedValue {
                case .agentDefault: Text("\(cli.name)'s default model")
                case .unset: Text("Choose a model")
                case .named(let model): Text(verbatim: model)
                case .other: Text("Other…")
                }
            }
            .fixedSize()
        }
    }

    /// The model menu's choice: the agent's default for no model, *Other…* for a model the menu
    /// does not list, which is then typed.
    private var modelChoice: Binding<ModelChoice> {
        Binding {
            let model = provider.model.trimmingCharacters(in: .whitespaces)
            if typesModel { return .other }
            if model.isEmpty { return cli.hasDefaultModel ? .agentDefault : .unset }
            return models?.contains { $0.name == model } == true ? .named(model) : .other
        } set: { choice in
            typesModel = choice == .other
            switch choice {
            case .agentDefault, .unset: provider.model = ""
            case .named(let model): provider.model = model
            case .other: break
            }
        }
    }

    /// The agent's problem, version and models in parallel so the list appears as soon as the CLI
    /// answers. Cached models stay visible while refreshing; on returning from another app, the
    /// list is fetched again only when empty or the problem changed (Copilot's takes seconds).
    private func check(refreshModels: Bool) async {
        let showingLoading = models == nil && cli.fixedModels == nil
        if showingLoading { isLoadingModels = true }
        defer { if showingLoading { isLoadingModels = false } }
        // Looked up again: the user may have installed it elsewhere meanwhile.
        let executable = await cli.executable(refresh: true)
        guard let executable else {
            problem = AgentCLI.Failure.notInstalled(cli).localizedDescription
            install = nil
            models = nil
            return
        }
        let runner = AgentCLI.Runner(cli)
        let shouldFetchModels = cli.fixedModels == nil && (refreshModels || models == nil)
        async let problemTask = runner.unavailability()
        async let versionTask = runner.version()
        async let modelsTask: [AgentCLI.Model]? = shouldFetchModels ? runner.models() : nil

        let unavailability = await problemTask
        let version = await versionTask
        let changed = unavailability?.localizedDescription != problem
        problem = unavailability?.localizedDescription
        install = (path: (executable.path as NSString).abbreviatingWithTildeInPath, version: version)

        if let fixed = cli.fixedModels {
            models = fixed
        } else if shouldFetchModels {
            if let fetched = await modelsTask {
                models = fetched
                AppSettings.saveCachedModels(fetched, for: cli)
            }
        } else if changed, let fetched = await runner.models() {
            models = fetched
            AppSettings.saveCachedModels(fetched, for: cli)
        }
    }
}

/// How much an agent's model reasons, for the levels the CLI offers for it.
struct AgentReasoningPicker: View {
    let cli: AgentCLI
    @Binding var provider: Provider
    let models: [AgentCLI.Model]?

    var body: some View {
        if let levels = cli.reasoningLevels(for: provider.model, in: models) {
            // Pi runs with Off when the Profile names no level: the menu shows it as Off.
            Picker("Reasoning", selection: Binding(
                get: { provider.reasoning ?? (cli.offersDefaultReasoning ? nil : .off) },
                set: { provider.reasoning = $0 }
            )) {
                if cli.offersDefaultReasoning {
                    Text("Model default").tag(Provider.ReasoningEffort?.none)
                }
                ForEach(levels, id: \.self) { effort in
                    Text(effort.displayName).tag(Provider.ReasoningEffort?.some(effort))
                }
            }
            .disabled(levels.isEmpty)
        }
    }
}
