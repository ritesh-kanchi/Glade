import Foundation
import GladeImport
import GladeStore
import GladeTestSupport
import Testing

@Suite("Text import rules")
struct TextImporterTests {
    func tempFile(_ data: Data, name: String = "interview.txt") throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "glade-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: name)
        try data.write(to: url)
        return url
    }

    @Test func labeledLinesStartTurns() {
        let turns = TextImporter.parse("Interviewer: Hello there.\nDana: Hi! Glad to be here.\nInterviewer: Great.")
        #expect(
            turns == [
                RawTurn(speakerLabel: "Interviewer", text: "Hello there."),
                RawTurn(speakerLabel: "Dana", text: "Hi! Glad to be here."),
                RawTurn(speakerLabel: "Interviewer", text: "Great."),
            ])
        #expect(turns.allSatisfy { $0.startTime == nil && $0.endTime == nil })
    }

    @Test func continuationLinesJoinThePreviousTurnAfterALineBreak() {
        let turns = TextImporter.parse("P1: First line.\nSecond line.\n  Third line.\nP2: Next.")
        #expect(turns.count == 2)
        #expect(turns[0].text == "First line.\nSecond line.\nThird line.")
        #expect(turns[1] == RawTurn(speakerLabel: "P2", text: "Next."))
    }

    @Test func textBeforeTheFirstLabelIsAnUnknownTurn() {
        let turns = TextImporter.parse("Recorded on a Tuesday\nin the library\nInterviewer: Let's begin.")
        #expect(turns.count == 2)
        #expect(turns[0].speakerLabel == "Unknown")
        #expect(turns[0].text == "Recorded on a Tuesday\nin the library")
        #expect(turns[1].speakerLabel == "Interviewer")
    }

    @Test func blankLinesAreDropped() {
        let turns = TextImporter.parse("\n\nA: one\n\n   \nstill one\n\nB: two\n\n")
        #expect(turns == [RawTurn(speakerLabel: "A", text: "one\nstill one"), RawTurn(speakerLabel: "B", text: "two")])
    }

    @Test func labelRuleIsColonThenWhitespaceWithAtMost40Characters() {
        // No whitespace after the colon: not a label.
        let t1 = TextImporter.parse("A: start\nTime:10am was the slot")
        #expect(t1.count == 1)
        #expect(t1[0].text == "start\nTime:10am was the slot")
        // A 41-character prefix is not a label; 40 is.
        let label40 = String(repeating: "x", count: 40)
        let label41 = String(repeating: "y", count: 41)
        let t2 = TextImporter.parse("A: start\n\(label41): not a label\n\(label40): a label")
        #expect(t2.count == 2)
        #expect(t2[0].text == "start\n\(label41): not a label")
        #expect(t2[1].speakerLabel == label40)
        // The label is everything before the first colon.
        let t3 = TextImporter.parse("Dr. Lee: Note: this has colons.")
        #expect(t3 == [RawTurn(speakerLabel: "Dr. Lee", text: "Note: this has colons.")])
    }

    @Test func windowsLineEndings() {
        let turns = TextImporter.parse("A: one\r\ncontinued\r\nB: two\r\n")
        #expect(turns == [RawTurn(speakerLabel: "A", text: "one\ncontinued"), RawTurn(speakerLabel: "B", text: "two")])
    }

    @Test func readsTheSampleInterview() throws {
        let turns = try TextImporter.read(FixturePaths.sampleInterview)
        #expect(turns.count == 18)
        #expect(turns[0].speakerLabel == "Interviewer")
        #expect(turns[1].speakerLabel == "Dana Whitfield")
        #expect(turns[1].text.hasSuffix("I'm 41, and I have been teaching there for about eleven years."))
        #expect(turns[1].text.contains("\n"))
        #expect(Set(turns.map(\.speakerLabel)) == ["Interviewer", "Dana Whitfield"])
        #expect(turns.allSatisfy { !$0.text.isEmpty && !$0.text.hasPrefix(" ") })
        #expect(turns.allSatisfy { !$0.text.contains("\n\n") })
    }

    @Test func rejectsNonUTF8NamingTheFile() throws {
        // "Café" in Latin-1 (0xE9 is not valid UTF-8 on its own).
        var data = Data("Interviewer: Caf".utf8)
        data.append(0xE9)
        let url = try tempFile(data, name: "latin1-interview.txt")
        #expect(throws: TextImportError.notUTF8(fileName: "latin1-interview.txt")) { try TextImporter.read(url) }
        let utf16 = try tempFile("Interviewer: Hello".data(using: .utf16)!, name: "utf16.txt")
        #expect(throws: TextImportError.notUTF8(fileName: "utf16.txt")) { try TextImporter.read(utf16) }
        #expect(TextImportError.notUTF8(fileName: "latin1-interview.txt").localizedDescription.contains("latin1-interview.txt"))
    }

    @Test func rejectsAnEmptyFile() throws {
        let url = try tempFile(Data("\n\n  \n".utf8), name: "empty.txt")
        #expect(throws: TextImportError.empty(fileName: "empty.txt")) { try TextImporter.read(url) }
    }
}
