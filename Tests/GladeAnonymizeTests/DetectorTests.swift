import Foundation
@testable import GladeAnonymize
import GladeModels
import GladeStore
import GladeTestSupport
import Testing

/// True when some span covers every UTF-16 unit of `needle`'s first occurrence.
func covered(_ needle: String, in text: String, by spans: [DetectionSpan]) -> Bool {
    let r = (text as NSString).range(of: needle)
    precondition(r.location != NSNotFound, "\(needle) not in \(text)")
    return spans.contains { NSIntersectionRange($0.range, r) == r }
}

@Suite("Pattern detector")
struct PatternDetectorTests {
    @Test(arguments: [
        ("Write to dana.whitfield@pinecrest-valley.example.edu for the files.", "dana.whitfield@pinecrest-valley.example.edu"),
        ("Call my office at (916) 555-0163 any time.", "(916) 555-0163"),
        ("My cell is 916-555-0163.", "916-555-0163"),
        ("Or +1 916 555 0163 on weekends.", "+1 916 555 0163"),
        ("The slides are at https://example.org/stats/week1 now.", "https://example.org/stats/week1"),
        ("Try www.pinecrest.example.edu as well.", "www.pinecrest.example.edu"),
        ("Starting September 12, 2022, things changed.", "September 12, 2022"),
        ("It was on 9/12/2022 exactly.", "9/12/2022"),
        ("The log says 2022-09-12.", "2022-09-12"),
        ("We met on the 3rd of March 2021.", "3rd of March 2021"),
        ("I'm 34, so I remember it well.", "I'm 34"),
        ("She is 34 years old and teaches nights.", "34 years old"),
        ("A 52-year-old colleague retired.", "52-year-old"),
        ("My employee number is 1234567.", "1234567"),
        ("Case 000123 was filed.", "000123"),
    ])
    func flagsFixedShapeIdentifiers(_ text: String, _ identifier: String) {
        let spans = PatternDetector.detect(text)
        #expect(covered(identifier, in: text, by: spans), "\(identifier) not flagged")
        #expect(spans.allSatisfy { $0.source == .pattern })
    }

    @Test(arguments: [
        "I teach four sections a term.",
        "Room 12345 is down the hall.",
        "I'm happy with how it went.",
        "We had 30 students in 2 sections.",
    ])
    func ignoresOrdinaryText(_ text: String) {
        #expect(PatternDetector.detect(text).isEmpty, "\(PatternDetector.detect(text))")
    }
}

@Suite("Flag merging")
struct FlagMergerTests {
    func span(_ loc: Int, _ len: Int, _ cat: PlaceholderCategory, _ src: DetectorKind = .pattern) -> DetectionSpan {
        DetectionSpan(range: NSRange(location: loc, length: len), category: cat, source: src)
    }

    @Test func overlappingSpansBecomeOneFlag() {
        let flags = FlagMerger.merge([span(0, 5, .other, .pattern), span(3, 7, .person, .nameTagger)], turnIndex: 2)
        #expect(flags.count == 1)
        #expect(flags[0].range == NSRange(location: 0, length: 10))
        #expect(flags[0].turnIndex == 2)
        #expect(flags[0].sources == [.pattern, .nameTagger])
    }

    @Test func categoryIsFirstOfPersonPlaceOrganizationOther() {
        #expect(FlagMerger.merge([span(0, 5, .other), span(1, 2, .organization)], turnIndex: 0)[0].category == .organization)
        #expect(FlagMerger.merge([span(0, 5, .organization), span(1, 2, .place)], turnIndex: 0)[0].category == .place)
        #expect(FlagMerger.merge([span(0, 5, .place), span(4, 4, .person)], turnIndex: 0)[0].category == .person)
        #expect(FlagMerger.merge([span(0, 5, .person), span(1, 2, .other)], turnIndex: 0)[0].category == .person)
        // Chains merge transitively and keep the highest-priority category.
        let chain = FlagMerger.merge([span(7, 3, .person), span(0, 5, .organization), span(4, 4, .place)], turnIndex: 0)
        #expect(chain.count == 1)
        #expect(chain[0].range == NSRange(location: 0, length: 10))
        #expect(chain[0].category == .person)
    }

    @Test func adjacentAndSeparateSpansStaySeparate() {
        let flags = FlagMerger.merge([span(0, 5, .organization), span(5, 3, .person), span(20, 2, .other)], turnIndex: 0)
        #expect(flags.count == 3)
        #expect(flags.map(\.category) == [.organization, .person, .other])
    }

