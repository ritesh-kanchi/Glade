import CoreData
import Foundation

// MARK: - Enums stored as strings

public enum ModelPolicy: String, CaseIterable, Sendable, Codable {
    case onDeviceOnly, codebookOnly, outsideModelAllowed
}

public enum SpeakerRole: String, CaseIterable, Sendable, Codable {
    case interviewer, interviewee, other
}

public enum CodebookChangeKind: String, Sendable, Codable {
    case merge, redefine
}

public enum ProposalVerdict: String, Sendable, Codable {
    case stillFits, noLongerFits, modelDeclined
}

public enum PlaceholderCategory: String, CaseIterable, Sendable, Codable {
    case person, place, organization, other

    /// Priority used when overlapping flags are merged: lower wins.
    public var priority: Int {
        switch self {
        case .person: 0
        case .place: 1
        case .organization: 2
        case .other: 3
        }
    }
}

public enum ViewMode: String, Sendable, Codable {
    case individual, all
}

/// A project's accent color. Any coder can change it, and it syncs with the
/// project. The apps map each case to a color; an unknown value (written by a
/// newer app) reads as `.glade`.
public enum ProjectAccent: String, CaseIterable, Sendable, Codable, Identifiable {
    case glade, blue, indigo, purple, pink, red, orange, yellow, teal, graphite

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .glade: "Glade Green"
        default: rawValue.capitalized
        }
    }
}

// MARK: - Cloud entities (mirrored to iCloud)

@objc(Project)
public final class Project: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var name: String
    @NSManaged public var modelPolicyRaw: String
    @NSManaged public var accentColorRaw: String
    @NSManaged public var transcripts: Set<Transcript>
    @NSManaged public var codes: Set<Code>
    @NSManaged public var changes: Set<CodebookChange>
    @NSManaged public var resolutions: Set<DisagreementResolution>
    @NSManaged public var removals: Set<CodingRemoval>

    public var modelPolicy: ModelPolicy {
        get { ModelPolicy(rawValue: modelPolicyRaw) ?? .onDeviceOnly }
        set { modelPolicyRaw = newValue.rawValue }
    }

    public var accent: ProjectAccent {
        get { ProjectAccent(rawValue: accentColorRaw) ?? .glade }
        set { accentColorRaw = newValue.rawValue }
    }
}

@objc(Transcript)
public final class Transcript: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var title: String
    @NSManaged public var confirmedAt: Date?
    @NSManaged public var confirmedByCoderID: String
    @NSManaged public var project: Project?
    @NSManaged public var turns: Set<SpeakerTurn>

    public var orderedTurns: [SpeakerTurn] { turns.sorted { $0.index < $1.index } }
}

@objc(SpeakerTurn)
public final class SpeakerTurn: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var index: Int64
    @NSManaged public var speakerRoleRaw: String
    @NSManaged public var speakerLabel: String
    @NSManaged public var startTime: Double
    @NSManaged public var endTime: Double
    /// Only `TurnEditService` (GladeCodebook) and `Publisher` (GladeAnonymize) may write this.
    @NSManaged public var text: String
    @NSManaged public var textRevision: Int64
    @NSManaged public var transcript: Transcript?
    @NSManaged public var codings: Set<Coding>
    @NSManaged public var notes: Set<Note>

    public var speakerRole: SpeakerRole {
        get { SpeakerRole(rawValue: speakerRoleRaw) ?? .interviewer }
        set { speakerRoleRaw = newValue.rawValue }
    }
}

@objc(Code)
public final class Code: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var name: String
    @NSManaged public var definition: String
    @NSManaged public var definitionRevision: Int64
    @NSManaged public var createdByCoderID: String
    @NSManaged public var mergedIntoCodeID: UUID?
    @NSManaged public var project: Project?
    @NSManaged public var codings: Set<Coding>

    public var isMerged: Bool { mergedIntoCodeID != nil }
}

