import CoreData
import Foundation
@testable import GladeAnonymize
import GladeStore
import GladeTestSupport
import Testing

func flag(_ raw: [RawTurn], turn: Int, _ text: String, _ cat: PlaceholderCategory, occurrence: Int = 0,
    canonical: String? = nil) -> Flag
{
    let ns = raw[turn].text as NSString
    var search = NSRange(location: 0, length: ns.length)
    var r = NSRange(location: NSNotFound, length: 0)
    for _ in 0...occurrence {
        r = ns.range(of: text, options: [], range: search)
        precondition(r.location != NSNotFound, "\(text) not found")
        search = NSRange(location: r.end, length: ns.length - r.end)
    }
    return Flag(turnIndex: turn, range: r, category: cat, sources: [.manual], canonical: canonical)
}

enum Sample {
    static let raw = [
        RawTurn(speakerLabel: "Interviewer", text: "Hello Dana, thanks for coming."),
        RawTurn(speakerLabel: "Dana Whitfield", text: "I moved from Fresno to Sacramento. Fresno was hot. Sam helped me."),
        RawTurn(speakerLabel: "Interviewer", text: "Do you miss FRESNO?"),
        RawTurn(speakerLabel: "Lee Park", text: "I worked with Sam at Eastgate."),
    ]

    static var flags: [Flag] {
        [
            flag(raw, turn: 0, "Dana", .person, canonical: "Dana Whitfield"),
            flag(raw, turn: 1, "Fresno", .place),
            flag(raw, turn: 1, "Sacramento", .place),
            flag(raw, turn: 1, "Fresno", .place, occurrence: 1),
            flag(raw, turn: 1, "Sam", .person),
            flag(raw, turn: 2, "FRESNO", .place),
            flag(raw, turn: 3, "Sam", .person),
            flag(raw, turn: 3, "Eastgate", .organization),
        ]
    }

    static let roles: [String: SpeakerRole] = [
        "Interviewer": .interviewer, "Dana Whitfield": .interviewee, "Lee Park": .interviewee,
    ]

    static func detection(notChecked: Set<Int> = []) -> Anonymizer.Output {
        Anonymizer.Output(flags: flags, notChecked: notChecked)
    }
}

@Suite("Placeholder assignment")
struct PlaceholderAssignerTests {
    let result = PlaceholderAssigner.assign(raw: Sample.raw, flags: Sample.flags, roles: Sample.roles)

    @Test func sameTextGetsSamePlaceholderCaseInsensitively() {
        #expect(result.turns[1].text == "I moved from [PLACE_1] to [PLACE_2]. [PLACE_1] was hot. [PERSON_2] helped me.")
        #expect(result.turns[2].text == "Do you miss [PLACE_1]?")
        #expect(result.turns[3].text == "I worked with [PERSON_2] at [ORGANIZATION_1].")
    }

    @Test func placeholdersNumberedPerCategoryByFirstAppearance() {
        #expect(result.turns[0].text == "Hello [PERSON_1], thanks for coming.")
        let byText = Dictionary(result.entries.map { ($0.originalText.lowercased(), $0.placeholder) }, uniquingKeysWith: { a, _ in a })
        #expect(byText["dana"] == "[PERSON_1]")
        #expect(byText["dana whitfield"] == "[PERSON_1]")
        #expect(byText["sam"] == "[PERSON_2]")
        #expect(byText["fresno"] == "[PLACE_1]")
        #expect(byText["sacramento"] == "[PLACE_2]")
        #expect(byText["eastgate"] == "[ORGANIZATION_1]")
    }

    @Test func originalSpeakerLabelsBecomePersonEntriesAndGeneratedLabels() {
        #expect(result.turns.map(\.speakerLabel) == ["Interviewer", "Participant 1", "Interviewer", "Participant 2"])
        #expect(result.turns.map(\.role) == [.interviewer, .interviewee, .interviewer, .interviewee])
        for name in ["Dana Whitfield", "Lee Park"] {
            let entry = result.entries.first { $0.originalText == name }
            #expect(entry?.category == .person, "\(name) missing from placeholder list")
            #expect(!result.turns.contains { $0.speakerLabel.contains(name) || $0.text.contains(name) })
        }
        // A generic label is not treated as an identifier.
        #expect(!result.entries.contains { $0.originalText == "Interviewer" })
    }

