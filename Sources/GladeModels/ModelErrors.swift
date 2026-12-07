import Foundation
import FoundationModels

/// How assistant code should treat a model error.
public enum ModelErrorKind: Equatable, Sendable {
    /// The model declined (refusal or guardrail): record "model declined".
    case declined
    /// The reply did not decode or validate: retry once, then "model declined".
    case invalidOutput
    /// Anything else (timeout, context overflow, network, cancellation): stop the run.
    case stop(String)
}

public enum ModelErrors {
    public static func classify(_ error: any Error) -> ModelErrorKind {
        if error is CancellationError { return .stop("cancelled") }
        if let e = error as? LanguageModelError {
            switch e {
            case .refusal, .guardrailViolation: return .declined
            case .timeout: return .stop("timeout")
            case .contextSizeExceeded: return .stop("context size exceeded")
            case .rateLimited: return .stop("rate limited")
            default: return .stop(e.localizedDescription)
            }
        }
        if error is GeneratedContent.ParsingError { return .invalidOutput }
        if let e = error as? OutsideModelError {
            if case .invalidReply = e { return .invalidOutput }
            return .stop(e.localizedDescription)
        }
        if error is DecodingError { return .invalidOutput }
        return .stop(error.localizedDescription)
    }
}
