import CoreData
import Foundation
import FoundationModels
import GladeCodebook
import GladeEmbeddings
import GladeModels
import GladeShared
import GladeStore
import os

/// "Ask assistant" on a review-queue group (TD5). For each queued coding with no
/// suggestion for the current revision, in order, makes one structured model
/// call built only from `SharedText` and records a `Proposal`. The researcher
/// decides every item.
@MainActor
public final class RedefinitionPipeline {
    public struct Summary: Sendable, Equatable {
        public var queued = 0
        public var annotated = 0
        public var declined = 0
        /// Of `declined`: refusals or guardrail violations (the rest were invalid replies twice).
        public var refusals = 0
        public var stopReason = "completed"
        public var seconds: Double = 0
        public var model = ""
    }

    let ctx: EditContext
    let provider: ModelProvider
    let index: CodeVectorIndex?
    private static let log = Logger(subsystem: "edu.glade", category: "assistant")

    public init(ctx: EditContext, provider: ModelProvider, index: CodeVectorIndex?) {
        self.ctx = ctx
        self.provider = provider
        self.index = index
    }

    /// Queued codings of `code` that have no suggestion for the current revision.
    public func pendingItems(for code: Code) -> [Coding] {
        guard let project = code.project else { return [] }
        return ReviewQueue(ctx).groups(in: project).first { $0.code == code }?.items
            .filter { ReviewQueue.currentSuggestion(for: $0) == nil } ?? []
    }

    /// Runs the pipeline on one group. Cancel the calling task to stop; items not
    /// reached keep no suggestion and stay in the queue.
    public func run(code: Code, progress: (@MainActor (Int, Int) -> Void)? = nil) async -> Summary {
        var summary = Summary()
        let started = Date()
        let items = pendingItems(for: code)
        summary.queued = items.count
        guard let project = code.project, let projectID = project.id, let codeID = code.id else {
            summary.stopReason = "no project"
            return summary
        }

        let runLog = ctx.controller.insertLocal(AgentRunLog.self, in: ctx.context)
        runLog.codeID = codeID
        runLog.revision = code.definitionRevision
        runLog.startedAt = started

        func finish() -> Summary {
            summary.seconds = Date().timeIntervalSince(started)
            runLog.endedAt = Date()
            runLog.itemsAnnotated = Int64(summary.annotated)
            runLog.stopReason = summary.stopReason
            runLog.model = summary.model
            try? ctx.save()
            return summary
        }

        for (i, coding) in items.enumerated() {
            progress?(i, items.count)
            if Task.isCancelled {
                summary.stopReason = "cancelled"
                return finish()
            }
            guard !coding.isDeleted, coding.code == code, coding.isQueued else { continue }

            let (prompt, shortlist) = await buildPrompt(for: coding, code: code, project: project)
            let choice = provider.model(
                for: .redefinition, projectID: projectID, policy: project.modelPolicy,
                label: prompt.highestLabel ?? .transcript)
            summary.model = choice.name

            switch await ask(prompt: prompt, shortlist: shortlist, choice: choice) {
            case .success(let verdict, let suggested):
                record(
                    coding, verdict: verdict.verdict == .stillFits ? .stillFits : .noLongerFits,
                    suggested: verdict.verdict == .noLongerFits ? suggested : nil, reason: verdict.reason)
                summary.annotated += 1
            case .declined(let refused):
                record(coding, verdict: .modelDeclined, suggested: nil, reason: "")
                summary.annotated += 1
                summary.declined += 1
                if refused { summary.refusals += 1 }
            case .stop(let reason):
                summary.stopReason = reason
                return finish()
            }
            try? ctx.save()
        }
        progress?(items.count, items.count)
        return finish()
    }

    enum Outcome {
        case success(RedefinitionVerdict, Code?)
        /// `true` when the model refused; `false` when replies were invalid twice.
        case declined(refused: Bool)
        case stop(String)
    }

