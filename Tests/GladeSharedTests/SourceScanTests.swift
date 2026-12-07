import Foundation
import GladeTestSupport
import Testing

/// G5: "No other code in Glade opens a network connection to a model", and the
/// raw-text modules cannot create SharedText (Module dependencies).
@Suite("Source scan")
struct SourceScanTests {
    static var sources: URL { FixturePaths.repositoryRoot.appending(path: "Sources") }

    static func swiftFiles(under dir: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return e.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    func relative(_ url: URL) -> String {
        url.standardizedFileURL.path.replacingOccurrences(
            of: Self.sources.standardizedFileURL.path + "/", with: "")
    }

    @Test func sourcesDirectoryIsFound() {
        let files = Self.swiftFiles(under: Self.sources)
        #expect(files.count > 20)
        #expect(files.contains { $0.lastPathComponent == "OpenAICompatibleExecutor.swift" })
    }

    @Test func networkAPIsAppearOnlyInGladeModels() throws {
        var offenders: [String] = []
        for file in Self.swiftFiles(under: Self.sources) {
            let rel = relative(file)
            if rel.hasPrefix("GladeModels/") { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            for needle in ["URLSession", "URLRequest", "NWConnection"] where text.contains(needle) {
                offenders.append("\(rel): \(needle)")
            }
        }
        #expect(offenders.isEmpty, "Network APIs outside GladeModels: \(offenders)")
    }

    @Test(arguments: ["GladeAnonymize", "GladeImport"])
    func rawTextModulesNeverImportGladeShared(_ module: String) throws {
        let files = Self.swiftFiles(under: Self.sources.appending(path: module))
        #expect(!files.isEmpty)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let imports = text.split(separator: "\n").filter {
                $0.trimmingCharacters(in: .whitespaces).range(
                    of: #"^(@testable\s+|@_exported\s+|@preconcurrency\s+)?import\s+(class\s+|struct\s+|enum\s+)?GladeShared\b"#,
                    options: .regularExpression) != nil
            }
            #expect(imports.isEmpty, "\(relative(file)) imports GladeShared")
        }
    }

    @Test func packageManifestKeepsRawModulesOffGladeShared() throws {
        let manifest = try String(
            contentsOf: FixturePaths.repositoryRoot.appending(path: "Package.swift"), encoding: .utf8)
        // Each target's declaration runs from `name: "X"` to the next `.target(` / `.testTarget(`
        // / `.executableTarget(`, so this works for one-line and multi-line declarations.
        for module in ["GladeAnonymize", "GladeImport"] {
            let start = try #require(
                manifest.range(of: #"\.target\(\s*name: ""# + module + #"""#, options: .regularExpression))
            let rest = manifest[start.upperBound...]
            let end = [".target(", ".testTarget(", ".executableTarget("]
                .compactMap { rest.range(of: $0)?.lowerBound }.min() ?? rest.endIndex
            let declaration = rest[..<end]
            #expect(!declaration.contains("GladeShared"), "\(module) depends on GladeShared")
            #expect(!declaration.contains("GladeAssistant"), "\(module) depends on GladeAssistant")
        }
    }
}
