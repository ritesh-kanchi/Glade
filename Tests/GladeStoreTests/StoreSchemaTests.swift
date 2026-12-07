import CoreData
import Foundation
@testable import GladeStore
import GladeTestSupport
import Testing

/// The data model as written in the design ("Data model").
enum SpecModel {
    static let cloud: [String: [String]] = [
        "Project": ["id", "name", "modelPolicy", "accentColor"],
        "Transcript": ["id", "title", "confirmedAt", "confirmedByCoderID"],
        "SpeakerTurn": [
            "id", "index", "speakerRole", "speakerLabel", "startTime", "endTime", "text", "textRevision",
        ],
        "Code": ["id", "name", "definition", "definitionRevision", "createdByCoderID", "mergedIntoCodeID"],
        "Coding": [
            "id", "coderID", "lastEditedByCoderID", "lastEditedAt", "startOffset", "endOffset", "quotedText",
            "seenRevision", "createdAt", "needsReanchor",
        ],
        "Note": [
            "id", "startOffset", "endOffset", "quotedText", "body", "authorCoderID", "lastEditedByCoderID",
            "createdAt", "lastEditedAt", "needsReanchor",
        ],
        "CodebookChange": [
            "id", "kind", "codeID", "revision", "authorCoderID", "createdAt", "oldDefinition", "newDefinition",
            "undoPayload", "undone",
        ],
        "Proposal": ["id", "verdict", "suggestedCodeID", "reason", "forRevision", "createdByCoderID", "createdAt"],
        "DisagreementResolution": [
            "id", "turnID", "agreedCodeIDs", "coderIDs", "resolvedByCoderID", "resolvedAt", "note",
        ],
        "CodingRemoval": [
            "id", "codingID", "codeID", "turnID", "startOffset", "endOffset", "creatorCoderID", "removedByCoderID",
            "removedAt",
        ],
    ]
    static let local: [String: [String]] = [
        "RawMedia": ["id", "transcriptID", "relativePath", "duration"],
        "RawTranscript": ["id", "transcriptID", "turnsJSON"],
        "PlaceholderEntry": ["id", "transcriptID", "placeholder", "category", "originalText"],
        "AgentRunLog": ["id", "codeID", "revision", "model", "startedAt", "endedAt", "itemsAnnotated", "stopReason"],
        "DeviceSettings": [
            "id", "outsideModelBaseURL", "outsideModelName", "supportsGuidedGeneration", "capabilitiesTestedAt", "outsideModelTimeout",
            "viewMode", "localCoderID",
        ],
    ]
    /// (entity, relationship, inverse, destination)
    static let relationships: [(String, String, String, String)] = [
        ("Project", "transcripts", "project", "Transcript"),
        ("Project", "codes", "project", "Code"),
        ("Project", "changes", "project", "CodebookChange"),
        ("Project", "resolutions", "project", "DisagreementResolution"),
        ("Project", "removals", "project", "CodingRemoval"),
        ("Transcript", "turns", "transcript", "SpeakerTurn"),
        ("SpeakerTurn", "codings", "turn", "Coding"),
        ("SpeakerTurn", "notes", "turn", "Note"),
        ("Code", "codings", "code", "Coding"),
        ("Coding", "suggestions", "coding", "Proposal"),
    ]
    static let encrypted: Set<String> = ["SpeakerTurn.text", "Note.body", "Coding.quotedText", "Proposal.reason"]
}

@MainActor
@Suite("Core Data model matches the design")
struct StoreSchemaTests {
    // A model built by the same builder as `GladeModel.shared`. Reading the
    // shared instance while other tests' coordinators use it is not safe in
    // parallel tests, so structure checks read a private copy; one test below
    // checks the shared instance's configurations.
    let model = GladeModel.build()

    func names(_ config: String) -> Set<String> {
        Set((model.entities(forConfigurationName: config) ?? []).compactMap(\.name))
    }

    @Test func sharedModelHasTheSameConfigurations() {
        let shared = GladeModel.shared
        let cloud = Set((shared.entities(forConfigurationName: GladeModel.cloudConfiguration) ?? []).compactMap(\.name))
        let local = Set((shared.entities(forConfigurationName: GladeModel.localConfiguration) ?? []).compactMap(\.name))
        #expect(cloud == Set(SpecModel.cloud.keys))
        #expect(local == Set(SpecModel.local.keys))
    }

    @Test func cloudConfigurationHoldsExactlyTheCloudEntities() {
        #expect(names(GladeModel.cloudConfiguration) == Set(SpecModel.cloud.keys))
        #expect(GladeModel.cloudEntityNames == Set(SpecModel.cloud.keys))
    }

    @Test func localConfigurationHoldsExactlyTheLocalEntities() {
        #expect(names(GladeModel.localConfiguration) == Set(SpecModel.local.keys))
        #expect(GladeModel.localEntityNames == Set(SpecModel.local.keys))
    }

