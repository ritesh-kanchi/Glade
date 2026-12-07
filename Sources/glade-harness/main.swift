import ArgumentParser
import Foundation

@main
struct GladeHarness: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "glade-harness",
        abstract: "Repeatable checks of Glade's assistant, anonymizer, and performance targets.",
        subcommands: [EnvironmentCommand.self, ReplayCommand.self, LeakTestCommand.self, PerfCommand.self, SafetyCheckCommand.self, EmbeddingCheckCommand.self, AudioImportCommand.self])
}
