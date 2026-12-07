import CoreData
import Foundation
import Testing

@testable import GladeStore

@MainActor
@Suite struct CoderIdentityTests {
    @Test func fixedIdentityIsYou() {
        let id = CoderIdentity(fixedID: "me")
        #expect(id.coderID == "me")
        #expect(id.displayName(for: "me") == "You")
        #expect(id.displayName(for: "abcdef1234").hasSuffix("1234"))
        id.registerDisplayName("Coder B", for: "b")
        #expect(id.displayName(for: "b") == "Coder B")
    }

    @Test func withoutICloudContainerUsesLocalCoderID() async {
        let id = CoderIdentity()
        #expect(id.coderID == nil)
        await id.resolve(containerIdentifier: nil, localCoderID: "local-1")
        #expect(id.coderID == "local-1")
        #expect(!id.isSignedInToICloud)
    }

    @Test func deviceSettingsAreCreatedOnceInTheLocalStore() throws {
        let c = TestStores.make()
        let store = DeviceSettingsStore(controller: c, context: c.viewContext)
        let s = store.settings()
        #expect(s.objectID.persistentStore === c.localStore)
        #expect(s.localCoderID.hasPrefix("local-"))
        #expect(s.viewMode == .individual)
        try store.update { $0.viewMode = .all }
        #expect(store.settings() == s)
        #expect(store.settings().viewMode == .all)
    }
}

/// Persistent history needs SQLite, so this uses an on-disk controller in a
/// temporary folder. A write under a different transaction author stands in for
/// an iCloud import.
@MainActor
@Suite struct RemoteChangeObserverTests {
    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [RemoteChanges] = []
        func append(_ c: RemoteChanges) { lock.withLock { value.append(c) } }
        var all: [RemoteChanges] { lock.withLock { value } }
    }

    @Test func publishesRemoteChangesAndSkipsGladesOwnTransactions() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "glade-remote-\(UUID().uuidString)")
        let c = try PersistenceController(mode: .onDisk(directory: dir))
        TestStores.keep(c)
        let defaults = UserDefaults(suiteName: "glade-tests-\(UUID().uuidString)")!
        let observer = RemoteChangeObserver(controller: c, defaults: defaults)
        let box = Box()
        observer.subscribe { box.append($0) }

        // Glade's own write (author glade-local) is skipped.
        let ctx = c.viewContext
        let project = c.insertCloud(Project.self, project: nil, in: ctx)
        project.name = "P"
        let code = c.insertCloud(Code.self, project: project, in: ctx)
        code.project = project
        try ctx.save()
        observer.processForTesting(storeUUID: c.privateStore.identifier)
        #expect(box.all.isEmpty)

        // A "remote" write is published.
        let remote = c.container.newBackgroundContext()
        remote.transactionAuthor = "NSCloudKitMirroringDelegate.import"
        let codeID = code.objectID
        try remote.performAndWait {
            let rc = try remote.existingObject(with: codeID) as! Code
            rc.name = "Renamed remotely"
            try remote.save()
        }
        observer.processForTesting(storeUUID: c.privateStore.identifier)
        #expect(box.all.count == 1)
        #expect(box.all.first?.codes.contains(codeID) == true)

        // The history token advances: the same change is not published twice.
        observer.processForTesting(storeUUID: c.privateStore.identifier)
        #expect(box.all.count == 1)
        // The local store is never observed.
        observer.processForTesting(storeUUID: c.localStore.identifier)
        #expect(box.all.count == 1)
    }
}
