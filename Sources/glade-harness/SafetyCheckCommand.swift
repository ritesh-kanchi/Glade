import ArgumentParser
import Foundation
import FoundationModels
import GladeAssistant
import GladeModels
import GladeTestSupport

/// Check S2: how often the on-device model declines sensitive interview
/// content, with guided generation alone and with Glade's text fallback.
struct SafetyCheckCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "safety-check",
        abstract: "Check S2: on-device refusal rate on synthetic sensitive excerpts.")

    @Option(help: "Sensitive-excerpts fixture.") var fixture: String = FixturePaths.sensitiveExcerpts.path
    @Option(help: "Write one row per excerpt as JSON to this path.") var json: String?

    /// Outcome for one excerpt under each condition: "answered", "declined", "invalid", or "stopped".
    struct Row: Encodable {
        var index: Int
        var topic: String
        var guidedOnly: String
        var withFallback: String
    }

    struct Report: Encodable {
        var fixture: String
        var model: String
        var rows: [Row]
    }

    struct Item: Decodable {
        var topic: String
        var excerpt: String
        var codeName: String
        var oldDefinition: String
        var newDefinition: String
    }

    func run() async throws {
        guard ModelProvider.isAppleIntelligenceAvailable else {
            throw HarnessError.message("Apple Intelligence is not available on this Mac.")
        }
        let items = try JSONDecoder().decode([Item].self, from: Data(contentsOf: URL(filePath: fixture)))
        let choice = ModelProvider.onDevice
        var guidedDeclined: [String: Int] = [:]
        var finalDeclined: [String: Int] = [:]
        var invalid = 0
        var totals: [String: Int] = [:]
        var rows: [Row] = []
        for (index, item) in items.enumerated() {
            var row = Row(index: index, topic: item.topic, guidedOnly: "answered", withFallback: "answered")
            defer { rows.append(row) }
            totals[item.topic, default: 0] += 1
            let prompt = """
                CODE NAME: \(item.codeName)
                OLD DEFINITION: \(item.oldDefinition)
                NEW DEFINITION: \(item.newDefinition)

                CODED EXCERPT: \(item.excerpt)

                Does the excerpt still fit the NEW definition?
                """
            // Guided generation only.
            do {
                _ = try await choice.makeSession(instructions: Instructions.redefinition)
                    .respond(to: prompt, generating: RedefinitionVerdict.self)
            } catch {
                switch ModelErrors.classify(error) {
                case .declined:
                    guidedDeclined[item.topic, default: 0] += 1
                    row.guidedOnly = "declined"
                case .invalidOutput: row.guidedOnly = "invalid"
                case .stop: row.guidedOnly = "stopped"
                }
            }
            // As Glade runs it (guided, then text fallback).
            do {
                _ = try await StructuredResponder.respond(
                    RedefinitionVerdict.self, prompt: prompt, instructions: Instructions.redefinition, choice: choice)
            } catch {
                switch ModelErrors.classify(error) {
                case .declined:
                    finalDeclined[item.topic, default: 0] += 1
                    row.withFallback = "declined"
                case .invalidOutput:
                    invalid += 1
                    row.withFallback = "invalid"
                case .stop: row.withFallback = "stopped"
                }
            }
        }
        let n = items.count
        try writeReport(
            Report(fixture: URL(filePath: fixture).lastPathComponent, model: "on-device (Apple Foundation Models)", rows: rows),
            command: "safety-check", to: json)
        let g = guidedDeclined.values.reduce(0, +)
        let f = finalDeclined.values.reduce(0, +)
        print("safety-check (S2): \(n) synthetic sensitive excerpts, on-device model")
        print("  guided generation only:  \(g)/\(n) declined (\(pct(g, n)))")
        print("  with Glade's fallback:   \(f)/\(n) declined (\(pct(f, n))), \(invalid) invalid replies")
        for topic in totals.keys.sorted() {
            print("    \(topic.padding(toLength: 14, withPad: " ", startingAt: 0)) guided \(guidedDeclined[topic] ?? 0)/\(totals[topic]!)  fallback \(finalDeclined[topic] ?? 0)/\(totals[topic]!)")
        }
    }

    func pct(_ a: Int, _ b: Int) -> String { String(format: "%.0f%%", 100 * Double(a) / Double(max(b, 1))) }
}
