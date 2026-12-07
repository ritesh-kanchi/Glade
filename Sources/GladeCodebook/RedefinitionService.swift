import CoreData
import Foundation
import GladeStore

public enum CodebookError: Error, Equatable, LocalizedError {
    case emptyName
    case duplicateName

    public var errorDescription: String? {
        switch self {
        case .emptyName: "A code needs a name."
        case .duplicateName: "A code with this name already exists."
        }
    }
}

/// Creating codes, renaming them, and saving definitions (G11).
public struct RedefinitionService {
    let ctx: EditContext

    public init(_ ctx: EditContext) { self.ctx = ctx }

    @discardableResult
    public func createCode(name: String, definition: String, in project: Project) throws -> Code {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CodebookError.emptyName }
        if project.activeCodes.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            throw CodebookError.duplicateName
        }
        let code = ctx.controller.insertCloud(Code.self, project: project, in: ctx.context)
        code.name = trimmed
        code.definition = definition
        code.createdByCoderID = ctx.coderID
        code.project = project
        try ctx.save()
        return code
    }

    public func rename(_ code: Code, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CodebookError.emptyName }
        code.name = trimmed
        try ctx.save()
    }

    /// Saves a new definition. A normal save increments `definitionRevision` and
    /// writes a `CodebookChange`, which puts every coding with this code in the
    /// review queue (by query; no queue records are written). "Clarification
    /// only" saves the wording without queuing anything.
    @discardableResult
    public func redefine(_ code: Code, to newDefinition: String, clarificationOnly: Bool) throws -> CodebookChange? {
        guard newDefinition != code.definition else { return nil }
        if clarificationOnly {
            code.definition = newDefinition
            try ctx.save()
            return nil
        }
        guard let project = code.project else { return nil }
        let old = code.definition
        code.definition = newDefinition
        code.definitionRevision += 1
        let change = ctx.controller.insertCloud(CodebookChange.self, project: project, in: ctx.context)
        change.kind = .redefine
        change.codeID = code.id
        change.revision = code.definitionRevision
        change.oldDefinition = old
        change.newDefinition = newDefinition
        change.authorCoderID = ctx.coderID
        change.project = project
        try ctx.save()
        return change
    }

    /// The definition a coding at `revision` was last reviewed against.
    public static func definition(of code: Code, atRevision revision: Int64) -> String? {
        if revision >= code.definitionRevision { return code.definition }
        guard let project = code.project else { return nil }
        let change = project.changes.first {
            $0.kind == .redefine && $0.codeID == code.id && $0.revision == revision + 1
        }
        return change?.oldDefinition
    }

    /// The redefinition change that moved `code` from `revision` to `revision + 1`.
    public static func change(of code: Code, from revision: Int64) -> CodebookChange? {
        code.project?.changes.first {
            $0.kind == .redefine && $0.codeID == code.id && $0.revision == revision + 1
        }
    }

    /// The most recent redefinition of `code`.
    public static func latestChange(of code: Code) -> CodebookChange? {
        code.project?.changes.filter { $0.kind == .redefine && $0.codeID == code.id }
            .max { $0.revision < $1.revision }
    }
}