@objc(Coding)
public final class Coding: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var coderID: String
    @NSManaged public var lastEditedByCoderID: String
    @NSManaged public var lastEditedAt: Date?
    @NSManaged public var startOffset: Int64
    @NSManaged public var endOffset: Int64
    @NSManaged public var quotedText: String
    @NSManaged public var seenRevision: Int64
    @NSManaged public var createdAt: Date?
    @NSManaged public var needsReanchor: Bool
    @NSManaged public var turn: SpeakerTurn?
    @NSManaged public var code: Code?
    @NSManaged public var suggestions: Set<Proposal>

    public var range: NSRange { NSRange(location: Int(startOffset), length: Int(endOffset - startOffset)) }
    public var isQueued: Bool { (code?.definitionRevision ?? 0) > seenRevision }
}

@objc(Note)
public final class Note: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var startOffset: Int64
    @NSManaged public var endOffset: Int64
    @NSManaged public var quotedText: String
    @NSManaged public var body: String
    @NSManaged public var authorCoderID: String
    @NSManaged public var lastEditedByCoderID: String
    @NSManaged public var createdAt: Date?
    @NSManaged public var lastEditedAt: Date?
    @NSManaged public var needsReanchor: Bool
    @NSManaged public var turn: SpeakerTurn?

    public var range: NSRange { NSRange(location: Int(startOffset), length: Int(endOffset - startOffset)) }
}

@objc(CodebookChange)
public final class CodebookChange: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var kindRaw: String
    @NSManaged public var codeID: UUID?
    @NSManaged public var revision: Int64
    @NSManaged public var authorCoderID: String
    @NSManaged public var createdAt: Date?
    @NSManaged public var oldDefinition: String
    @NSManaged public var newDefinition: String
    @NSManaged public var undoPayload: Data?
    @NSManaged public var undone: Bool
    @NSManaged public var project: Project?

    public var kind: CodebookChangeKind {
        get { CodebookChangeKind(rawValue: kindRaw) ?? .merge }
        set { kindRaw = newValue.rawValue }
    }
}

@objc(Proposal)
public final class Proposal: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var verdictRaw: String
    @NSManaged public var suggestedCodeID: UUID?
    @NSManaged public var reason: String
    @NSManaged public var forRevision: Int64
    @NSManaged public var createdByCoderID: String
    @NSManaged public var createdAt: Date?
    @NSManaged public var coding: Coding?

    public var verdict: ProposalVerdict {
        get { ProposalVerdict(rawValue: verdictRaw) ?? .stillFits }
        set { verdictRaw = newValue.rawValue }
    }
}

@objc(DisagreementResolution)
public final class DisagreementResolution: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var turnID: UUID?
    @NSManaged public var agreedCodeIDs: Data?
    @NSManaged public var coderIDs: Data?
    @NSManaged public var resolvedByCoderID: String
    @NSManaged public var resolvedAt: Date?
    @NSManaged public var note: String
    @NSManaged public var project: Project?
}

@objc(CodingRemoval)
public final class CodingRemoval: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var codingID: UUID?
    @NSManaged public var codeID: UUID?
    @NSManaged public var turnID: UUID?
    @NSManaged public var startOffset: Int64
    @NSManaged public var endOffset: Int64
    @NSManaged public var creatorCoderID: String
    @NSManaged public var removedByCoderID: String
    @NSManaged public var removedAt: Date?
    @NSManaged public var project: Project?
}

// MARK: - Local entities (never attached to iCloud)

@objc(RawMedia)
public final class RawMedia: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var transcriptID: UUID?
    @NSManaged public var relativePath: String
    @NSManaged public var duration: Double
}

@objc(RawTranscript)
public final class RawTranscript: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var transcriptID: UUID?
    @NSManaged public var turnsJSON: Data?
}

@objc(PlaceholderEntry)
public final class PlaceholderEntry: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var transcriptID: UUID?
    @NSManaged public var placeholder: String
    @NSManaged public var categoryRaw: String
    @NSManaged public var originalText: String

    public var category: PlaceholderCategory {
        get { PlaceholderCategory(rawValue: categoryRaw) ?? .person }
        set { categoryRaw = newValue.rawValue }
    }
}

