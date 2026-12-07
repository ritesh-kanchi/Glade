import Foundation
import FoundationModels
import GladeShared
import GladeStore

public enum AssistantTask: String, Sendable {
    case redefinition, suggestion, identifierDetection
}

/// The outside model a coder configured on this device.
public struct OutsideModelSettings: Sendable, Equatable {
    public var baseURL: URL
    public var modelName: String
    public var supportsGuidedGeneration: Bool
    /// Seconds before a request times out (60 by default).
    public var timeout: Double

    public init(baseURL: URL, modelName: String, supportsGuidedGeneration: Bool, timeout: Double = 60) {
        self.baseURL = baseURL
        self.modelName = modelName
        self.supportsGuidedGeneration = supportsGuidedGeneration
        self.timeout = timeout > 0 ? timeout : 60
    }
}

/// The model chosen for one task, with a human-readable name for logs.
public struct ModelChoice: Sendable {
    public let model: any LanguageModel
    public let name: String
    public let isOnDevice: Bool

    public init(model: any LanguageModel, name: String, isOnDevice: Bool) {
        self.model = model
        self.name = name
        self.isOnDevice = isOnDevice
    }

    public func makeSession(instructions: String) -> LanguageModelSession {
        LanguageModelSession(model: model, instructions: instructions)
    }
}

/// Central choice of model ("Choosing a model" in the design).
public final class ModelProvider: Sendable {
    private let outsideSettings: @Sendable () -> OutsideModelSettings?
    /// A test or harness override used for every task (never an outside model
    /// for identifier detection).
    private let override: ModelChoice?

    public init(outsideSettings: @escaping @Sendable () -> OutsideModelSettings? = { nil }) {
        self.outsideSettings = outsideSettings
        self.override = nil
    }

    /// Uses `model` for every task. For tests and the harness.
    public init(override model: any LanguageModel, name: String) {
        precondition(!(model is OpenAICompatibleModel), "Override must not be an outside model")
        self.outsideSettings = { nil }
        self.override = ModelChoice(model: model, name: name, isOnDevice: true)
    }

    public static var isAppleIntelligenceAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    public var isAssistantAvailable: Bool { override != nil || Self.isAppleIntelligenceAvailable }

    /// The on-device model. Glade analyzes the researcher's own interview data
    /// (classification and extraction, not open-ended generation), so it uses the
    /// guardrail mode Apple provides for transforming user-supplied content. With
    /// the default guardrails, benign interview text about workarounds was
    /// declined (see DESIGN.md, Platform findings).
    public static let onDevice = ModelChoice(
        model: SystemLanguageModel(guardrails: .permissiveContentTransformations), name: "on-device",
        isOnDevice: true)

    /// Returns the model for `task` in a project with `policy`, for a request
    /// whose highest label is `label`.
    public func model(
        for task: AssistantTask, projectID: UUID, policy: ModelPolicy, label: SharedText.Label
    ) -> ModelChoice {
        if let override { return override }
        if task == .identifierDetection { return Self.onDevice }
        guard OutsidePolicy.allows(policy: policy, label: label),
            let settings = outsideSettings(), settings.supportsGuidedGeneration
        else { return Self.onDevice }
        let model = OpenAICompatibleModel(
            configuration: .init(
                baseURL: settings.baseURL, modelName: settings.modelName,
                projectID: projectID, label: label, timeout: settings.timeout))
        return ModelChoice(model: model, name: "outside:\(settings.modelName)", isOnDevice: false)
    }
}

/// Which labels each policy level allows to leave the device.
public enum OutsidePolicy {
    public static func allows(policy: ModelPolicy, label: SharedText.Label) -> Bool {
        switch policy {
        case .onDeviceOnly: false
        case .codebookOnly: label == .codebook
        case .outsideModelAllowed: true
        }
    }
}
