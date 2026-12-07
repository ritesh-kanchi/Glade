import ArgumentParser
import Foundation
import GladeEmbeddings
import GladeImport
import GladeModels

/// Reports which on-device capabilities this Mac has, so a results run can
/// say which checks it could perform and skip the rest instead of failing.
struct EnvironmentCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "environment",
        abstract: "Report on-device capabilities the checks depend on.")

    @Option(help: "Write the report as JSON to this path.") var json: String?
    @Option(help: "Speech locale to check.") var locale = "en-US"

    struct Report: Encodable {
        var appleIntelligence: Bool
        var contextualEmbeddings: Bool
        var speechAssets: Bool
        var speechLocale: String
        var diarizationModels: Bool
    }

    func run() async throws {
        let report = Report(
            appleIntelligence: ModelProvider.isAppleIntelligenceAvailable,
            contextualEmbeddings: (try? ContextualEmbeddingProvider())?.hasAssets ?? false,
            speechAssets: await Transcriber.assetsInstalled(locale: Locale(identifier: locale)),
            speechLocale: locale,
            diarizationModels: FluidDiarizer.modelsAvailable)
        print("environment:")
        print("  Apple Intelligence (on-device model): \(report.appleIntelligence)")
        print("  NLContextualEmbedding assets:         \(report.contextualEmbeddings)")
        print("  speech files (\(locale)):".padding(toLength: 40, withPad: " ", startingAt: 0) + "\(report.speechAssets)")
        print("  bundled diarization models:           \(report.diarizationModels)")
        try writeReport(report, command: "environment", to: json)
    }
}