    /// One structured call, validated, retried once on an invalid reply.
    func ask(prompt: SharedPrompt, shortlist: Shortlist, choice: ModelChoice) async -> Outcome {
        var lastInvalid = "validation"
        for _ in 0..<2 {
            if Task.isCancelled { return .stop("cancelled") }
            do {
                let v = try await StructuredResponder.respond(
                    RedefinitionVerdict.self, prompt: prompt.rendered, instructions: Instructions.redefinition,
                    choice: choice)
                guard v.reason.count <= Instructions.redefinitionReasonLimit else {
                    lastInvalid = "reason too long (\(v.reason.count))"
                    continue
                }
                let key = v.suggestedCodeKey?.trimmingCharacters(in: .whitespaces) ?? ""
                if key.isEmpty || v.verdict == .stillFits { return .success(v, nil) }
                guard let code = shortlist.code(forKey: key) else {
                    lastInvalid = "unknown key \(key)"
                    continue
                }
                return .success(v, code)
            } catch {
                switch ModelErrors.classify(error) {
                case .declined:
                    if ProcessInfo.processInfo.environment["GLADE_DEBUG_ASSISTANT"] != nil { print("declined: \(error)") }
                    return .declined(refused: true)
                case .invalidOutput:
                    lastInvalid = String(describing: error)
                    continue
                case .stop(let why):
                    Self.log.info("Assistant run stopped: \(why, privacy: .private)")
                    return .stop(why)
                }
            }
        }
        Self.log.debug("Invalid replies twice: \(lastInvalid, privacy: .private)")
        if ProcessInfo.processInfo.environment["GLADE_DEBUG_ASSISTANT"] != nil { print("invalid: \(lastInvalid)") }
        return .declined(refused: false)
    }

    /// The prompt: old and new definitions, the coding's text, the previous and
    /// next speaker turns, and the 12-code shortlist. Built only from SharedText.
    func buildPrompt(for coding: Coding, code: Code, project: Project) async -> (SharedPrompt, Shortlist) {
        var p = SharedPrompt()
        p.fixed("CODE NAME: ")
        p.shared(.codeName(code))
        p.fixed("\nOLD DEFINITION: ")
        if let change = RedefinitionService.change(of: code, from: coding.seenRevision) {
            p.shared(.changeDefinition(change, old: true))
        } else {
            p.fixed("(not recorded)")
        }
        p.fixed("\nNEW DEFINITION: ")
        p.shared(.definition(code))

        if let turn = coding.turn, let transcript = turn.transcript {
            let ordered = transcript.orderedTurns
            if let idx = ordered.firstIndex(of: turn) {
                if idx > 0 {
                    p.fixed("\n\nPREVIOUS TURN: ")
                    p.shared(.turn(ordered[idx - 1]))
                }
                p.fixed("\n\nTURN CONTAINING THE EXCERPT: ")
                p.shared(.turn(turn))
                p.fixed("\n\nCODED EXCERPT: ")
                p.shared(.excerpt(coding))
                if idx + 1 < ordered.count {
                    p.fixed("\n\nNEXT TURN: ")
                    p.shared(.turn(ordered[idx + 1]))
                }
            }
        } else {
            p.fixed("\n\nCODED EXCERPT: ")
            p.shared(.excerpt(coding))
        }

        let excerptText = SharedText.excerpt(coding).text
        let shortlist = await Shortlist.make(
            for: excerptText, in: project, index: index, excluding: Set([code.id].compactMap { $0 }))
        p.fixed("\n\nSHORTLIST OF OTHER CODES:\n")
        shortlist.append(to: &p)
        p.fixed("\nDoes the excerpt still fit the NEW definition?")
        return (p, shortlist)
    }

    func record(_ coding: Coding, verdict: ProposalVerdict, suggested: Code?, reason: String) {
        guard let project = coding.turn?.transcript?.project else { return }
        let proposal = ctx.controller.insertCloud(Proposal.self, project: project, in: ctx.context)
        proposal.coding = coding
        proposal.verdict = verdict
        proposal.suggestedCodeID = suggested?.id
        proposal.reason = reason
        proposal.forRevision = coding.code?.definitionRevision ?? 0
        proposal.createdByCoderID = ctx.coderID
    }
}
