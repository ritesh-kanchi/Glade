import GladeStore

/// In-memory controllers are kept for the life of the test process. Tearing a
/// Core Data stack down while parallel tests use other stacks built on the
/// same shared `NSManagedObjectModel` crashes inside Core Data, so tests never
/// release one.
@MainActor
enum TestStores {
    private static var all: [PersistenceController] = []

    static func keep(_ c: PersistenceController) { all.append(c) }

    static func make() -> PersistenceController {
        let c = PersistenceController.inMemory()
        all.append(c)
        return c
    }
}
