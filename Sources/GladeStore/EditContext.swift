import CoreData
import Foundation

/// Everything a service needs to write: the controller (for store assignment),
/// the context to write in, and who is acting.
public struct EditContext {
    public let controller: PersistenceController
    public let context: NSManagedObjectContext
    public let coderID: String

    public init(controller: PersistenceController, context: NSManagedObjectContext, coderID: String) {
        self.controller = controller
        self.context = context
        self.coderID = coderID
    }

    public func save() throws {
        if context.hasChanges { try context.save() }
    }
}

/// One turn of a raw (pre-anonymization) transcript, stored as JSON in
/// `RawTranscript.turnsJSON`. Local only.
public struct RawTurn: Codable, Sendable, Equatable {
    public var speakerLabel: String
    public var text: String
    public var startTime: Double?
    public var endTime: Double?

    public init(speakerLabel: String, text: String, startTime: Double? = nil, endTime: Double? = nil) {
        self.speakerLabel = speakerLabel
        self.text = text
        self.startTime = startTime
        self.endTime = endTime
    }
}

// MARK: - Fetch helpers

extension NSManagedObjectContext {
    public func fetchAll<T: NSManagedObject>(
        _ type: T.Type, _ predicate: NSPredicate? = nil, sort: [NSSortDescriptor] = []
    ) -> [T] {
        let req = NSFetchRequest<T>(entityName: T.entity().name ?? String(describing: T.self))
        req.predicate = predicate
        req.sortDescriptors = sort
        return (try? fetch(req)) ?? []
    }

    public func fetchByID<T: NSManagedObject>(_ type: T.Type, _ id: UUID) -> T? {
        fetchAll(type, NSPredicate(format: "id == %@", id as CVarArg)).first
    }
}

extension Project {
    public var orderedTranscripts: [Transcript] {
        transcripts.sorted { ($0.confirmedAt ?? .distantPast) < ($1.confirmedAt ?? .distantPast) }
    }

    /// Codes not merged into another code, sorted by name.
    public var activeCodes: [Code] {
        codes.filter { !$0.isMerged }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func code(id: UUID?) -> Code? {
        guard let id else { return nil }
        return codes.first { $0.id == id }
    }
}

extension NSRange {
    public var end: Int { location + length }
}
