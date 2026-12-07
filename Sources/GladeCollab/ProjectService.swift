import CoreData
import Foundation
import GladeStore

/// Project lifecycle: create, rename, list, delete.
public struct ProjectService {
    let ctx: EditContext

    public init(_ ctx: EditContext) { self.ctx = ctx }

    @discardableResult
    public func create(name: String, policy: ModelPolicy = .onDeviceOnly) throws -> Project {
        let p = ctx.controller.insertCloud(Project.self, project: nil, in: ctx.context)
        p.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Project" : name
        p.modelPolicy = policy
        try ctx.save()
        return p
    }

    public func rename(_ project: Project, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        project.name = trimmed
        try ctx.save()
    }

    /// Any coder may recolor a project; the color syncs with it.
    public func setAccent(_ accent: ProjectAccent, of project: Project) throws {
        guard project.accent != accent else { return }
        project.accent = accent
        try ctx.save()
    }

    /// False for a project someone else shared with this user.
    public func canDelete(_ project: Project) -> Bool { ctx.controller.isOwner(of: project) }

    public func list() -> [Project] {
        ctx.context.fetchAll(Project.self, sort: [NSSortDescriptor(key: "name", ascending: true)])
    }

    /// Deletes the project from every store on this device and from iCloud
    /// through mirroring, including its local raw records and audio. Only the
    /// owner can: a participant deleting a shared project would delete it for
    /// everyone, so they leave the share instead.
    public func delete(_ project: Project) throws {
        guard canDelete(project) else { throw SharingError.notOwner }
        let ids = project.transcripts.compactMap(\.id)
        var audio: [String] = []
        if !ids.isEmpty {
            audio = deleteRawRecords(NSPredicate(format: "transcriptID IN %@", ids))
        }
        ctx.context.delete(project)
        try ctx.save()
        removeAudio(audio)
    }

    /// Deletes one transcript and its local raw records and audio.
    public func delete(_ transcript: Transcript) throws {
        var audio: [String] = []
        if let id = transcript.id {
            audio = deleteRawRecords(NSPredicate(format: "transcriptID == %@", id as CVarArg))
        }
        ctx.context.delete(transcript)
        try ctx.save()
        removeAudio(audio)
    }

    /// Marks the local raw records matching `pred` for deletion and returns the
    /// relative paths of their recordings.
    private func deleteRawRecords(_ pred: NSPredicate) -> [String] {
        var audio: [String] = []
        for m in ctx.context.fetchAll(RawMedia.self, pred) {
            audio.append(m.relativePath)
            ctx.context.delete(m)
        }
        for r in ctx.context.fetchAll(RawTranscript.self, pred) { ctx.context.delete(r) }
        for e in ctx.context.fetchAll(PlaceholderEntry.self, pred) { ctx.context.delete(e) }
        return audio
    }

    /// Removes raw recordings from disk. Call only after the save succeeded, so
    /// a failed save never leaves a `RawMedia` record without its file.
    private func removeAudio(_ relativePaths: [String]) {
        for path in relativePaths where !path.isEmpty {
            try? FileManager.default.removeItem(at: ctx.controller.rawMediaDirectory.appending(path: path))
            RecordingWords.remove(recording: path, in: ctx.controller.rawMediaDirectory)
        }
    }
}
