import CoreData
import Foundation
import Testing

@testable import GladeStore

/// Stores written by an older app open in the current one with their data intact.
@Suite struct MigrationTests {
    /// Writes the three on-disk stores the way a v1 app did, with one project
    /// (cloud store) and one placeholder (local store).
    private func writeV1Stores(in dir: URL, projectID: UUID) throws {
        let model = GladeModel.model(.v1)
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        for (file, config) in [
            ("Local.sqlite", GladeModel.localConfiguration), ("Private.sqlite", GladeModel.cloudConfiguration),
            ("Shared.sqlite", GladeModel.cloudConfiguration),
        ] {
            _ = try coordinator.addPersistentStore(
                type: .sqlite, configuration: config, at: dir.appending(path: file),
                options: [NSPersistentHistoryTrackingKey: true])
        }
        let ctx = NSManagedObjectContext(.mainQueue)
        ctx.persistentStoreCoordinator = coordinator
        let project = NSEntityDescription.insertNewObject(forEntityName: "Project", into: ctx)
        project.setValue(projectID, forKey: "id")
        project.setValue("Old Project", forKey: "name")
        project.setValue(ModelPolicy.codebookOnly.rawValue, forKey: "modelPolicyRaw")
        let placeholder = NSEntityDescription.insertNewObject(forEntityName: "PlaceholderEntry", into: ctx)
        placeholder.setValue(UUID(), forKey: "id")
        placeholder.setValue("[PERSON 1]", forKey: "placeholder")
        try ctx.save()
        for store in coordinator.persistentStores { try coordinator.remove(store) }
    }

    @Test func v1StoresOpenWithDataIntactAndDefaultAccent() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "glade-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        try writeV1Stores(in: dir, projectID: id)

        do {
            let c = try PersistenceController(mode: .onDisk(directory: dir))
            let project = try #require(try c.viewContext.fetch(Project.fetchRequest(id: id)).first)
            #expect(project.name == "Old Project")
            #expect(project.modelPolicy == .codebookOnly)
            #expect(project.accent == .glade)
            let placeholders = try c.viewContext.fetch(NSFetchRequest<PlaceholderEntry>(entityName: "PlaceholderEntry"))
            #expect(placeholders.map(\.placeholder) == ["[PERSON 1]"])

            project.accent = .orange
            try c.viewContext.save()
            for store in c.container.persistentStoreCoordinator.persistentStores {
                try c.container.persistentStoreCoordinator.remove(store)
            }
        }

        // Migrated stores reopen without migrating again, keeping the new value.
        let reopened = try PersistenceController(mode: .onDisk(directory: dir))
        let project = try #require(try reopened.viewContext.fetch(Project.fetchRequest(id: id)).first)
        #expect(project.accent == .orange)
    }

    @Test func unknownAccentReadsAsDefault() {
        let c = PersistenceController.inMemory()
        let p = Project(context: c.viewContext)
        #expect(p.accent == .glade)
        p.accentColorRaw = "chartreuse"
        #expect(p.accent == .glade)
    }

    @Test func everyVersionStepIsAMigrationStage() {
        let manager = PersistenceController.migrationManager()
        #expect(manager.stages.count == GladeModel.Version.allCases.count - 1)
    }
}