    @Test func eachOriginalTextAppearsOnceInTheList() {
        let keys = result.entries.map { $0.originalText.lowercased() }
        #expect(Set(keys).count == keys.count)
    }

    @Test func noLeaksWhenEverythingIsFlagged() {
        #expect(PublishCheck.findLeaks(in: result, title: "Interview 1").isEmpty)
    }
}

@Suite("Publish-time check")
struct PublishCheckTests {
    @Test func remainingOriginalTextIsALeak() {
        var flags = Sample.flags
        flags.removeAll { $0.turnIndex == 2 }  // "FRESNO" left unflagged
        let result = PlaceholderAssigner.assign(raw: Sample.raw, flags: flags, roles: Sample.roles)
        let leaks = PublishCheck.findLeaks(in: result, title: "Interview 1")
        #expect(leaks.count == 1)
        #expect(leaks.first?.turnIndex == 2)
        #expect(leaks.first?.originalText.lowercased() == "fresno")
        // The leak keeps the category of the entry it came from, so "Flag"
        // re-flags a place as a place rather than as a person.
        #expect(leaks.first?.category == .place)
    }

    @Test func unflaggedSpeakerNameInTextIsALeak() {
        var flags = Sample.flags
        flags.removeAll { $0.turnIndex == 0 }  // "Dana" left in turn 0
        let result = PlaceholderAssigner.assign(raw: Sample.raw, flags: flags, roles: Sample.roles)
        // "Dana Whitfield" is on the list (speaker label); "Dana" alone is a
        // part of it but not an entry, so only the full name is searched.
        let leaks = PublishCheck.findLeaks(in: result, title: "Interview with Dana Whitfield")
        #expect(leaks.contains { $0.turnIndex == nil && $0.originalText == "Dana Whitfield" })
    }

    @Test func leakedTextsAreDistinctAndKeepTheirCategory() {
        let leaks = [
            PublishCheck.Leak(originalText: "Fresno", category: .place, turnIndex: 1, range: NSRange(location: 0, length: 6)),
            PublishCheck.Leak(originalText: "Fresno", category: .place, turnIndex: 3, range: NSRange(location: 4, length: 6)),
            PublishCheck.Leak(originalText: "Dana", category: .person, turnIndex: nil, range: nil),
        ]
        let rows = PublishCheck.leakedTexts(leaks)
        #expect(rows.map(\.text) == ["Dana", "Fresno"])
        #expect(rows.map(\.category) == [.person, .place])
    }

    @Test func wholeWordMatchingAvoidsFalseLeaks() {
        let raw = [RawTurn(speakerLabel: "Interviewer", text: "Ask Sam."), RawTurn(speakerLabel: "P1", text: "Samples and sample sizes.")]
        let flags = [flag(raw, turn: 0, "Sam", .person)]
        let result = PlaceholderAssigner.assign(raw: raw, flags: flags, roles: [:])
        #expect(PublishCheck.findLeaks(in: result, title: "t").isEmpty)
    }
}

@MainActor
@Suite("Review session and Publisher")
struct SessionAndPublisherTests {
    let controller = TestStores.make()

    func project() throws -> Project {
        let p = controller.insertCloud(Project.self, project: nil, in: controller.viewContext)
        p.name = "P"
        try controller.viewContext.save()
        return p
    }

    func publisher() -> Publisher {
        Publisher(EditContext(controller: controller, context: controller.viewContext, coderID: "coder-a"))
    }

    @Test func confirmBlockedUntilNotCheckedTurnsAcknowledged() throws {
        let s = AnonymizationSession(title: "Interview 1", raw: Sample.raw, detection: Sample.detection(notChecked: [1, 3]))
        #expect(s.state == .unreviewed)
        #expect(!s.canConfirm)
        #expect(throws: AnonymizationError.notReviewing) { try s.confirm() }
        s.startReview()
        #expect(s.state == .reviewing)
        #expect(!s.canConfirm)
        #expect(throws: AnonymizationError.unacknowledgedTurns([1, 3])) { try s.confirm() }
        s.acknowledge(turn: 1)
        s.acknowledge(turn: 0)  // not a "not checked" turn: ignored
        #expect(s.unacknowledged == [3])
        #expect(throws: AnonymizationError.unacknowledgedTurns([3])) { try s.confirm() }
        s.acknowledge(turn: 3)
        #expect(s.canConfirm)
        try s.confirm()
        #expect(s.state == .confirmed)
    }

