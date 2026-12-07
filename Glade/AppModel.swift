import CoreData
import Foundation
import GladeAssistant
import GladeCodebook
import GladeCollab
import GladeEmbeddings
import GladeImport
import GladeModels
import GladeStore
import GladeTestSupport
import Observation
import SwiftUI

/// App-wide services: the store, the coder's identity, first-launch assets,
/// the model provider, and the remote-change observer.
@MainActor
@Observable
final class AppModel {
    let controller: PersistenceController
    let identity = CoderIdentity()
    let assets = AssetInstaller()
    let player = TurnPlayer()
    let remoteObserver: RemoteChangeObserver
    private(set) var provider: ModelProvider
    private(set) var embeddingProvider: any EmbeddingProvider = HashingEmbeddingProvider()
    private(set) var startupError: String?
    /// A sharing failure to show (joining, inviting, or leaving a shared project).
    var sharingError: String?
    /// The project a sharing failure came from: its window shows the alert
    /// ("Couldn’t Share “name”"). Nil for joining or leaving, which the
    /// Projects window shows.
    var sharingErrorProject: (id: UUID, name: String)?

    /// Reports a sharing failure in the window it belongs to.
    func reportSharingError(_ message: String, project: Project?) {
        sharingErrorProject = project.flatMap { p in p.id.map { ($0, p.name) } }
        sharingError = message
    }

    func clearSharingError() {
        sharingError = nil
        sharingErrorProject = nil
    }
    /// Bumped when a share is created, changed, joined, or left, so share
    /// buttons and badges re-read it (shares aren't Core Data objects).
    var sharingRevision = 0
    /// Bumped whenever the view context changes, so views re-read Core Data.
    private(set) var changeToken = 0
    /// Bumped by File > New Project; the project list creates one project per
    /// bump, including a bump made just before it opened.
    var newProjectRequest = 0
    var handledNewProjectRequest = 0

    /// iCloud container used when the app is provisioned for CloudKit (Phase 2).
    static let cloudKitContainerID: String? = {
        // Empty in unsigned builds, which lack the iCloud entitlement.
        let id = Bundle.main.object(forInfoDictionaryKey: "GladeCloudKitContainer") as? String
        return id?.isEmpty == false ? id : nil
    }()

