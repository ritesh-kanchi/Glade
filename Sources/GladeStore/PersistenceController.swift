import CloudKit
import CoreData
import Foundation
import os

/// Decides where data lives. Three stores share one container:
/// - `local`: the `Local` configuration. Never attached to iCloud; excluded from backup.
/// - `private`: the `Cloud` configuration; projects this user created.
/// - `shared`: the `Cloud` configuration; projects shared with this user.
///
/// In `.cloudKit` mode the private and shared stores mirror to iCloud. In
/// `.onDisk` mode (no iCloud container configured) they are ordinary SQLite
/// files, so the app works unshared. `.inMemory` is for tests and the harness.
public final class PersistenceController: @unchecked Sendable {
    public enum Mode: Sendable, Equatable {
        case inMemory
        case onDisk(directory: URL)
        case cloudKit(directory: URL, containerIdentifier: String)
    }

    public static let transactionAuthor = "glade-local"
    private static let log = Logger(subsystem: "edu.glade", category: "store")

    public let container: NSPersistentContainer
    public let mode: Mode
    public private(set) var localStore: NSPersistentStore!
    public private(set) var privateStore: NSPersistentStore!
    public private(set) var sharedStore: NSPersistentStore!
    /// Folder holding raw audio. Never synced; excluded from backup.
    public let rawMediaDirectory: URL

    public var viewContext: NSManagedObjectContext { container.viewContext }

    public init(mode: Mode) throws {
        self.mode = mode
        let model = GladeModel.shared

        switch mode {
        case .inMemory:
            container = NSPersistentContainer(name: "Glade", managedObjectModel: model)
            rawMediaDirectory = FileManager.default.temporaryDirectory
                .appending(path: "glade-raw-\(UUID().uuidString)", directoryHint: .isDirectory)
        case .onDisk(let dir), .cloudKit(let dir, _):
            container = NSPersistentCloudKitContainer(name: "Glade", managedObjectModel: model)
            rawMediaDirectory = dir.appending(path: "RawMedia", directoryHint: .isDirectory)
        }
        try FileManager.default.createDirectory(at: rawMediaDirectory, withIntermediateDirectories: true)

        let descriptions = Self.descriptions(for: mode)
        container.persistentStoreDescriptions = descriptions

        var loadError: Error?
        container.loadPersistentStores { _, error in
            if let error { loadError = error }
        }
        if let loadError { throw loadError }

        let coordinator = container.persistentStoreCoordinator
        for store in coordinator.persistentStores {
            if store.url == descriptions[0].url {
                localStore = store
            } else if store.url == descriptions[1].url {
                privateStore = store
            } else {
                sharedStore = store
            }
        }

        let ctx = container.viewContext
        ctx.automaticallyMergesChangesFromParent = true
        ctx.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        ctx.transactionAuthor = Self.transactionAuthor
        ctx.undoManager = nil

        if case .inMemory = mode {} else {
            Self.excludeFromBackup(descriptions[0].url)
            Self.excludeFromBackup(rawMediaDirectory)
        }

        if case .cloudKit = mode, ProcessInfo.processInfo.arguments.contains("-initializeCloudKitSchema"),
            let ck = container as? NSPersistentCloudKitContainer
        {
            try ck.initializeCloudKitSchema(options: [])
        }
    }

    /// In-memory controller for tests and the harness.
    public static func inMemory() -> PersistenceController {
        // In-memory setup cannot fail short of a programming error.
        // swiftlint:disable:next force_try
        try! PersistenceController(mode: .inMemory)
    }

