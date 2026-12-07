import CoreData
import Foundation

public enum StoreAssignmentError: Error, Equatable {
    case wrongStore(entity: String, configuration: String)
    case missingProject(entity: String)
}

/// The only way modules insert records. A record in the wrong store is the main
/// way data could leak to iCloud in this design (G5), so every insert decides
/// its store here and, in debug builds and tests, checks it.
extension PersistenceController {
    /// Inserts a cloud entity into the store that holds `project`.
    /// Pass `project: nil` only for a new `Project`, which goes to the private store.
    public func insertCloud<T: NSManagedObject>(
        _ type: T.Type, project: Project?, in context: NSManagedObjectContext
    ) -> T {
        let name = T.entity().name ?? String(describing: T.self)
        precondition(GladeModel.isCloudEntity(name), "\(name) is not a cloud entity")
        let store: NSPersistentStore
        if let project {
            store = self.store(for: project)
        } else {
            precondition(name == "Project", "Only Project may be inserted without a project")
            store = privateStore
        }
        let object = T(context: context)
        context.assign(object, to: store)
        assertConfiguration(of: object, in: store)
        return object
    }

    /// Inserts a local entity into the never-synced local store.
    public func insertLocal<T: NSManagedObject>(_ type: T.Type, in context: NSManagedObjectContext) -> T {
        let name = T.entity().name ?? String(describing: T.self)
        precondition(!GladeModel.isCloudEntity(name), "\(name) is not a local entity")
        let object = T(context: context)
        context.assign(object, to: localStore)
        assertConfiguration(of: object, in: localStore)
        return object
    }

    /// Checks that a store's configuration matches the entity's configuration.
    public static func check(entityName: String, storeConfiguration: String?) throws {
        let expected = GladeModel.isCloudEntity(entityName)
            ? GladeModel.cloudConfiguration : GladeModel.localConfiguration
        guard storeConfiguration == expected else {
            throw StoreAssignmentError.wrongStore(entity: entityName, configuration: storeConfiguration ?? "nil")
        }
    }

    private func assertConfiguration(of object: NSManagedObject, in store: NSPersistentStore) {
        #if DEBUG
            do {
                try Self.check(entityName: object.entity.name ?? "", storeConfiguration: store.configurationName)
            } catch {
                assertionFailure("StoreAssignment: \(error)")
            }
        #endif
    }
}
