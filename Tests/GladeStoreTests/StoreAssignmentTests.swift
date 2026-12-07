import CoreData
import Foundation
@testable import GladeStore
import GladeTestSupport
import Testing

@MainActor
@Suite("Store assignment, defaults, and policy")
struct StoreAssignmentTests {
    let controller = TestStores.make()
    var ctx: NSManagedObjectContext { controller.viewContext }

    @Test func storesHaveTheRightConfigurations() {
        #expect(controller.localStore.configurationName == GladeModel.localConfiguration)
        #expect(controller.privateStore.configurationName == GladeModel.cloudConfiguration)
        #expect(controller.sharedStore.configurationName == GladeModel.cloudConfiguration)
        #expect(controller.localStore !== controller.privateStore)
        #expect(controller.privateStore !== controller.sharedStore)
    }

    @Test func insertCloudPutsAProjectAndItsChildrenInThePrivateStore() throws {
        let project = controller.insertCloud(Project.self, project: nil, in: ctx)
        project.name = "P"
        let code = controller.insertCloud(Code.self, project: project, in: ctx)
        code.project = project
        let transcript = controller.insertCloud(Transcript.self, project: project, in: ctx)
        transcript.project = project
        let turn = controller.insertCloud(SpeakerTurn.self, project: project, in: ctx)
        turn.transcript = transcript
        try ctx.save()
        for object in [project, code, transcript, turn] as [NSManagedObject] {
            #expect(object.objectID.persistentStore === controller.privateStore, "\(object.entity.name!)")
        }
        #expect(controller.store(for: project) === controller.privateStore)
        #expect(controller.isOwner(of: project))
        #expect(!controller.isShared(project))
    }

    @Test func insertCloudFollowsAProjectIntoTheSharedStore() throws {
        let project = Project(context: ctx)
        ctx.assign(project, to: controller.sharedStore)
        try ctx.save()
        let code = controller.insertCloud(Code.self, project: project, in: ctx)
        code.project = project
        try ctx.save()
        #expect(code.objectID.persistentStore === controller.sharedStore)
        #expect(controller.store(for: project) === controller.sharedStore)
    }

    @Test func insertLocalPutsRawRecordsInTheLocalStore() throws {
        let raw = controller.insertLocal(RawTranscript.self, in: ctx)
        let entry = controller.insertLocal(PlaceholderEntry.self, in: ctx)
        let media = controller.insertLocal(RawMedia.self, in: ctx)
        let log = controller.insertLocal(AgentRunLog.self, in: ctx)
        try ctx.save()
        for object in [raw, entry, media, log] as [NSManagedObject] {
            #expect(object.objectID.persistentStore === controller.localStore, "\(object.entity.name!)")
        }
    }