    init() {
        let dir = URL.applicationSupportDirectory.appending(path: "Glade", directoryHint: .isDirectory)
        let mode: PersistenceController.Mode =
            if let id = Self.cloudKitContainerID { .cloudKit(directory: dir, containerIdentifier: id) } else {
                .onDisk(directory: dir)
            }
        let controller: PersistenceController
        do {
            controller = try PersistenceController(mode: mode)
        } catch {
            controller = PersistenceController.inMemory()
            startupError = "Glade could not open its data store and is running from memory: \(error.localizedDescription)"
        }
        self.controller = controller
        remoteObserver = RemoteChangeObserver(controller: controller)
        provider = ModelProvider()
        PolicyRegistry.shared.register(controller: controller)
        provider = makeProvider()

        NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextObjectsDidChange, object: controller.viewContext, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.changeToken &+= 1 }
        }
        startRemoteHandlers()
        startSharingHandlers()
    }

    var coderID: String? { identity.coderID }

    func editContext() -> EditContext? {
        guard let coderID else { return nil }
        return EditContext(controller: controller, context: controller.viewContext, coderID: coderID)
    }

    var deviceSettings: DeviceSettingsStore {
        DeviceSettingsStore(controller: controller, context: controller.viewContext)
    }

    private var started = false

    /// Launch tasks: coder identity, then first-launch language assets.
    /// Every window calls this, since macOS may restore a project or
    /// transcript window without the Projects window; only the first call runs.
    func start() async {
        guard !started else { return }
        started = true
        let local = deviceSettings.settings().localCoderID
        await identity.resolve(containerIdentifier: Self.cloudKitContainerID, localCoderID: local)
        refreshParticipantNames()
        await assets.install()
        await assets.installSpeech()
        if assets.isReady, let p = try? ContextualEmbeddingProvider(), p.hasAssets {
            embeddingProvider = p
        }
        remoteObserver.start()
    }

    /// Rebuilds the model provider after device model settings change.
    func refreshProvider() { provider = makeProvider() }

    private func makeProvider() -> ModelProvider {
        let settings = deviceSettings.settings()
        let url = URL(string: settings.outsideModelBaseURL)
        let name = settings.outsideModelName
        let guided = settings.supportsGuidedGeneration
        let timeout = settings.outsideModelTimeout
        return ModelProvider {
            guard let url, !name.isEmpty else { return nil }
            return OutsideModelSettings(baseURL: url, modelName: name, supportsGuidedGeneration: guided, timeout: timeout)
        }
    }

    /// Records arriving from iCloud: relabel codings of merged codes, and
    /// re-anchor items whose offsets no longer match their text. Both writes give
    /// the same result on every device.
    private func startRemoteHandlers() {
        let container = controller.container
        remoteObserver.subscribe { [weak self] changes in
            Task { @MainActor in
                guard let self, let ctx = self.editContext() else { return }
                let moc = container.viewContext
                let codings = changes.codings.compactMap { try? moc.existingObject(with: $0) as? Coding }
                let notes = changes.notes.compactMap { try? moc.existingObject(with: $0) as? Note }
                let turns = changes.turns.compactMap { try? moc.existingObject(with: $0) as? SpeakerTurn }
                _ = try? MergedCodeRemapper(ctx).remap(codings)
                try? Reanchorer(ctx).checkAll(turns: turns, codings: codings, notes: notes)
            }
        }
    }

    // MARK: - Sample project

    /// Loads the bundled synthetic sample project. Its first coder becomes the
    /// current coder; the second appears as a collaborator.
    func loadSampleProject() throws -> Project {
        guard let url = Bundle.main.url(forResource: "sample-project", withExtension: "json"),
            let me = coderID
        else { throw CocoaError(.fileNoSuchFile) }
        let moc = controller.viewContext
        let data = try Data(contentsOf: url)
        var fixture = try JSONDecoder().decode(FixtureProject.self, from: data)
        // Fresh IDs so the sample can be loaded more than once.
        var remap: [UUID: UUID] = [:]
        func fresh(_ id: UUID) -> UUID {
            if let r = remap[id] { return r }
            let n = UUID()
            remap[id] = n
            return n
        }
        let swapCoder = { (c: String) in c == "coder-a" ? me : c }
        fixture.codes = fixture.codes.map { var c = $0; c.id = fresh(c.id); return c }
        fixture.changes = fixture.changes?.map { var c = $0; c.id = fresh(c.id); c.codeID = fresh(c.codeID); c.authorCoderID = swapCoder(c.authorCoderID); return c }
        fixture.transcripts = fixture.transcripts.map { t in
            var t = t
            t.id = fresh(t.id)
            t.turns = t.turns.map { var u = $0; u.id = fresh(u.id); return u }
            return t
        }
        fixture.codings = fixture.codings.map {
            var c = $0
            c.id = fresh(c.id); c.turnID = fresh(c.turnID); c.codeID = fresh(c.codeID); c.coderID = swapCoder(c.coderID)
            return c
        }
        fixture.notes = fixture.notes?.map {
            var n = $0
            n.id = fresh(n.id); n.turnID = fresh(n.turnID); n.authorCoderID = swapCoder(n.authorCoderID)
            return n
        }
        let project = try FixtureLoader.load(fixture, into: controller, context: moc)
        for code in project.codes { code.createdByCoderID = me }
        for t in project.transcripts { t.confirmedByCoderID = me }
        try moc.save()
        identity.registerDisplayName("Coder B (sample)", for: "coder-b")
        return project
    }

    var sampleRecordingURL: URL? { Bundle.main.url(forResource: "sample-recording", withExtension: "wav") }

    /// The local recording record for a transcript this Mac uploaded, if any.
    private func rawMedia(for transcript: Transcript) -> RawMedia? {
        guard let id = transcript.id else { return nil }
        return controller.viewContext.fetchAll(
            RawMedia.self, NSPredicate(format: "transcriptID == %@", id as CVarArg)
        ).first
    }

    /// The local recording for a transcript this Mac uploaded, if any.
    func audioURL(for transcript: Transcript) -> URL? {
        guard let media = rawMedia(for: transcript) else { return nil }
        let url = controller.rawMediaDirectory.appending(path: media.relativePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Word timings

    /// Bumped when a recording's word times are loaded or re-timed, so
    /// transcripts rebuild their sentence timing.
    private(set) var wordsRevision = 0
    /// Transcripts being re-timed from their recording.
    private(set) var retiming: Set<NSManagedObjectID> = []
    @ObservationIgnored private var wordsCache: [String: [WordTiming]] = [:]

    /// The transcriber's word times for a transcript's recording, if they
    /// were kept (imports since word timing) or recovered by re-timing.
    func recordingWords(for transcript: Transcript) -> [WordTiming]? {
        guard let media = rawMedia(for: transcript), !media.relativePath.isEmpty else { return nil }
        if let cached = wordsCache[media.relativePath] { return cached.isEmpty ? nil : cached }
        let words = RecordingWords.read(recording: media.relativePath, in: controller.rawMediaDirectory) ?? []
        wordsCache[media.relativePath] = words
        return words.isEmpty ? nil : words
    }

    /// Transcribes the stored recording again to recover word times, for
    /// interviews imported before Glade kept them. On this Mac only.
    func retime(_ transcript: Transcript) async throws {
        guard let media = rawMedia(for: transcript), audioURL(for: transcript) != nil else { return }
        let id = transcript.objectID
        retiming.insert(id)
        defer { retiming.remove(id) }
        let path = media.relativePath
        let words = try await AudioImporter.retime(recording: path, in: controller.rawMediaDirectory)
        wordsCache[path] = words
        wordsRevision &+= 1
    }

    func hasAudio(_ transcript: Transcript) -> Bool { audioURL(for: transcript) != nil }

    var sampleInterviewURL: URL? { Bundle.main.url(forResource: "sample-interview", withExtension: "txt") }
}