    @Test func emptySpansAreDropped() {
        #expect(FlagMerger.merge([span(3, 0, .person)], turnIndex: 0).isEmpty)
    }
}

@Suite("Speaker names and the model detector")
struct OtherDetectorTests {
    @Test func speakerNamesAndNamePartsAreFlagged() {
        let text = "Ask Dana. Whitfield wrote the templates; dana agreed."
        let spans = SpeakerNameDetector.detect(text, labels: ["Dana Whitfield", "Interviewer"])
        #expect(covered("Dana", in: text, by: spans))
        #expect(covered("Whitfield", in: text, by: spans))
        #expect(covered("dana", in: text, by: spans))
        #expect(spans.allSatisfy { $0.category == .person && $0.canonical == "Dana Whitfield" })
    }

    @Test func genericLabelsAreNotNames() {
        for label in ["Interviewer", "Participant 2", "P1", "Speaker 3", "Unknown", "Q", "A"] {
            #expect(SpeakerNameDetector.isGeneric(label), "\(label)")
        }
        #expect(!SpeakerNameDetector.isGeneric("Dana Whitfield"))
        #expect(SpeakerNameDetector.detect("The interviewer asked.", labels: ["Interviewer"]).isEmpty)
    }

    @Test func modelSpansAreLocatedInTheText() async {
        let mock = MockLanguageModel { _ in
            .value(IdentifierSpans(spans: [.init(text: "department chair", category: .other)]))
        }
        let detector = IndirectIdentifierDetector(model: ModelChoice(model: mock, name: "mock", isOnDevice: true))
        let text = "My sister, the department chair, and another department chair disagreed."
        guard case .spans(let spans) = await detector.detect(text) else {
            Issue.record("expected spans")
            return
        }
        #expect(spans.count == 2)
        #expect(spans.allSatisfy { $0.source == .model && $0.category == .other })
        #expect(mock.script.requests.first?.prompt.contains(text) == true)
    }

    @Test(arguments: [MockReply.refusal, .guardrailViolation, .timeout, .text("not json")])
    func modelFailureMarksTurnNotChecked(_ reply: MockReply) async {
        let mock = MockLanguageModel { _ in reply }
        let detector = IndirectIdentifierDetector(model: ModelChoice(model: mock, name: "mock", isOnDevice: true))
        #expect(await detector.detect("Some text about Fresno.") == .notChecked)
    }

    @Test func noModelMarksEveryTurnNotChecked() async {
        let raw = [RawTurn(speakerLabel: "Interviewer", text: "Hi."), RawTurn(speakerLabel: "Ann Lee", text: "Hello.")]
        let out = await Anonymizer(indirect: nil).run(raw)
        #expect(out.notChecked == [0, 1])
        #expect(await IndirectIdentifierDetector(model: nil).detect("x") == .notChecked)
    }

    @Test func anonymizerMarksOnlyFailedTurnsNotChecked() async {
        let mock = MockLanguageModel { req in
            req.prompt.contains("refuse") ? .refusal : .value(IdentifierSpans(spans: []))
        }
        let detector = IndirectIdentifierDetector(model: ModelChoice(model: mock, name: "mock", isOnDevice: true))
        let raw = [
            RawTurn(speakerLabel: "Interviewer", text: "Fine text."),
            RawTurn(speakerLabel: "P1", text: "Please refuse this one."),
        ]
        let out = await Anonymizer(indirect: detector).run(raw)
        #expect(out.notChecked == [1])
    }

    @Test func plantedIdentifierRecallIsReported() throws {
        struct Item: Decodable {
            struct Identifier: Decodable {
                var start: Int
                var end: Int
                var category: String
                var kind: String
            }
            var text: String
            var identifiers: [Identifier]
        }
        let items = try JSONDecoder().decode([Item].self, from: Data(contentsOf: FixturePaths.plantedIdentifiers))
        var found: [String: Int] = [:]
        var total: [String: Int] = [:]
        for item in items {
            let flags = FlagMerger.merge(
                NameTaggerDetector.detect(item.text) + PatternDetector.detect(item.text), turnIndex: 0)
            for id in item.identifiers {
                let r = NSRange(location: id.start, length: id.end - id.start)
                total[id.kind, default: 0] += 1
                if flags.contains(where: { NSIntersectionRange($0.range, r).length > 0 }) { found[id.kind, default: 0] += 1 }
            }
        }
        for kind in total.keys.sorted() {
            print("planted-identifier recall (name tagger + patterns), \(kind): \(found[kind, default: 0])/\(total[kind]!)")
        }
        #expect(!items.isEmpty)
    }
}
