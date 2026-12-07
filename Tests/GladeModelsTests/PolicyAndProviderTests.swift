import Foundation
import FoundationModels
@testable import GladeModels
import GladeShared
import GladeStore
import GladeTestSupport
import Testing

@Suite("Outside policy and model choice")
struct PolicyAndProviderTests {
    @Test func onDeviceOnlyRefusesEveryLabel() {
        #expect(!OutsidePolicy.allows(policy: .onDeviceOnly, label: .codebook))
        #expect(!OutsidePolicy.allows(policy: .onDeviceOnly, label: .transcript))
    }

    @Test func codebookOnlyAllowsOnlyCodebook() {
        #expect(OutsidePolicy.allows(policy: .codebookOnly, label: .codebook))
        #expect(!OutsidePolicy.allows(policy: .codebookOnly, label: .transcript))
    }

    @Test func outsideModelAllowedAllowsBoth() {
        #expect(OutsidePolicy.allows(policy: .outsideModelAllowed, label: .codebook))
        #expect(OutsidePolicy.allows(policy: .outsideModelAllowed, label: .transcript))
    }

    static let settings = OutsideModelSettings(
        baseURL: URL(string: "https://models.example/v1")!, modelName: "m", supportsGuidedGeneration: true)

    @Test func outsideModelChosenOnlyWhenPolicyAllowsAndConfiguredAndCapable() {
        let provider = ModelProvider(outsideSettings: { Self.settings })
        let id = UUID()
        let allowed = provider.model(for: .redefinition, projectID: id, policy: .outsideModelAllowed, label: .transcript)
        #expect(!allowed.isOnDevice)
        #expect(allowed.model is OpenAICompatibleModel)
        let cfg = (allowed.model as? OpenAICompatibleModel)?.configuration
        #expect(cfg?.projectID == id)
        #expect(cfg?.label == .transcript)
        #expect(cfg?.keychainService == "glade.outside-model")

        // Transcript text under codebookOnly or onDeviceOnly: on-device.
        #expect(provider.model(for: .suggestion, projectID: id, policy: .codebookOnly, label: .transcript).isOnDevice)
        #expect(provider.model(for: .suggestion, projectID: id, policy: .onDeviceOnly, label: .transcript).isOnDevice)
        #expect(provider.model(for: .suggestion, projectID: id, policy: .onDeviceOnly, label: .codebook).isOnDevice)
    }

    @Test func identifierDetectionIsAlwaysOnDevice() {
        let provider = ModelProvider(outsideSettings: { Self.settings })
        let choice = provider.model(
            for: .identifierDetection, projectID: UUID(), policy: .outsideModelAllowed, label: .transcript)
        #expect(choice.isOnDevice)
        #expect(!(choice.model is OpenAICompatibleModel))
    }

    @Test func noOutsideModelWithoutSettingsOrGuidedGeneration() {
        let none = ModelProvider()
        #expect(none.model(for: .redefinition, projectID: UUID(), policy: .outsideModelAllowed, label: .transcript).isOnDevice)
        let incapable = ModelProvider(outsideSettings: {
            OutsideModelSettings(baseURL: Self.settings.baseURL, modelName: "m", supportsGuidedGeneration: false)
        })
        #expect(
            incapable.model(for: .redefinition, projectID: UUID(), policy: .outsideModelAllowed, label: .transcript)
                .isOnDevice)
    }

    @Test func overrideIsUsedForEveryTask() {
        let mock = MockLanguageModel { _ in .text("{}") }
        let provider = ModelProvider(override: mock, name: "mock")
        #expect(provider.isAssistantAvailable)
        for task in [AssistantTask.redefinition, .suggestion, .identifierDetection] {
            let c = provider.model(for: task, projectID: UUID(), policy: .outsideModelAllowed, label: .transcript)
            #expect(c.name == "mock")
            #expect(c.model is MockLanguageModel)
        }
    }

    @Test func allowedURLs() {
        #expect(OpenAICompatibleExecutor.isAllowedURL(URL(string: "https://api.example.com/v1")!))
        #expect(OpenAICompatibleExecutor.isAllowedURL(URL(string: "http://localhost:11434/v1")!))
        #expect(OpenAICompatibleExecutor.isAllowedURL(URL(string: "http://127.0.0.1:8080/v1")!))
        #expect(!OpenAICompatibleExecutor.isAllowedURL(URL(string: "http://models.example.com/v1")!))
        #expect(!OpenAICompatibleExecutor.isAllowedURL(URL(string: "http://localhost.example.com/v1")!))
        #expect(!OpenAICompatibleExecutor.isAllowedURL(URL(string: "ftp://localhost/v1")!))
    }
}

@Suite("ModelErrors.classify")
struct ModelErrorsTests {
    @Test func refusalAndGuardrailAreDeclined() {
        #expect(ModelErrors.classify(LanguageModelError.refusal(.init(explanation: "no", debugDescription: "no"))) == .declined)
        #expect(ModelErrors.classify(LanguageModelError.guardrailViolation(.init(debugDescription: "g"))) == .declined)
    }

    @Test func invalidRepliesAreInvalidOutput() {
        #expect(ModelErrors.classify(OutsideModelError.invalidReply("bad")) == .invalidOutput)
        let decoding = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "x"))
        #expect(ModelErrors.classify(decoding) == .invalidOutput)
    }

    @Test func otherErrorsStopTheRun() {
        func isStop(_ e: any Error) -> Bool {
            if case .stop = ModelErrors.classify(e) { true } else { false }
        }
        #expect(ModelErrors.classify(LanguageModelError.timeout(.init(debugDescription: "t"))) == .stop("timeout"))
        #expect(
            ModelErrors.classify(
                LanguageModelError.contextSizeExceeded(.init(contextSize: 1, tokenCount: 2, debugDescription: "c")))
                == .stop("context size exceeded"))
        #expect(
            ModelErrors.classify(LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "r")))
                == .stop("rate limited"))
        #expect(ModelErrors.classify(CancellationError()) == .stop("cancelled"))
        #expect(isStop(OutsideModelError.authentication))
        #expect(isStop(OutsideModelError.policyRefused(policy: .onDeviceOnly, label: .transcript)))
        #expect(isStop(OutsideModelError.http(500)))
        #expect(isStop(URLError(.notConnectedToInternet)))
    }
}