    @Test func noRawEntityIsInAnICloudBackedConfiguration() {
        // G5: a test fails if any raw entity appears in an iCloud-backed configuration.
        let cloud = names(GladeModel.cloudConfiguration)
        for raw in ["RawMedia", "RawTranscript", "PlaceholderEntry", "AgentRunLog", "DeviceSettings"] {
            #expect(!cloud.contains(raw), "\(raw) is in the Cloud configuration")
            #expect(!GladeModel.isCloudEntity(raw))
        }
        #expect(names(GladeModel.cloudConfiguration).isDisjoint(with: names(GladeModel.localConfiguration)))
        #expect(Set(model.entities.compactMap(\.name)) == Set(SpecModel.cloud.keys).union(SpecModel.local.keys))
    }

    @Test func everySpecAttributeExists() throws {
        for (entityName, attrs) in SpecModel.cloud.merging(SpecModel.local, uniquingKeysWith: { a, _ in a }) {
            let entity = try #require(model.entitiesByName[entityName])
            for a in attrs {
                // Enum attributes are stored as `<name>Raw` strings.
                let found = entity.attributesByName[a] ?? entity.attributesByName[a + "Raw"]
                #expect(found != nil, "\(entityName).\(a) missing")
            }
        }
    }

    @Test func idAttributesAreUUIDs() {
        for entity in model.entities {
            #expect(entity.attributesByName["id"]?.attributeType == .UUIDAttributeType, "\(entity.name!).id")
            for (name, attr) in entity.attributesByName where name.hasSuffix("ID") && !name.lowercased().contains("coder") {
                #expect(attr.attributeType == .UUIDAttributeType, "\(entity.name!).\(name)")
            }
        }
    }

    @Test func everyAttributeIsOptionalOrDefaulted() {
        for entity in model.entities {
            for (name, attr) in entity.attributesByName {
                #expect(attr.isOptional || attr.defaultValue != nil, "\(entity.name!).\(name)")
            }
        }
    }

    @Test func everyRelationshipIsOptionalWithAnInverseAndNoDenyRule() throws {
        for entity in model.entities {
            for (name, rel) in entity.relationshipsByName {
                let label = "\(entity.name!).\(name)"
                #expect(rel.isOptional, "\(label) not optional")
                let inverse = try #require(rel.inverseRelationship, "\(label) has no inverse")
                #expect(inverse.inverseRelationship === rel, "\(label) inverse mismatch")
                #expect(rel.deleteRule != .denyDeleteRule, "\(label) uses Deny")
            }
        }
    }

    @Test func relationshipsMatchTheDesign() throws {
        var expected: Set<String> = []
        for (e, r, inv, dest) in SpecModel.relationships {
            let rel = try #require(model.entitiesByName[e]?.relationshipsByName[r], "\(e).\(r)")
            #expect(rel.destinationEntity?.name == dest)
            #expect(rel.isToMany)
            #expect(rel.inverseRelationship?.name == inv)
            #expect(rel.inverseRelationship?.isToMany == false)
            expected.insert("\(e).\(r)")
            expected.insert("\(dest).\(inv)")
        }
        var actual: Set<String> = []
        for entity in model.entities {
            for name in entity.relationshipsByName.keys { actual.insert("\(entity.name!).\(name)") }
        }
        #expect(actual == expected)
    }

    @Test func localEntitiesHaveNoRelationships() {
        // Core Data cannot relate records in different stores; local records use stored UUIDs.
        for name in SpecModel.local.keys {
            #expect(model.entitiesByName[name]?.relationshipsByName.isEmpty == true, "\(name)")
        }
    }

    @Test func deleteRulesMatchTheDesign() {
        let cascade: [(String, String)] = [
            ("Project", "transcripts"), ("Project", "codes"), ("Project", "changes"), ("Project", "resolutions"),
            ("Project", "removals"), ("Transcript", "turns"), ("SpeakerTurn", "codings"), ("SpeakerTurn", "notes"),
            ("Coding", "suggestions"),
        ]
        for (e, r) in cascade {
            #expect(model.entitiesByName[e]?.relationshipsByName[r]?.deleteRule == .cascadeDeleteRule, "\(e).\(r)")
        }
        #expect(model.entitiesByName["Code"]?.relationshipsByName["codings"]?.deleteRule == .nullifyDeleteRule)
    }

    @Test func noUniquenessConstraints() {
        for entity in model.entities {
            #expect(entity.uniquenessConstraints.isEmpty, "\(entity.name!)")
        }
    }

    @Test func encryptedAttributesAreExactlyTheFourInTheDesign() {
        var flagged: Set<String> = []
        for entity in model.entities {
            for (name, attr) in entity.attributesByName where attr.allowsCloudEncryption {
                flagged.insert("\(entity.name!).\(name)")
            }
        }
        #expect(flagged == SpecModel.encrypted)
        #expect(GladeModel.encryptedAttributes == SpecModel.encrypted)
    }
}
