import Foundation
import GladeStore

public enum TextImportError: Error, LocalizedError, Equatable {
    case notUTF8(fileName: String)
    case empty(fileName: String)

    public var errorDescription: String? {
        switch self {
        case .notUTF8(let f): "\"\(f)\" is not a UTF-8 text file. Save it as UTF-8 and try again."
        case .empty(let f): "\"\(f)\" contains no transcript text."
        }
    }
}

/// Imports a plain-text transcript (local only). Rules:
/// - a line matching `^([^:]{1,40}):\s` starts a new turn with that speaker label;
/// - a line without a match is added to the previous turn after a line break;
/// - text before the first labeled line becomes one turn labeled "Unknown";
/// - blank lines are dropped.
public enum TextImporter {
    nonisolated(unsafe) private static let labelPattern = /^([^:]{1,40}):\s(.*)$/

    public static func read(_ url: URL) throws -> [RawTurn] {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw TextImportError.notUTF8(fileName: url.lastPathComponent)
        }
        let turns = parse(text)
        guard !turns.isEmpty else { throw TextImportError.empty(fileName: url.lastPathComponent) }
        return turns
    }

    public static func parse(_ text: String) -> [RawTurn] {
        var turns: [RawTurn] = []
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if let m = line.wholeMatch(of: labelPattern) {
                let label = String(m.1).trimmingCharacters(in: .whitespaces)
                let body = String(m.2).trimmingCharacters(in: .whitespaces)
                turns.append(RawTurn(speakerLabel: label, text: body))
            } else if turns.isEmpty {
                turns.append(RawTurn(speakerLabel: "Unknown", text: line.trimmingCharacters(in: .whitespaces)))
            } else {
                let cont = line.trimmingCharacters(in: .whitespaces)
                turns[turns.count - 1].text += turns[turns.count - 1].text.isEmpty ? cont : "\n" + cont
            }
        }
        return turns.filter { !$0.text.isEmpty }
    }
}