    private static func descriptions(for mode: Mode) -> [NSPersistentStoreDescription] {
        func make(_ url: URL, _ config: String, inMemory: Bool) -> NSPersistentStoreDescription {
            let d = NSPersistentStoreDescription(url: url)
            d.configuration = config
            d.type = inMemory ? NSInMemoryStoreType : NSSQLiteStoreType
            d.shouldAddStoreAsynchronously = false
            d.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            d.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
            if !inMemory { d.setOption(migrationManager(), forKey: NSPersistentStoreStagedMigrationManagerOptionKey) }
            return d
        }

        switch mode {
        case .inMemory:
            let id = UUID().uuidString
            return [
                make(URL(filePath: "/dev/null/glade-local-\(id)"), GladeModel.localConfiguration, inMemory: true),
                make(URL(filePath: "/dev/null/glade-private-\(id)"), GladeModel.cloudConfiguration, inMemory: true),
                make(URL(filePath: "/dev/null/glade-shared-\(id)"), GladeModel.cloudConfiguration, inMemory: true),
            ]
        case .onDisk(let dir):
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return [
                make(dir.appending(path: "Local.sqlite"), GladeModel.localConfiguration, inMemory: false),
                make(dir.appending(path: "Private.sqlite"), GladeModel.cloudConfiguration, inMemory: false),
                make(dir.appending(path: "Shared.sqlite"), GladeModel.cloudConfiguration, inMemory: false),
            ]
        case .cloudKit(let dir, let containerID):
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let local = make(dir.appending(path: "Local.sqlite"), GladeModel.localConfiguration, inMemory: false)
            // The local store never receives cloudKitContainerOptions.
            let priv = make(dir.appending(path: "Private.sqlite"), GladeModel.cloudConfiguration, inMemory: false)
            let privOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: containerID)
            privOptions.databaseScope = .private
            priv.cloudKitContainerOptions = privOptions
            let shared = make(dir.appending(path: "Shared.sqlite"), GladeModel.cloudConfiguration, inMemory: false)
            let sharedOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: containerID)
            sharedOptions.databaseScope = .shared
            shared.cloudKitContainerOptions = sharedOptions
            return [local, priv, shared]
        }
    }

    /// Lightweight-migrates a store written by an older app through each
    /// later model version. Each step only adds attributes with defaults, which
    /// CloudKit mirroring also accepts. Add a stage with every new `GladeModel.Version`.
    static func migrationManager() -> NSStagedMigrationManager {
        func ref(_ v: GladeModel.Version) -> NSManagedObjectModelReference {
            let m = GladeModel.model(v)
            // A model becomes immutable once a coordinator uses it; only then is its checksum stable.
            _ = NSPersistentStoreCoordinator(managedObjectModel: m)
            return NSManagedObjectModelReference(model: m, versionChecksum: m.versionChecksum)
        }
        let versions = GladeModel.Version.allCases
        let stages = zip(versions, versions.dropFirst()).map { from, to in
            let stage = NSCustomMigrationStage(migratingFrom: ref(from), to: ref(to))
            stage.label = "v\(from.rawValue) to v\(to.rawValue)"
            return stage
        }
        return NSStagedMigrationManager(stages)
    }

    private static func excludeFromBackup(_ url: URL?) {
        guard var url else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do { try url.setResourceValues(values) } catch {
            log.error("Could not exclude from backup: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// The store that holds a project's records (private if this user owns it, shared otherwise).
    public func store(for project: Project) -> NSPersistentStore {
        project.objectID.persistentStore ?? privateStore
    }

    /// True when the current user created the project (it lives in their private store).
    public func isOwner(of project: Project) -> Bool {
        store(for: project) === privateStore
    }

    /// True when the project is shared with others. Phase 2 replaces this with a CKShare lookup.
    public func isShared(_ project: Project) -> Bool {
        if store(for: project) === sharedStore { return true }
        guard case .cloudKit = mode, let ck = container as? NSPersistentCloudKitContainer,
            let shares = try? ck.fetchShares(matching: [project.objectID])
        else { return false }
        return !shares.isEmpty
    }

    /// Creates a background context that writes with the Glade transaction author.
    public func newBackgroundContext() -> NSManagedObjectContext {
        let ctx = container.newBackgroundContext()
        ctx.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        ctx.transactionAuthor = Self.transactionAuthor
        return ctx
    }
}