@objc(AgentRunLog)
public final class AgentRunLog: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var codeID: UUID?
    @NSManaged public var revision: Int64
    @NSManaged public var model: String
    @NSManaged public var startedAt: Date?
    @NSManaged public var endedAt: Date?
    @NSManaged public var itemsAnnotated: Int64
    @NSManaged public var stopReason: String
}

@objc(DeviceSettings)
public final class DeviceSettings: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var outsideModelBaseURL: String
    @NSManaged public var outsideModelName: String
    @NSManaged public var supportsGuidedGeneration: Bool
    @NSManaged public var capabilitiesTestedAt: Date?
    /// Request timeout for the outside model, in seconds (local, never synced).
    @NSManaged public var outsideModelTimeout: Double
    @NSManaged public var viewModeRaw: String
    @NSManaged public var localCoderID: String

    public var viewMode: ViewMode {
        get { ViewMode(rawValue: viewModeRaw) ?? .individual }
        set { viewModeRaw = newValue.rawValue }
    }
}

// MARK: - Insertion-time defaults

/// Entities whose `id` and timestamps are filled on insert.
protocol InsertDefaults: NSManagedObject {}

extension NSManagedObject {
    @objc func gladeAwakeFromInsert() {
        if entity.attributesByName["id"] != nil, value(forKey: "id") == nil {
            setPrimitiveValue(UUID(), forKey: "id")
        }
        let now = Date()
        for key in ["createdAt", "lastEditedAt", "startedAt", "resolvedAt", "removedAt"]
        where entity.attributesByName[key] != nil && value(forKey: key) == nil {
            setPrimitiveValue(now, forKey: key)
        }
    }
}

extension Project { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension Transcript { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension SpeakerTurn { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension Code { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension Coding { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension Note { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension CodebookChange { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension Proposal { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension DisagreementResolution {
    override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() }
}
extension CodingRemoval { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension RawMedia { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension RawTranscript { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension PlaceholderEntry { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension AgentRunLog { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }
extension DeviceSettings { override public func awakeFromInsert() { super.awakeFromInsert(); gladeAwakeFromInsert() } }

// MARK: - Model builder

public enum GladeModel {
    public static let cloudConfiguration = "Cloud"
    public static let localConfiguration = "Local"

    public static let cloudEntityNames: Set<String> = [
        "Project", "Transcript", "SpeakerTurn", "Code", "Coding", "Note",
        "CodebookChange", "Proposal", "DisagreementResolution", "CodingRemoval",
    ]
    public static let localEntityNames: Set<String> = [
        "RawMedia", "RawTranscript", "PlaceholderEntry", "AgentRunLog", "DeviceSettings",
    ]
    /// Attributes stored as CloudKit encrypted fields.
    public static let encryptedAttributes: Set<String> = [
        "SpeakerTurn.text", "Note.body", "Coding.quotedText", "Proposal.reason",
    ]

    /// The single model instance. Core Data requires one model per process when
    /// entity classes are shared, otherwise entity lookup becomes ambiguous.
    nonisolated(unsafe) public static let shared: NSManagedObjectModel = build()

    /// Every shape the model has had, oldest first. The model is built in
    /// code, so Core Data can't find old versions in the bundle by itself;
    /// `PersistenceController` hands them to a staged migration instead.
    public enum Version: Int, CaseIterable, Sendable {
        /// The initial schema.
        case v1 = 1
        /// Adds `Project.accentColorRaw`.
        case v2
    }

    public static let currentVersion = Version.allCases.last!

    /// One version of the model. Old versions are for migration only: their
    /// entities use plain `NSManagedObject`, so they never claim the app's
    /// classes (which would make entity lookup ambiguous).
    public static func model(_ version: Version) -> NSManagedObjectModel {
        version == currentVersion ? shared : build(version: version, classes: false)
    }

    public static func isCloudEntity(_ name: String) -> Bool { cloudEntityNames.contains(name) }

