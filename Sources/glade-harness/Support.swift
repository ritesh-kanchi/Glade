import ArgumentParser
import Foundation
import FoundationModels
import GladeModels
import GladeStore
import GladeTestSupport

enum ModelOption: String, ExpressibleByArgument, CaseIterable {
    case mock, ondevice, outside
}

enum HarnessError: Error, CustomStringConvertible {
    case message(String)
    var description: String {
        switch self { case .message(let m): m }
    }
}

/// A deterministic mock "reviewer": an excerpt that mentions policy-type
/// limits no longer fits a narrowed code and moves to a shortlisted code
/// whose line mentions policy; everything else still fits.
func heuristicMockScript() -> MockScript {
    MockScript { req in
        if req.schemaName == "CodeSuggestions" {
            let keys = shortlistKeys(req.prompt).prefix(2)
            return .value(
                CodeSuggestions(items: keys.map { .init(codeKey: $0.key, reason: "Mock: matches \($0.name).") }))
        }
        let excerpt = (section(req.prompt, "TURN CONTAINING THE EXCERPT: ") + " "
            + section(req.prompt, "CODED EXCERPT: ")).lowercased()
        let policyWords = [
            "policy", "rule", "administration", "irb", "approval", "dean", "department", "compliance",
            "banned", "ban ", "not allowed", "prohibit", "forbid", "integrity",
        ]
        if policyWords.contains(where: excerpt.contains) {
            let key = shortlistKeys(req.prompt).first { $0.name.lowercased().contains("policy") }?.key
            return .value(
                RedefinitionVerdict(
                    verdict: .noLongerFits, suggestedCodeKey: key,
                    reason: "Mock: describes a policy limit, not a software limit."))
        }
        return .value(RedefinitionVerdict(verdict: .stillFits, reason: "Mock: still within the new definition."))
    }
}

func section(_ prompt: String, _ header: String) -> String {
    guard let r = prompt.range(of: header) else { return "" }
    let rest = prompt[r.upperBound...]
    return String(rest.prefix { $0 != "\n" })
}

/// Parses shortlist lines of the form "c3 = Name: Definition".
func shortlistKeys(_ prompt: String) -> [(key: String, name: String)] {
    prompt.split(separator: "\n").compactMap { line in
        guard let m = line.wholeMatch(of: /^(c\d{1,2}) = ([^:]+):.*$/) else { return nil }
        return (String(m.1), String(m.2))
    }
}

func makeProvider(
    _ option: ModelOption, outsideURL: String?, outsideModel: String?, timeout: Double = 60
) throws -> ModelProvider {
    switch option {
    case .mock:
        return ModelProvider(override: MockLanguageModel(script: heuristicMockScript()), name: "mock")
    case .ondevice:
        guard ModelProvider.isAppleIntelligenceAvailable else {
            throw HarnessError.message("Apple Intelligence is not available on this Mac.")
        }
        return ModelProvider()
    case .outside:
        guard let s = outsideURL, let url = URL(string: s), let name = outsideModel else {
            throw HarnessError.message("--outside-url and --outside-model are required with --model outside.")
        }
        return ModelProvider {
            OutsideModelSettings(baseURL: url, modelName: name, supportsGuidedGeneration: true, timeout: timeout)
        }
    }
}

func fmt(_ seconds: Double) -> String { String(format: "%.3fs", seconds) }

/// Writes a command's raw measurements as JSON when `--json <path>` is given.
/// The file holds every per-item row a figure or table is computed from, plus
/// the exact arguments, so results can be re-plotted without rerunning.
struct HarnessReport<R: Encodable>: Encodable {
    var command: String
    var arguments: [String]
    var finishedAt: Date
    var results: R
}

func writeReport<T: Encodable>(_ results: T, command: String, to path: String?) throws {
    guard let path else { return }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let report = HarnessReport(
        command: command, arguments: Array(CommandLine.arguments.dropFirst()), finishedAt: Date(), results: results)
    let url = URL(filePath: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try encoder.encode(report).write(to: url)
}

func time<T>(_ body: () throws -> T) rethrows -> (T, Double) {
    let start = Date()
    let r = try body()
    return (r, Date().timeIntervalSince(start))
}