    @Test func editingFlagsAfterConfirmReopensReview() throws {
        let s = AnonymizationSession(title: "t", raw: Sample.raw, detection: Sample.detection())
        s.startReview()
        try s.confirm()
        s.addFlag(turn: 1, range: NSRange(location: 0, length: 1), category: .other)
        #expect(s.state == .reviewing)
    }

    @Test func addRemoveAndEditFlags() throws {
        let s = AnonymizationSession(title: "t", raw: Sample.raw, detection: Sample.detection())
        s.startReview()
        // Removing a flag leaves the original text in place.
        let eastgate = try #require(s.flags(inTurn: 3).first { $0.category == .organization })
        s.removeFlag(eastgate.id)
        #expect(s.result.turns[3].text == "I worked with [PERSON_2] at Eastgate.")
        // Add it back as a place.
        let r = (Sample.raw[3].text as NSString).range(of: "Eastgate")
        s.addFlag(turn: 3, range: r, category: .place)
        #expect(s.result.turns[3].text == "I worked with [PERSON_2] at [PLACE_3].")
        // Edit its category.
        let added = try #require(s.flags(inTurn: 3).first { $0.range == r })
        s.editFlag(added.id, category: .organization)
        #expect(s.result.turns[3].text == "I worked with [PERSON_2] at [ORGANIZATION_1].")
    }

    @Test func editingAFlagsRangeIntoAnotherFlagMergesThem() throws {
        let s = AnonymizationSession(title: "t", raw: Sample.raw, detection: Sample.detection())
        s.startReview()
        let ns = Sample.raw[3].text as NSString
        let sam = try #require(s.flags(inTurn: 3).first { $0.range == ns.range(of: "Sam") })
        // A range that touches no other flag is edited in place.
        s.editFlag(sam.id, range: ns.range(of: "with Sam"))
        #expect(s.flags(inTurn: 3).first { $0.id == sam.id }?.range == ns.range(of: "with Sam"))
        // Stretched halfway into the "Eastgate" flag, the two become one, so
        // no part of "Eastgate" is left as original text.
        s.editFlag(sam.id, range: ns.range(of: "with Sam at East"))
        #expect(s.flags(inTurn: 3).map(\.range) == [ns.range(of: "with Sam at Eastgate")])
        let text = s.result.turns[3].text
        #expect(text.hasPrefix("I worked [PERSON_") && text.hasSuffix("]."))
        #expect(!text.contains("gate"))
    }

    @Test func publisherRefusesAnUnconfirmedSession() throws {
        let p = try project()
        let s = AnonymizationSession(title: "t", raw: Sample.raw, detection: Sample.detection())
        #expect(throws: PublishError.notConfirmed) { try publisher().publish(s, into: p) }
        s.startReview()
        #expect(throws: PublishError.notConfirmed) { try publisher().publish(s, into: p) }
        let ctx = controller.viewContext
        #expect(ctx.fetchAll(GladeStore.Transcript.self).isEmpty)
        #expect(ctx.fetchAll(SpeakerTurn.self).isEmpty)
        #expect(ctx.fetchAll(RawTranscript.self).isEmpty)
        #expect(ctx.fetchAll(PlaceholderEntry.self).isEmpty)
    }

    @Test func publisherBlocksRemainingOriginalText() throws {
        let p = try project()
        var detection = Sample.detection()
        detection.flags.removeAll { $0.turnIndex == 2 }
        let s = AnonymizationSession(title: "t", raw: Sample.raw, detection: detection)
        s.startReview()
        #expect(!s.leaks.isEmpty)
        // Confirmation is blocked while original text remains (G3)...
        #expect(throws: AnonymizationError.originalTextRemains(s.leaks.count)) { try s.confirm() }
        #expect(s.state == .reviewing)
        // ...and the Publisher independently refuses the unconfirmed session.
        #expect(throws: PublishError.notConfirmed) { try publisher().publish(s, into: p) }
        #expect(controller.viewContext.fetchAll(SpeakerTurn.self).isEmpty)
        #expect(controller.viewContext.fetchAll(PlaceholderEntry.self).isEmpty)
    }