    // swiftlint:disable:next function_body_length
    static func build(version: Version = currentVersion, classes: Bool = true) -> NSManagedObjectModel {
        let b = Builder(classes: classes)

        let project = b.entity("Project", Project.self) {
            $0.uuid("id"); $0.string("name"); $0.string("modelPolicyRaw", ModelPolicy.onDeviceOnly.rawValue)
            if version.rawValue >= Version.v2.rawValue { $0.string("accentColorRaw", ProjectAccent.glade.rawValue) }
        }
        let transcript = b.entity("Transcript", Transcript.self) {
            $0.uuid("id"); $0.string("title"); $0.date("confirmedAt"); $0.string("confirmedByCoderID")
        }
        let turn = b.entity("SpeakerTurn", SpeakerTurn.self) {
            $0.uuid("id"); $0.int("index"); $0.string("speakerRoleRaw", SpeakerRole.interviewer.rawValue)
            $0.string("speakerLabel"); $0.double("startTime"); $0.double("endTime")
            $0.string("text", encrypted: true); $0.int("textRevision")
        }
        let code = b.entity("Code", Code.self) {
            $0.uuid("id"); $0.string("name"); $0.string("definition"); $0.int("definitionRevision")
            $0.string("createdByCoderID"); $0.uuid("mergedIntoCodeID")
        }
        let coding = b.entity("Coding", Coding.self) {
            $0.uuid("id"); $0.string("coderID"); $0.string("lastEditedByCoderID"); $0.date("lastEditedAt")
            $0.int("startOffset"); $0.int("endOffset"); $0.string("quotedText", encrypted: true)
            $0.int("seenRevision"); $0.date("createdAt"); $0.bool("needsReanchor")
        }
        let note = b.entity("Note", Note.self) {
            $0.uuid("id"); $0.int("startOffset"); $0.int("endOffset"); $0.string("quotedText")
            $0.string("body", encrypted: true); $0.string("authorCoderID"); $0.string("lastEditedByCoderID")
            $0.date("createdAt"); $0.date("lastEditedAt"); $0.bool("needsReanchor")
        }
        let change = b.entity("CodebookChange", CodebookChange.self) {
            $0.uuid("id"); $0.string("kindRaw", CodebookChangeKind.merge.rawValue); $0.uuid("codeID")
            $0.int("revision"); $0.string("authorCoderID"); $0.date("createdAt")
            $0.string("oldDefinition"); $0.string("newDefinition"); $0.binary("undoPayload"); $0.bool("undone")
        }
        let proposal = b.entity("Proposal", Proposal.self) {
            $0.uuid("id"); $0.string("verdictRaw", ProposalVerdict.stillFits.rawValue); $0.uuid("suggestedCodeID")
            $0.string("reason", encrypted: true); $0.int("forRevision"); $0.string("createdByCoderID")
            $0.date("createdAt")
        }
        let resolution = b.entity("DisagreementResolution", DisagreementResolution.self) {
            $0.uuid("id"); $0.uuid("turnID"); $0.binary("agreedCodeIDs"); $0.binary("coderIDs")
            $0.string("resolvedByCoderID"); $0.date("resolvedAt"); $0.string("note")
        }
        let removal = b.entity("CodingRemoval", CodingRemoval.self) {
            $0.uuid("id"); $0.uuid("codingID"); $0.uuid("codeID"); $0.uuid("turnID")
            $0.int("startOffset"); $0.int("endOffset"); $0.string("creatorCoderID")
            $0.string("removedByCoderID"); $0.date("removedAt")
        }

        let rawMedia = b.entity("RawMedia", RawMedia.self) {
            $0.uuid("id"); $0.uuid("transcriptID"); $0.string("relativePath"); $0.double("duration")
        }
        let rawTranscript = b.entity("RawTranscript", RawTranscript.self) {
            $0.uuid("id"); $0.uuid("transcriptID"); $0.binary("turnsJSON")
        }
        let placeholder = b.entity("PlaceholderEntry", PlaceholderEntry.self) {
            $0.uuid("id"); $0.uuid("transcriptID"); $0.string("placeholder")
            $0.string("categoryRaw", PlaceholderCategory.person.rawValue); $0.string("originalText")
        }
        let runLog = b.entity("AgentRunLog", AgentRunLog.self) {
            $0.uuid("id"); $0.uuid("codeID"); $0.int("revision"); $0.string("model")
            $0.date("startedAt"); $0.date("endedAt"); $0.int("itemsAnnotated"); $0.string("stopReason")
        }
        let settings = b.entity("DeviceSettings", DeviceSettings.self) {
            $0.uuid("id"); $0.string("outsideModelBaseURL"); $0.string("outsideModelName")
            $0.bool("supportsGuidedGeneration"); $0.date("capabilitiesTestedAt"); $0.double("outsideModelTimeout")
            $0.string("viewModeRaw", ViewMode.individual.rawValue); $0.string("localCoderID")
        }

        // Relationships (all optional, all with inverses; no Deny rule).
        b.toMany(project, "transcripts", transcript, "project", cascade: true)
        b.toMany(project, "codes", code, "project", cascade: true)
        b.toMany(project, "changes", change, "project", cascade: true)
        b.toMany(project, "resolutions", resolution, "project", cascade: true)
        b.toMany(project, "removals", removal, "project", cascade: true)
        b.toMany(transcript, "turns", turn, "transcript", cascade: true)
        b.toMany(turn, "codings", coding, "turn", cascade: true)
        b.toMany(turn, "notes", note, "turn", cascade: true)
        b.toMany(code, "codings", coding, "code", cascade: false)
        b.toMany(coding, "suggestions", proposal, "coding", cascade: true)

        let model = NSManagedObjectModel()
        let cloud = [project, transcript, turn, code, coding, note, change, proposal, resolution, removal]
        let local = [rawMedia, rawTranscript, placeholder, runLog, settings]
        model.entities = cloud + local
        model.setEntities(cloud, forConfigurationName: cloudConfiguration)
        model.setEntities(local, forConfigurationName: localConfiguration)
        return model
    }
}

// MARK: - Small DSL for building entities

private final class Builder {
    /// False for old model versions, whose entities use plain `NSManagedObject`.
    let classes: Bool
    init(classes: Bool) { self.classes = classes }

