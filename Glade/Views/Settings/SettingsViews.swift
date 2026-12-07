import FoundationModels
import GladeModels
import GladeShared
import GladeStore
import SwiftUI

/// G13: the project's model policy, editable only by the owner.
struct ProjectSettingsView: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var policy: ModelPolicy = .onDeviceOnly
    @State private var name = ""
    @State private var outsideModelStatus = ""

    var body: some View {
        let service = PolicyService(controller: app.controller)
        let canEdit = service.canChangePolicy(of: model.project)
        Form {
            Section("Project") {
                TextField("Name", text: $name)
            }
            Section {
                Picker("What may leave this device", selection: $policy) {
                    Text("Nothing (on-device model only)").tag(ModelPolicy.onDeviceOnly)
                    Text("Code names and definitions only").tag(ModelPolicy.codebookOnly)
                    Text("Codebook and anonymized transcript text").tag(ModelPolicy.outsideModelAllowed)
                }
                .pickerStyle(.radioGroup)
                .disabled(!canEdit)
                Text(explanation).font(.caption).foregroundStyle(.secondary)
                if !canEdit { CautionLabel("Only the project owner can change this.", systemImage: "lock.fill").font(.caption) }
            } header: {
                Text("Model Policy")
            } footer: {
                Text("Match this to your IRB protocol. Notes, original transcripts, audio, and the placeholder list are never sent under any level. Each coder chooses their own outside model in Glade › Settings.")
                    .font(.caption)
            }
            Section("Assistant") {
                LabeledContent("On-device model") {
                    Text(ModelProvider.isAppleIntelligenceAvailable ? "Available" : "Unavailable (suggestions hidden)")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Outside model on this Mac") {
                    HStack {
                        Text(outsideModelStatus).foregroundStyle(.secondary)
                        SettingsLink { Text("Change…") }
                            .help("Opens Glade › Settings, where each coder sets their own outside model")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 540)
        .navigationTitle("Project Settings")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    model.perform { ctx in
                        if name != model.project.name { model.project.name = name }
                        if canEdit, policy != model.project.modelPolicy { try service.setPolicy(policy, on: model.project) }
                        try ctx.save()
                    }
                    dismiss()
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear {
            policy = model.project.modelPolicy
            name = model.project.name
            refreshOutsideModelStatus()
        }
        // Coming back from the Settings window makes this sheet key again.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            refreshOutsideModelStatus()
        }
    }

    private func refreshOutsideModelStatus() {
        let s = app.deviceSettings.settings()
        outsideModelStatus = s.outsideModelName.isEmpty ? "Not set"
            : s.supportsGuidedGeneration ? s.outsideModelName : "\(s.outsideModelName) (not tested)"
    }

    private var explanation: String {
        switch policy {
        case .onDeviceOnly: "All assistant work uses Apple’s on-device model."
        case .codebookOnly: "An outside model may receive code names and definitions but no transcript text. No current feature sends codebook text alone, so this behaves like on-device only."
        case .outsideModelAllowed: "A coder’s outside model may receive code names, definitions, and confirmed anonymized transcript text."
        }
    }
}

/// Phase 3: each coder's outside model on this device (URL, model name, API key, Test).
struct DeviceModelSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var baseURL = ""
    @State private var modelName = ""
    @State private var apiKey = ""
    @State private var status: String?
    @State private var testing = false
    @State private var supportsGuided = false
    @State private var timeout = 60.0
    @State private var confirmRemove = false

    var body: some View {
        Form {
            Section {
                TextField("Base URL", text: $baseURL, prompt: Text(verbatim: "http://localhost:11434/v1"))
                TextField("Model name", text: $modelName, prompt: Text(verbatim: "llama3.1:8b"))
                SecureField("API key (optional)", text: $apiKey)
                    .onSubmit(saveKey)
                Stepper(value: $timeout, in: 30...600, step: 30) {
                    LabeledContent("Request timeout", value: "\(Int(timeout)) s")
                }
                .help("Large local models can take longer than a minute per request.")
            } header: {
                Text("Outside Model (OpenAI-Compatible)")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Used only in projects whose policy allows an outside model, and only after a successful test. Otherwise Glade uses the on-device model.")
                    CautionLabel("A hosted provider may keep the text it receives under its own terms. HTTPS is required except for localhost.")
                    Text("The API key is stored in this Mac’s Keychain and never synced.")
                }
                .font(.caption)
            }
            Section {
                HStack {
                    Button("Test Connection") { Task { await saveAndTest() } }
                        .disabled(testing || URL(string: baseURL) == nil || modelName.isEmpty)
                        .help("Sends one fixed test request (no project data) to check structured output")
                    if testing { ProgressView().controlSize(.small).accessibilityLabel("Testing") }
                    Spacer()
                    if supportsGuided {
                        CautionLabel("Ready", systemImage: "checkmark.circle.fill", tint: .green)
                    }
                    Button("Remove…", role: .destructive) { confirmRemove = true }
                        .disabled(baseURL.isEmpty && modelName.isEmpty)
                }
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 420)
        .navigationTitle("Outside Model")
        .confirmationDialog("Remove the Outside Model?", isPresented: $confirmRemove) {
            Button("Remove Outside Model", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Glade deletes the URL, model name, and the API key from this Mac’s Keychain, and goes back to the on-device model.")
        }
        .onAppear {
            let s = app.deviceSettings.settings()
            baseURL = s.outsideModelBaseURL
            modelName = s.outsideModelName
            supportsGuided = s.supportsGuidedGeneration
            timeout = s.outsideModelTimeout > 0 ? s.outsideModelTimeout : 60
            if let url = URL(string: baseURL) { apiKey = KeychainCredentialStore().read(for: url) ?? "" }
        }
        // Mac settings take effect as they change; there's no Save button.
        .onChange(of: baseURL) { persistConnection() }
        .onChange(of: modelName) { persistConnection() }
        .onChange(of: timeout) {
            guard app.deviceSettings.settings().outsideModelTimeout != timeout else { return }
            try? app.deviceSettings.update { $0.outsideModelTimeout = timeout }
            app.refreshProvider()
        }
        .onDisappear(perform: saveKey)
    }

    /// Saves a changed URL or model name. A different server or model hasn't
    /// been tested, so Glade stops using it until Test Connection passes.
    private func persistConnection() {
        let s = app.deviceSettings.settings()
        let url = baseURL.trimmingCharacters(in: .whitespaces)
        guard url != s.outsideModelBaseURL || modelName != s.outsideModelName else { return }
        try? app.deviceSettings.update {
            $0.outsideModelBaseURL = url
            $0.outsideModelName = modelName
            $0.supportsGuidedGeneration = false
        }
        supportsGuided = false
        app.refreshProvider()
    }

    private func saveKey() {
        guard !apiKey.isEmpty, let url = URL(string: baseURL.trimmingCharacters(in: .whitespaces)) else { return }
        do { try KeychainCredentialStore().save(apiKey, for: url) } catch {
            status = "Could not save the API key: \(error.localizedDescription)"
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
            configuration: .init(baseURL: url, modelName: modelName, projectID: testID, label: .codebook, timeout: timeout))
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
            $0.outsideModelTimeout = timeout
        }
        supportsGuided = ok
        app.refreshProvider()
    }
}
