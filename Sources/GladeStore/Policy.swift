import CoreData
import Foundation

public enum PolicyError: Error, Equatable, LocalizedError {
    case notOwner

    public var errorDescription: String? {
        "Only the project owner can change the model policy."
    }
}

/// G13: read and write a project's model policy. Writing is allowed only for the
/// share owner, or when the project is unshared.
public struct PolicyService {
    let controller: PersistenceController

    public init(controller: PersistenceController) { self.controller = controller }

    public func policy(of project: Project) -> ModelPolicy { project.modelPolicy }

    public func canChangePolicy(of project: Project) -> Bool {
        controller.isOwner(of: project) || !controller.isShared(project)
    }

    public func setPolicy(_ policy: ModelPolicy, on project: Project) throws {
        guard canChangePolicy(of: project) else { throw PolicyError.notOwner }
        project.modelPolicy = policy
        try project.managedObjectContext?.save()
    }
}

/// A thread-safe registry the outside-model executor uses to re-read a project's
/// policy right before each request (G5). The app registers a reader at launch.
public final class PolicyRegistry: Sendable {
    public typealias Reader = @Sendable (UUID) -> ModelPolicy?

    public static let shared = PolicyRegistry()

    private let lock = NSLock()
    nonisolated(unsafe) private var reader: Reader?

    public func register(_ reader: @escaping Reader) {
        lock.withLock { self.reader = reader }
    }

    /// Returns the current policy, or `.onDeviceOnly` when unknown (fail closed).
    public func policy(for projectID: UUID) -> ModelPolicy {
        let r = lock.withLock { reader }
        return r?(projectID) ?? .onDeviceOnly
    }

    /// Registers a reader that fetches the policy from the controller's view context.
    public func register(controller: PersistenceController) {
        register { [controller] id in
            let ctx = controller.newBackgroundContext()
            return ctx.performAndWait {
                let req = Project.fetchRequest(id: id)
                return (try? ctx.fetch(req).first)?.modelPolicy
            }
        }
    }
}

extension Project {
    public static func fetchRequest(id: UUID) -> NSFetchRequest<Project> {
        let r = NSFetchRequest<Project>(entityName: "Project")
        r.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        r.fetchLimit = 1
        return r
    }
}
