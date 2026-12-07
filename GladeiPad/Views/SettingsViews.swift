import FoundationModels
import GladeModels
import GladeShared
import GladeStore
import SwiftUI

/// G13: the project's name and model policy (policy editable only by the owner),
/// with a link to this device's outside-model settings.
struct ProjectSettingsView: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var policy: ModelPolicy = .onDeviceOnly
    @State private var name = ""
    @State private var accent: ProjectAccent = .glade
    /// The values when the sheet opened. Save writes only the fields the user
    /// changed from these, so it never puts back a stale value over a rename,
    /// recolor or policy change that synced in while the sheet was open.
    @State private var opened: (name: String, accent: ProjectAccent, policy: ModelPolicy)?

    var body: some View {
        let service = PolicyService(controller: app.controller)
        let canEdit = service.canChangePolicy(of: model.project)
        NavigationStack {
            Form {
                Section("Project") {
                    TextField("Name", text: $name)
                }
                Section {
                    AccentPicker(selection: $accent)
                } header: {
                    Text("Color")
                } footer: {
                    Text("Tints the project’s card and workspace for everyone on the project.")
                }
                Section {
                    Picker("What may leave this device", selection: $policy) {
                        Text("Nothing (on-device model only)").tag(ModelPolicy.onDeviceOnly)
                        Text("Code names and definitions only").tag(ModelPolicy.codebookOnly)
                        Text("Codebook and anonymized transcript text").tag(ModelPolicy.outsideModelAllowed)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .disabled(!canEdit)
                    Text(explanation).font(.callout).foregroundStyle(.secondary)
                    if !canEdit { CautionLabel("Only the project owner can change this.", systemImage: "lock.fill") }
                } header: {
                    Text("Model Policy")
                } footer: {
                    Text("Match this to your IRB protocol. Notes, original transcripts, audio, and the placeholder list are never sent under any level. Each coder chooses their own outside model on their own device.")
                }
                Section("Assistant") {
                    LabeledContent("On-device model") {
                        Text(ModelProvider.isAppleIntelligenceAvailable ? "Available" : "Unavailable (suggestions hidden)")
                            .foregroundStyle(.secondary)
                    }
                    NavigationLink("Outside Model on This \(DeviceNoun.name)") { DeviceModelSettingsView() }
                }
                Section {
                    NavigationLink("Glade Settings") { GladeSettingsView() }
                } footer: {
                    Text("Transcript text size and other settings for every project on \(DeviceNoun.this).")
                }
            }
            .tint(accent.color)
            .navigationTitle("Project Settings")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isDirty)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CancelEditingButton(isDirty: isDirty) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.perform { ctx in
                            let project = model.project
                            let trimmed = name.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty, trimmed != opened?.name, trimmed != project.name { project.name = trimmed }
                            if accent != opened?.accent, accent != project.accent { project.accent = accent }
                            if canEdit, policy != opened?.policy, policy != project.modelPolicy {
                                try service.setPolicy(policy, on: project)
                            }
                            try ctx.save()
                        }
                        dismiss()
                    }
                    .disabled(!isDirty)
                }
            }
        }
        .onAppear {
            policy = model.project.modelPolicy
            name = model.project.name
            accent = model.project.accent
            opened = (name, accent, policy)
        }
    }

    private var isDirty: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return (!trimmed.isEmpty && trimmed != model.project.name) || accent != model.project.accent
            || policy != model.project.modelPolicy
    }

    private var explanation: String {
        switch policy {
        case .onDeviceOnly: "All assistant work uses Apple’s on-device model."
        case .codebookOnly:
            "An outside model may receive code names and definitions but no transcript text. No current feature sends codebook text alone, so this behaves like on-device only."
        case .outsideModelAllowed:
            "A coder’s outside model may receive code names, definitions, and confirmed anonymized transcript text."
        }
    }
}

