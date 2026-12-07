import CoreData
import Foundation
import GladeCodebook
import GladeCollab
import GladeStore

/// A Resolve tapped on a disagreement, held until the coder confirms it
/// replaces both coders' codes.
struct PendingResolve: Identifiable {
    let id = UUID()
    let disagreement: Disagreement
    let agreed: Set<Code>
    let coderNames: [String]
}

/// Coding edits that register their inverse on the scene's undo manager.
/// Undo closures capture ids and snapshots, never managed objects, and
/// re-fetch, so they survive sync replacing objects underneath them.
/// Edit Turn Text has no undo on purpose: undoing an edit that removed a
/// missed name would write it back into the shared transcript.
extension WorkspaceModel {
    func applyCode(_ code: Code, to sel: TurnSelection) {
        perform { ctx in
            let coding = try CodingEditor(ctx).create(code: code, turn: sel.turn, range: sel.range)
            if let snap = CodingSnapshot(coding) { registerUndoByRemoving(snap, actionName: "Apply Code") }
        }
    }

    /// Creates a code and applies it; undo removes the coding (the new code stays).
    func createCode(named name: String, andApplyTo sel: TurnSelection) {
        let project = self.project
        perform { ctx in
            let code = try RedefinitionService(ctx).createCode(name: name, definition: "", in: project)
            let coding = try CodingEditor(ctx).create(code: code, turn: sel.turn, range: sel.range)
            if let snap = CodingSnapshot(coding) { registerUndoByRemoving(snap, actionName: "Apply Code") }
        }
    }

    /// Removes a coding: your own right away (undo brings it back); someone
    /// else's only after `confirmPendingRemoval()`.
    func removeCoding(_ coding: Coding) {
        if coding.coderID != coderID {
            pendingRemoval = coding
        } else {
            remove(coding)
        }
    }

    func confirmPendingRemoval() {
        guard let coding = pendingRemoval else { return }
        pendingRemoval = nil
        remove(coding)
    }

    /// Changes a coding's code. When its coder already has that code on the
    /// same text, the change removes the coding instead; undo then restores it.
    func changeCode(_ coding: Coding, to code: Code) {
        guard let snapshot = CodingSnapshot(coding), let fromID = coding.code?.id else { return }
        guard perform({ try CodingEditor($0).changeCode(coding, to: code) }) else { return }
        registerChange(snapshot, from: fromID)
    }

    func renameCode(_ code: Code, to name: String) {
        guard let id = code.id, name != code.name else { return }
        let old = code.name
        guard perform({ try RedefinitionService($0).rename(code, to: name) }) else { return }
        registerRename(codeID: id, from: old, to: name)
    }

    func merge(_ sources: [Code], into target: Code) {
        let sourceIDs = sources.compactMap(\.id)
        guard let targetID = target.id else { return }
        perform { ctx in
            let change = try MergeService(ctx).merge(sources, into: target)
            if let changeID = change.id { registerUnmerge(changeID: changeID, sources: sourceIDs, target: targetID) }
        }
    }

    /// Undoes a merge from Recent Merges. A "Merge Codes" entry left on the
    /// undo stack then does nothing, since the change is already undone.
    func undoMerge(_ change: CodebookChange) {
        perform { try MergeService($0).undo(change) }
    }

    func requestResolve(_ d: Disagreement, agreed: Set<Code>) {
        let names = [d.a.coderID, d.b.coderID].map(displayName)
        pendingResolve = PendingResolve(disagreement: d, agreed: agreed, coderNames: names)
    }

    func confirmPendingResolve() {
        guard let p = pendingResolve else { return }
        pendingResolve = nil
        perform { try ResolutionService($0).resolve(p.disagreement, agreed: p.agreed) }
    }

    /// Clears this workspace's actions from the shared undo stack when it goes away.
    func detachUndo() {
        undoManager?.removeAllActions(withTarget: self)
    }

    // MARK: Inverses

    private func remove(_ coding: Coding) {
        let snap = CodingSnapshot(coding)
        perform { ctx in
            try CodingEditor(ctx).remove(coding)
            if let snap { registerUndoByRestoring(snap, actionName: "Remove Coding") }
        }
    }

    private func registerUndoByRemoving(_ snap: CodingSnapshot, actionName: String) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.perform { ctx in
                    guard let c = ctx.context.fetchByID(Coding.self, snap.id), !c.isDeleted else { return }
                    let current = CodingSnapshot(c) ?? snap
                    try CodingEditor(ctx).remove(c)
                    model.registerUndoByRestoring(current, actionName: actionName)
                }
            }
        }
        um.setActionName(actionName)
    }

    private func registerUndoByRestoring(_ snap: CodingSnapshot, actionName: String) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.perform { ctx in
                    try CodingEditor(ctx).restore(snap)
                    model.registerUndoByRemoving(snap, actionName: actionName)
                }
            }
        }
        um.setActionName(actionName)
    }

    private func registerChange(_ before: CodingSnapshot, from: UUID) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                if let c = model.app.controller.viewContext.fetchByID(Coding.self, before.id), !c.isDeleted {
                    // Relabelled: label it back (which registers the redo).
                    guard let code = model.project.code(id: from) else { return }
                    model.changeCode(c, to: code)
                } else {
                    // The change removed it (a duplicate of a code already on
                    // the text): bring it back as it was.
                    model.perform { ctx in
                        try CodingEditor(ctx).restore(before)
                        model.registerUndoByRemoving(before, actionName: "Change Code")
                    }
                }
            }
        }
        um.setActionName("Change Code")
    }

    private func registerRename(codeID: UUID, from: String, to: String) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                guard let code = model.project.code(id: codeID) else { return }
                model.renameCode(code, to: from)
            }
        }
        um.setActionName("Rename Code")
    }

    private func registerUnmerge(changeID: UUID, sources: [UUID], target: UUID) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                // Already undone from Recent Merges: nothing left to do.
                guard let change = model.app.controller.viewContext.fetchByID(CodebookChange.self, changeID),
                    !change.undone
                else { return }
                // Redo only if the merge really came undone (it's refused once
                // a merged coding has been edited).
                if model.perform({ try MergeService($0).undo(change) }) {
                    model.registerRemerge(sources: sources, target: target)
                }
            }
        }
        um.setActionName("Merge Codes")
    }

    private func registerRemerge(sources: [UUID], target: UUID) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                let codes = sources.compactMap { model.project.code(id: $0) }
                guard let t = model.project.code(id: target), !codes.isEmpty else { return }
                model.merge(codes, into: t)
            }
        }
        um.setActionName("Merge Codes")
    }
}