    @Test func publisherWritesCloudAndLocalRecordsToTheRightStores() throws {
        let p = try project()
        let s = AnonymizationSession(title: "Interview 1", raw: Sample.raw, detection: Sample.detection())
        s.startReview()
        try s.confirm()
        let before = Date()
        let transcript = try publisher().publish(s, into: p)
        let ctx = controller.viewContext

        #expect(transcript.objectID.persistentStore === controller.privateStore)
        #expect(transcript.project == p)
        #expect(transcript.confirmedByCoderID == "coder-a")
        #expect((transcript.confirmedAt ?? .distantPast) >= before)
        let turns = transcript.orderedTurns
        #expect(turns.count == 4)
        #expect(turns.allSatisfy { $0.objectID.persistentStore === controller.privateStore })
        #expect(turns.map(\.speakerLabel) == ["Interviewer", "Participant 1", "Interviewer", "Participant 2"])
        #expect(turns[1].text == "I moved from [PLACE_1] to [PLACE_2]. [PLACE_1] was hot. [PERSON_2] helped me.")
        #expect(turns[1].speakerRole == .interviewee)
        for t in turns {
            for original in ["Dana", "Whitfield", "Fresno", "Sacramento", "Sam", "Eastgate", "Lee Park"] {
                #expect(!t.text.localizedCaseInsensitiveContains(original))
                #expect(!t.speakerLabel.localizedCaseInsensitiveContains(original))
            }
        }

        let raws = ctx.fetchAll(RawTranscript.self)
        #expect(raws.count == 1)
        #expect(raws[0].objectID.persistentStore === controller.localStore)
        #expect(raws[0].transcriptID == transcript.id)
        let decoded = try JSONDecoder().decode([RawTurn].self, from: try #require(raws[0].turnsJSON))
        #expect(decoded == Sample.raw)

        let entries = ctx.fetchAll(PlaceholderEntry.self)
        #expect(entries.count == s.result.entries.count)
        #expect(entries.allSatisfy { $0.objectID.persistentStore === controller.localStore })
        #expect(entries.allSatisfy { $0.transcriptID == transcript.id })
        #expect(entries.contains { $0.originalText == "Dana Whitfield" && $0.category == .person })
        #expect(entries.contains { $0.originalText == "Lee Park" && $0.category == .person })

        // Nothing raw in either cloud store.
        for store in [controller.privateStore!, controller.sharedStore!] {
            let req = NSFetchRequest<NSManagedObject>(entityName: "PlaceholderEntry")
            req.affectedStores = [store]
            #expect(try ctx.fetch(req).isEmpty)
            let req2 = NSFetchRequest<NSManagedObject>(entityName: "RawTranscript")
            req2.affectedStores = [store]
            #expect(try ctx.fetch(req2).isEmpty)
        }
    }

    @Test func endToEndOnTheSampleInterviewWithoutTheModel() async throws {
        // Parse the fixture with the import rule (label: text), continuation lines appended.
        let text = try String(contentsOf: FixturePaths.sampleInterview, encoding: .utf8)
        var raw: [RawTurn] = []
        for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            if let m = line.firstMatch(of: /^([^:]{1,40}):\s(.*)$/) {
                raw.append(RawTurn(speakerLabel: String(m.1), text: String(m.2)))
            } else {
                raw[raw.count - 1].text += "\n" + line
            }
        }
        let detection = await Anonymizer(indirect: nil).run(raw)
        let s = AnonymizationSession(title: "Interview 1", raw: raw, detection: detection)
        s.startReview()
        #expect(s.unacknowledged.count == raw.count)  // no model: every turn "not checked"
        for i in 0..<raw.count { s.acknowledge(turn: i) }
        try s.confirm()
        let anonymized = s.result.turns.map(\.text).joined(separator: "\n")
        for identifier in [
            "Dana Whitfield", "dana.whitfield@pinecrest-valley.example.edu", "(916) 555-0163", "September 12, 2022",
            "I'm 41",
        ] {
            #expect(!anonymized.contains(identifier), "\(identifier) survived")
        }
        #expect(Set(s.result.turns.map(\.speakerLabel)) == ["Interviewer", "Participant 1"])
        #expect(s.leaks.isEmpty, "\(s.leaks)")
        let p = try project()
        let t = try publisher().publish(s, into: p)
        #expect(t.turns.count == raw.count)
    }
}
