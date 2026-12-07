import CoreData
import Foundation

/// Reads and writes the single `DeviceSettings` record (never synced).
public struct DeviceSettingsStore {
    let controller: PersistenceController
    let context: NSManagedObjectContext

    public init(controller: PersistenceController, context: NSManagedObjectContext) {
        self.controller = controller
        self.context = context
    }

    /// The settings record, created on first access.
    public func settings() -> DeviceSettings {
        let req = NSFetchRequest<DeviceSettings>(entityName: "DeviceSettings")
        req.fetchLimit = 1
        if let existing = try? context.fetch(req).first { return existing }
        let s = controller.insertLocal(DeviceSettings.self, in: context)
        s.localCoderID = "local-\(UUID().uuidString)"
        try? context.save()
        return s
    }

    public func update(_ change: (DeviceSettings) -> Void) throws {
        let s = settings()
        change(s)
        try context.save()
    }
}
