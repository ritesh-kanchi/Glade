import ArgumentParser
import Foundation
import GladeAnonymize
import GladeModels
import GladeStore
import GladeTestSupport

struct LeakTestCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "leak-test",
        abstract: "Run the anonymizer on planted identifiers and report misses per detector. Reports; never fails.")

    @Option(help: "Planted-identifier fixture.") var fixture: String = FixturePaths.plantedIdentifiers.path
    @ArgumentParser.Flag(help: "Skip the on-device model detector.") var noModel = false
    @ArgumentParser.Flag(help: "List every missed identifier.") var verbose = false
    @Option(help: "Write one row per planted identifier as JSON to this path.") var json: String?

    /// One planted identifier and which detectors caught it.
    struct Row: Encodable {
        var turn: Int
        var text: String
        var kind: String
        var category: String
        var caughtBy: [String: Bool]
    }

    struct Report: Encodable {
        var fixture: String
        var modelDetector: String
        var turnsNotChecked: Int
        var detectors: [String]
        var rows: [Row]
    }

    struct Planted: Decodable {
        struct Identifier: Decodable {
            var start: Int
            var end: Int
            var category: String
            var kind: String
        }
        var text: String
        var identifiers: [Identifier]
    }

    func run() async throws {
        let items = try JSONDecoder().decode([Planted].self, from: Data(contentsOf: URL(filePath: fixture)))
        let useModel = !noModel && ModelProvider.isAppleIntelligenceAvailable
        let indirect = useModel ? IndirectIdentifierDetector() : nil

        // Characters are ASCII in the fixture, so offsets are UTF-16 offsets.
        var caught: [String: Int] = [:]
        var missed: [String: [String]] = [:]
        var notChecked = 0
        var totals: [String: Int] = ["direct": 0, "indirect": 0]
        var combinedByKind: [String: Int] = ["direct": 0, "indirect": 0]
        let detectors = ["nameTagger", "pattern", "model", "combined"]

        var rows: [Row] = []
        for (turnIndex, item) in items.enumerated() {
            var spans: [String: [NSRange]] = [:]
            spans["nameTagger"] = NameTaggerDetector.detect(item.text).map(\.range)
            spans["pattern"] = PatternDetector.detect(item.text).map(\.range)
            if let indirect {
                switch await indirect.detect(item.text) {
                case .spans(let s): spans["model"] = s.map(\.range)
                case .notChecked:
                    spans["model"] = []
                    notChecked += 1
                }
            }
            spans["combined"] = spans.values.flatMap { $0 }

            for id in item.identifiers {
                totals[id.kind, default: 0] += 1
                let r = NSRange(location: id.start, length: id.end - id.start)
                let quoted = (item.text as NSString).substring(with: r)
                let label = "\"\(quoted)\" (\(id.kind), \(id.category))"
                var row = Row(turn: turnIndex, text: quoted, kind: id.kind, category: id.category, caughtBy: [:])
                defer { rows.append(row) }
                for d in detectors where spans[d] != nil {
                    let hit = spans[d]!.contains(where: { NSIntersectionRange($0, r).length > 0 })
                    row.caughtBy[d] = hit
                    if hit {
                        caught[d, default: 0] += 1
                        if d == "combined" { combinedByKind[id.kind, default: 0] += 1 }
                    } else {
                        missed[d, default: []].append(label)
                    }
                }
            }
        }

        let total = totals.values.reduce(0, +)
        try writeReport(
            Report(
                fixture: URL(filePath: fixture).lastPathComponent,
                modelDetector: useModel ? "on-device (Apple Foundation Models)" : (noModel ? "skipped (--no-model)" : "skipped (unavailable)"),
                turnsNotChecked: notChecked, detectors: detectors.filter { $0 != "model" || useModel }, rows: rows),
            command: "leak-test", to: json)
        print("leak-test: \(items.count) turns, \(total) planted identifiers "
            + "(\(totals["direct"]!) direct, \(totals["indirect"]!) indirect)")
        if !useModel { print("  model detector: skipped (\(noModel ? "--no-model" : "Apple Intelligence unavailable"))") }
        if useModel { print("  model detector: \(notChecked) turn(s) not checked (refusal or error)") }
        for d in detectors where d != "model" || useModel {
            let c = caught[d] ?? 0
            print("  \(d.padding(toLength: 11, withPad: " ", startingAt: 0)) caught \(c)/\(total)  missed \(total - c)")
            if verbose || d == "combined" {
                for m in missed[d] ?? [] { print("      missed: \(m)") }
            }
        }
        print("  combined by kind: direct \(combinedByKind["direct"]!)/\(totals["direct"]!), "
            + "indirect \(combinedByKind["indirect"]!)/\(totals["indirect"]!)")
    }
}
