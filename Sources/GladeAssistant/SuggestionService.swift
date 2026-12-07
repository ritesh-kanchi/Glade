import Foundation
import FoundationModels
import GladeEmbeddings
import GladeModels
import GladeShared
import GladeStore

/// Code suggestions for a selected passage (G12). Up to 3 codes from the
/// 12-code shortlist, each with a short reason. Never applied automatically.
@MainActor
public struct SuggestionService {
    public struct Suggestion: Identifiable {
        public let code: Code
        public let reason: String
        public var id: ObjectIdentifier { ObjectIdentifier(code) }
    }

    public enum SuggestionError: Error, LocalizedError {
        case unavailable
        case noCodes
        case allApplied
        case model(String)

        public var errorDescription: String? {
            switch self {
            case .unavailable: "Suggestions need Apple Intelligence or an outside model."
            case .noCodes: "The codebook is empty."
            case .allApplied: "Every code that might fit is already on this text."
            case .model(let why): "The assistant could not make suggestions (\(why))."
            }
        }
    }

    let provider: ModelProvider
    let index: CodeVectorIndex?

    public init(provider: ModelProvider, index: CodeVectorIndex?) {
        self.provider = provider
        self.index = index
    }

    /// `excluding`: codes already on the text, which are never suggested.
    public func suggest(turn: SpeakerTurn, range: NSRange, excluding: Set<Code> = []) async throws -> [Suggestion] {
        guard provider.isAssistantAvailable else { throw SuggestionError.unavailable }
        guard let transcript = turn.transcript, let project = transcript.project, let projectID = project.id else {
            throw SuggestionError.noCodes
        }
        let selection = SharedText.selection(in: turn, range: range)
        let shortlist = await Shortlist.make(
            for: selection.text, in: project, index: index, excluding: Set(excluding.compactMap(\.id)))
        guard !shortlist.isEmpty else {
            throw excluding.isEmpty ? SuggestionError.noCodes : SuggestionError.allApplied
        }

        var p = SharedPrompt()
        let ordered = transcript.orderedTurns
        if let i = ordered.firstIndex(of: turn), i > 0 {
            p.fixed("PREVIOUS TURN: ")
            p.shared(.turn(ordered[i - 1]))
            p.fixed("\n\n")
        }
        p.fixed("PASSAGE TO CODE: ")
        p.shared(selection)
        p.fixed("\n\nSHORTLIST OF CODES:\n")
        shortlist.append(to: &p)
        p.fixed("\nWhich shortlisted codes fit the passage?")

        let choice = provider.model(
            for: .suggestion, projectID: projectID, policy: project.modelPolicy,
            label: p.highestLabel ?? .transcript)

        var lastError = "invalid reply"
        for _ in 0..<2 {
            do {
                let r = try await StructuredResponder.respond(
                    CodeSuggestions.self, prompt: p.rendered, instructions: Instructions.suggestion, choice: choice)
                return Self.validate(r, shortlist: shortlist)
            } catch {
                switch ModelErrors.classify(error) {
                case .invalidOutput:
                    lastError = "invalid reply"
                    continue
                case .declined: throw SuggestionError.model("the model declined this passage")
                case .stop(let why): throw SuggestionError.model(why)
                }
            }
        }
        throw SuggestionError.model(lastError)
    }

    /// Keeps only shortlisted, distinct codes; at most 3; reasons capped at 120 characters.
    static func validate(_ s: CodeSuggestions, shortlist: Shortlist) -> [Suggestion] {
        var seen: Set<ObjectIdentifier> = []
        var out: [Suggestion] = []
        for item in s.items {
            guard let code = shortlist.code(forKey: item.codeKey), seen.insert(ObjectIdentifier(code)).inserted else {
                continue
            }
            out.append(Suggestion(code: code, reason: String(item.reason.prefix(Instructions.suggestionReasonLimit))))
            if out.count == 3 { break }
        }
        return out
    }
}