    func entity<T: NSManagedObject>(
        _ name: String, _ cls: T.Type, _ attrs: (AttributeList) -> Void
    ) -> NSEntityDescription {
        let e = NSEntityDescription()
        e.name = name
        e.managedObjectClassName = NSStringFromClass(classes ? cls : NSManagedObject.self)
        let list = AttributeList()
        attrs(list)
        e.properties = list.items
        return e
    }

    func toMany(
        _ parent: NSEntityDescription, _ name: String, _ child: NSEntityDescription, _ inverseName: String,
        cascade: Bool
    ) {
        let many = NSRelationshipDescription()
        many.name = name
        many.destinationEntity = child
        many.minCount = 0
        many.maxCount = 0
        many.isOptional = true
        many.deleteRule = cascade ? .cascadeDeleteRule : .nullifyDeleteRule

        let one = NSRelationshipDescription()
        one.name = inverseName
        one.destinationEntity = parent
        one.minCount = 0
        one.maxCount = 1
        one.isOptional = true
        one.deleteRule = .nullifyDeleteRule

        many.inverseRelationship = one
        one.inverseRelationship = many
        parent.properties.append(many)
        child.properties.append(one)
    }
}

private final class AttributeList {
    var items: [NSAttributeDescription] = []

    private func add(_ name: String, _ type: NSAttributeDescription.AttributeType, _ def: Any?, optional: Bool) {
        let a = NSAttributeDescription()
        a.name = name
        a.type = type
        a.isOptional = optional
        a.defaultValue = def
        items.append(a)
    }

    func uuid(_ n: String) { add(n, .uuid, nil, optional: true) }
    func string(_ n: String, _ def: String = "", encrypted: Bool = false) {
        add(n, .string, def, optional: false)
        items.last?.allowsCloudEncryption = encrypted
    }
    func int(_ n: String) { add(n, .integer64, 0, optional: false) }
    func double(_ n: String) { add(n, .double, 0.0, optional: false) }
    func bool(_ n: String) { add(n, .boolean, false, optional: false) }
    func date(_ n: String) { add(n, .date, nil, optional: true) }
    func binary(_ n: String) { add(n, .binaryData, nil, optional: true) }
}