/// Each coder's outside model on this device (URL, model name, API key, Test).
struct DeviceModelSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var baseURL = ""
    @State private var modelName = ""
    @State private var apiKey = ""
    @State private var status: String?
    @State private var testing = false
    @State private var supportsGuided = false
    @State private var confirmRemove = false

    var body: some View {
        Form {
            Section {
                TextField("Base URL", text: $baseURL, prompt: Text(verbatim: "http://localhost:11434/v1"))
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Model name", text: $modelName, prompt: Text(verbatim: "llama3.1:8b"))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("API key (optional)", text: $apiKey)
            } header: {
                Text("Outside Model (OpenAI-Compatible)")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Used only in projects whose policy allows an outside model, and only after a successful test. Otherwise Glade uses the on-device model.")
                    CautionLabel("A hosted provider may keep the text it receives under its own terms. HTTPS is required except for localhost.")
                    Text("The API key is stored in this \(DeviceNoun.name)’s Keychain and never synced.")
                }
            }
            Section {
                HStack {
                    Button("Save and Test") { Task { await saveAndTest() } }
                        .disabled(testing || URL(string: baseURL) == nil || modelName.isEmpty)
                        .accessibilityHint("Sends one fixed test request with no project data")
                    if testing {
                        Spacer()
                        ProgressView().accessibilityLabel("Testing")
                    }
                }
                if supportsGuided { CautionLabel("Ready", systemImage: "checkmark.circle.fill", tint: .green) }
                if let status { Text(status).font(.callout).foregroundStyle(.secondary) }
            }
            Section {
                Button("Remove Outside Model…", role: .destructive) { confirmRemove = true }
                    .disabled(baseURL.isEmpty && modelName.isEmpty)
            }
        }
        .confirmationDialog("Remove the Outside Model?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove Outside Model", role: .destructive) { remove() }
        } message: {
            Text("Glade deletes the URL, model name, and the API key from this \(DeviceNoun.name)’s Keychain, and goes back to the on-device model.")
        }
        .navigationTitle("Outside Model")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let s = app.deviceSettings.settings()
            baseURL = s.outsideModelBaseURL
            modelName = s.outsideModelName
            supportsGuided = s.supportsGuidedGeneration
            if let url = URL(string: baseURL) { apiKey = KeychainCredentialStore().read(for: url) ?? "" }
        }
    }

    private func remove() {
        if let url = URL(string: baseURL) { KeychainCredentialStore().delete(for: url) }
        try? app.deviceSettings.update {
            $0.outsideModelBaseURL = ""
            $0.outsideModelName = ""
            $0.supportsGuidedGeneration = false
        }
        baseURL = ""
        modelName = ""
        apiKey = ""
        supportsGuided = false
        app.refreshProvider()
        status = "Removed. Glade uses the on-device model."
    }

    /// Sends one structured request with fixed test text (no project data).
    private func saveAndTest() async {
        guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespaces)) else { return }
        testing = true
        defer { testing = false }
        do {
            if !apiKey.isEmpty { try KeychainCredentialStore().save(apiKey, for: url) }
        } catch {
            status = "Could not save the API key: \(error)"
        }
        // A throwaway project ID whose policy allows the test (fixed text only).
        let testID = UUID()
        PolicyRegistry.shared.register { [controller = app.controller] id in
            if id == testID { return .outsideModelAllowed }
            let ctx = controller.newBackgroundContext()
            return ctx.performAndWait { (try? ctx.fetch(Project.fetchRequest(id: id)).first)?.modelPolicy }
        }
        let m = OpenAICompatibleModel(
            configuration: .init(baseURL: url, modelName: modelName, projectID: testID, label: .codebook))
        let session = LanguageModelSession(model: m, instructions: "Reply with the requested JSON.")
        var ok = false
        do {
            let r = try await session.respond(
                to: "Test: the code 'Workarounds' still fits the excerpt 'I export to CSV'.",
                generating: RedefinitionVerdict.self)
            ok = true
            status = "Test passed (\(r.content.verdict.rawValue)). Structured output works."
        } catch {
            status = "Test failed: \(error.localizedDescription)"
        }
        PolicyRegistry.shared.register(controller: app.controller)
        try? app.deviceSettings.update {
            $0.outsideModelBaseURL = url.absoluteString
            $0.outsideModelName = modelName
            $0.supportsGuidedGeneration = ok
            $0.capabilitiesTestedAt = Date()
        }
        supportsGuided = ok
        app.refreshProvider()
    }
}
