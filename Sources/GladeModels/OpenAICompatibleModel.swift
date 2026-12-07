import Foundation
import FoundationModels
import GladeShared
import GladeStore

/// A coder's outside model (Ollama, vLLM, LM Studio, or a hosted API) exposed
/// through Apple's `LanguageModel` protocol, so assistant code uses one
/// `LanguageModelSession` API for every model (TD2).
public struct OpenAICompatibleModel: LanguageModel {
    public typealias Executor = OpenAICompatibleExecutor

    public struct Configuration: Hashable, Sendable {
        public var baseURL: URL
        public var modelName: String
        public var keychainService: String
        public var projectID: UUID
        /// The highest `SharedText` label in requests made with this model.
        public var label: SharedText.Label
        /// Request timeout in seconds.
        public var timeout: Double

        public init(
            baseURL: URL, modelName: String, keychainService: String = KeychainCredentialStore.service,
            projectID: UUID, label: SharedText.Label, timeout: Double = 60
        ) {
            self.timeout = timeout > 0 ? timeout : 60
            self.baseURL = baseURL
            self.modelName = modelName
            self.keychainService = keychainService
            self.projectID = projectID
            self.label = label
        }
    }

    public let configuration: Configuration

    public init(configuration: Configuration) { self.configuration = configuration }

    public var capabilities: LanguageModelCapabilities { .init([.guidedGeneration]) }
    public var executorConfiguration: Configuration { configuration }
}