    @Test func checkThrowsOnAConfigurationMismatch() throws {
        #expect(throws: StoreAssignmentError.self) {
            try PersistenceController.check(entityName: "RawTranscript", storeConfiguration: GladeModel.cloudConfiguration)
        }
        #expect(throws: StoreAssignmentError.self) {
            try PersistenceController.check(entityName: "PlaceholderEntry", storeConfiguration: GladeModel.cloudConfiguration)
        }
        #expect(throws: StoreAssignmentError.self) {
            try PersistenceController.check(entityName: "SpeakerTurn", storeConfiguration: GladeModel.localConfiguration)
        }
        #expect(throws: StoreAssignmentError.self) {
            try PersistenceController.check(entityName: "Project", storeConfiguration: nil)
        }
        try PersistenceController.check(entityName: "SpeakerTurn", storeConfiguration: GladeModel.cloudConfiguration)
        try PersistenceController.check(entityName: "RawMedia", storeConfiguration: GladeModel.localConfiguration)
    }

    @Test func checkAcceptsEveryEntityInItsOwnConfiguration() throws {
        for name in GladeModel.cloudEntityNames {
            try PersistenceController.check(entityName: name, storeConfiguration: GladeModel.cloudConfiguration)
        }
        for name in GladeModel.localEntityNames {
            try PersistenceController.check(entityName: name, storeConfiguration: GladeModel.localConfiguration)
        }
    }

    @Test func enumsDefaultToTheFirstListedValueAndTimestampsToInsertionTime() throws {
        let before = Date()
        let project = controller.insertCloud(Project.self, project: nil, in: ctx)
        let turn = controller.insertCloud(SpeakerTurn.self, project: project, in: ctx)
        let change = controller.insertCloud(CodebookChange.self, project: project, in: ctx)
        let proposal = controller.insertCloud(Proposal.self, project: project, in: ctx)
        let coding = controller.insertCloud(Coding.self, project: project, in: ctx)
        let entry = controller.insertLocal(PlaceholderEntry.self, in: ctx)
        let settings = controller.insertLocal(DeviceSettings.self, in: ctx)
        #expect(project.modelPolicyRaw == "onDeviceOnly")
        #expect(turn.speakerRoleRaw == "interviewer")
        #expect(change.kindRaw == "merge")
        #expect(proposal.verdictRaw == "stillFits")
        #expect(entry.categoryRaw == "person")
        #expect(settings.viewModeRaw == "individual")
        #expect(project.id != nil && coding.id != nil)
        #expect(project.name == "" && turn.text == "" && coding.quotedText == "")
        #expect(coding.startOffset == 0 && coding.seenRevision == 0 && turn.startTime == 0)
        let created = try #require(coding.createdAt)
        #expect(created >= before && created <= Date())
    }

    @Test func deviceSettingsAreLocalAndDefaultToIndividualView() throws {
        let store = DeviceSettingsStore(controller: controller, context: ctx)
        let s = store.settings()
        #expect(s.viewMode == .individual)
        #expect(!s.localCoderID.isEmpty)
        #expect(s.objectID.persistentStore === controller.localStore)
        // Only one record.
        #expect(store.settings() == s)
    }

    @Test func policyServiceAllowsChangeOnAnUnsharedProject() throws {
        let project = controller.insertCloud(Project.self, project: nil, in: ctx)
        try ctx.save()
        let service = PolicyService(controller: controller)
        #expect(service.policy(of: project) == .onDeviceOnly)
        #expect(service.canChangePolicy(of: project))
        try service.setPolicy(.outsideModelAllowed, on: project)
        #expect(service.policy(of: project) == .outsideModelAllowed)
    }

    @Test func policyServiceRefusesAParticipantOfASharedProject() throws {
        // A project in the shared store belongs to someone else.
        let project = Project(context: ctx)
        ctx.assign(project, to: controller.sharedStore)
        try ctx.save()
        let service = PolicyService(controller: controller)
        #expect(!service.canChangePolicy(of: project))
        #expect(throws: PolicyError.notOwner) { try service.setPolicy(.outsideModelAllowed, on: project) }
        #expect(project.modelPolicy == .onDeviceOnly)
    }

    @Test func policyRegistryFailsClosedAndReadsTheStore() throws {
        let project = controller.insertCloud(Project.self, project: nil, in: ctx)
        project.modelPolicy = .codebookOnly
        try ctx.save()
        let registry = PolicyRegistry()
        #expect(registry.policy(for: UUID()) == .onDeviceOnly)
        registry.register(controller: controller)
        #expect(registry.policy(for: try #require(project.id)) == .codebookOnly)
        #expect(registry.policy(for: UUID()) == .onDeviceOnly)
    }

    @Test func fixtureLoadsIntoTheCloudStore() throws {
        let project = try FixtureLoader.load(FixturePaths.sampleProject, into: controller)
        #expect(project.codes.count == 20)
        #expect(project.transcripts.count == 3)
        let codings = ctx.fetchAll(Coding.self)
        #expect(codings.count == 151)
        #expect(codings.allSatisfy { $0.objectID.persistentStore === controller.privateStore })
        #expect(ctx.fetchAll(RawTranscript.self).isEmpty)
    }

    @Test func deletingAProjectCascades() throws {
        let project = try FixtureLoader.load(FixturePaths.sampleProject, into: controller)
        ctx.delete(project)
        try ctx.save()
        #expect(ctx.fetchAll(Coding.self).isEmpty)
        #expect(ctx.fetchAll(SpeakerTurn.self).isEmpty)
        #expect(ctx.fetchAll(Note.self).isEmpty)
        #expect(ctx.fetchAll(Code.self).isEmpty)
        #expect(ctx.fetchAll(CodebookChange.self).isEmpty)
    }
}
