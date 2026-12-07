#if DEBUG
    import CoreData
    import Foundation
    import GladeCollab
    import GladeStore
    import SwiftUI
    import UIKit

    /// Debug-only walkthrough: launch with `-GladeDemo` to load the sample
    /// project, open it, and step through the main iPad states.
    ///
    /// Each state is announced by writing `<name>.ready` into
    /// `tmp/glade-demo/` in the app's data container; the app then waits (up to
    /// 30 s) for a matching `<name>.ack` so a host script can take a simulator
    /// screenshot (`xcrun simctl io <udid> screenshot`). `done` marks the end.
    /// (iPadOS ignores orientation requests from resizable apps, so rotate the
    /// simulator itself for landscape captures.)
    @MainActor
    enum DebugDemo {
        static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-GladeDemo") }
        static var compact: Bool { ProcessInfo.processInfo.arguments.contains("-GladeDemoCompact") }
        static var dir: URL { FileManager.default.temporaryDirectory.appending(path: "glade-demo") }

        /// `-GladeDemoPosture columns|stacked|propped`: fakes a fold (see FoldReader).
        static var forcedPosture: String? {
            let args = ProcessInfo.processInfo.arguments
            guard let i = args.firstIndex(of: "-GladeDemoPosture"), args.indices.contains(i + 1) else { return nil }
            return args[i + 1]
        }

        /// Appends what the window reports about its fold to `fold.txt`.
        static func logFold(size: CGSize, divisions: [CGRect], note: String = "") {
            guard isEnabled else { return }
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.map { s in
                "scene screen \(s.screen.bounds.size) scale \(s.screen.scale) window \(s.windows.first?.bounds.size ?? .zero) "
                    + "h \(s.traitCollection.horizontalSizeClass.rawValue) v \(s.traitCollection.verticalSizeClass.rawValue)"
            }
            let line = "\(note) size \(Int(size.width))x\(Int(size.height)) idiom \(UIDevice.current.userInterfaceIdiom.rawValue) "
                + "divisions \(divisions.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" }) "
                + scenes.joined(separator: "; ") + "\n"
            let url = dir.appending(path: "fold.txt")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile()
                h.write(Data(line.utf8))
                try? h.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }

        static func openSampleIfNeeded(app: AppModel) async {
            guard isEnabled else { return }
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            while app.coderID == nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard let p = try? app.loadSampleProject() else { return }
            // `-GladeDemoGrid`: a few empty projects in other colors, to fill the grid.
            if ProcessInfo.processInfo.arguments.contains("-GladeDemoGrid"), let ctx = app.editContext() {
                p.accent = .indigo
                let service = ProjectService(ctx)
                for (name, accent) in [("Clinic Staff Interviews", ProjectAccent.orange), ("Pilot Study", .teal), ("Untitled Project", .glade)] {
                    if let q = try? service.create(name: name) { try? service.setAccent(accent, of: q) }
                }
            }
            await step("0-project-list", delay: 1.5)
            app.openProjectRequest = p.id
        }

        static func run(_ model: WorkspaceModel) {
            guard isEnabled else { return }
            Task {
                try? await Task.sleep(for: .seconds(1.5))

                // `-GladeDemoUndo`: apply, undo, redo through the scene's undo
                // manager, then ask to remove another coder's coding.
                if ProcessInfo.processInfo.arguments.contains("-GladeDemoUndo") {
                    await undoCheck(model)
                    try? Data().write(to: dir.appending(path: "done"))
                    return
                }

                // `-GladeDemoPlayback`: only the follow-along playback bar.
                if ProcessInfo.processInfo.arguments.contains("-GladeDemoPlayback") {
                    await playback(model)
                    try? Data().write(to: dir.appending(path: "done"))
                    return
                }

                // 1. Transcript with a selected excerpt, its quick-code popover,
                // then the inspector (Details).
                if let t = model.transcript,
                    let c = t.orderedTurns.flatMap(\.codings)
                        .filter({ $0.coderID == model.coderID && $0.turn?.speakerRole == .interviewee })
                        .sorted(by: { ($0.turn?.index ?? 0, $0.startOffset) < ($1.turn?.index ?? 0, $1.startOffset) })
                        .dropFirst(2).first
                {
                    model.reveal(c)
                }
                try? await Task.sleep(for: .seconds(1))
                model.requestQuickCode()
                await step("1a-quick-code-popover", delay: 1.5)
                model.quickCode = nil
                try? await Task.sleep(for: .seconds(0.8))
                model.open(.selection)
                await step("1-transcript-selection")

                // 2. Codebook → one code's excerpts.
                model.showInspector = false
                await sheetDismissed()
                let codes = model.project.activeCodes
                let code = codes.first { $0.name == "Workarounds" } ?? codes.max { $0.codings.count < $1.codings.count }
                model.compactColumn = .sidebar
                model.sidebarPath = [.panel(.codebook)]
                await step("2a-codebook-list", delay: 1.0)
                if let code { model.sidebarPath = [.panel(.codebook), .code(code.objectID)] }
                await step("2b-code-excerpts", delay: 1.0)
                if let first = code.map({ model.visibleCodings(of: $0) })?.dropFirst(3).first {
                    model.reveal(first)
                    await step("2c-code-excerpt-jump", delay: 1.0)
                }

                // 3. Filter with the two codes that most often share text.
                model.filterCodes = Set(coOccurringPair(model))
                model.filterMatch = .all
                model.compactColumn = .sidebar
                model.sidebarPath = [.panel(.filter)]
                await step("3-filter-two-codes", delay: 1.0)

                // 4. Review queue (an inspector panel).
                model.compactColumn = .detail
                model.open(.review)
                await step("4-review-queue", delay: 1.0)

                // 5. Disagreements in All view.
                model.viewMode = .all
                model.open(.disagreements)
                await step("5-disagreements", delay: 1.0)
                model.viewMode = .individual
                model.showInspector = false
                model.inspectorTab = .selection
                model.sidebarPath = []
                await sheetDismissed()

                // 6. Import review of the sample interview.
                model.showImport = true
                for _ in 0..<600 where model.demoImportStep != "review" { try? await Task.sleep(for: .milliseconds(100)) }
                await step("6-import-review", delay: 1.5)
                model.showImport = false

                // 6b. Audio import of the sample recording up to the cleanup step
                // (or the error the importer reports).
                try? await Task.sleep(for: .seconds(1.5))
                model.demoAudioMode = "full"
                model.showImport = true
                try? await Task.sleep(for: .seconds(4))
                await step("6b-audio-transcribing", delay: 0)
                let start = Date()
                while Date().timeIntervalSince(start) < 240,
                    model.demoImportStep != "cleanup", !model.demoImportStep.hasPrefix("error")
                {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                print("GLADE_DEMO audio import: \(model.demoImportStep) after \(Int(Date().timeIntervalSince(start))) s")
                try? model.demoImportStep.write(
                    to: dir.appending(path: "audio-result.txt"), atomically: true, encoding: .utf8)
                await step(model.demoImportStep == "cleanup" ? "6c-audio-cleanup" : "6c-audio-error", delay: 1.5)
                model.showImport = false

                // 6d. If transcription is unavailable, check speaker separation and the
                // cleanup step on their own.
                if model.demoImportStep != "cleanup" {
                    try? await Task.sleep(for: .seconds(1.5))
                    model.demoAudioMode = "diarize"
                    model.showImport = true
                    try? await Task.sleep(for: .seconds(1))
                    let t0 = Date()
                    while Date().timeIntervalSince(t0) < 240,
                        !model.demoImportStep.hasPrefix("cleanup"), !model.demoImportStep.hasPrefix("error")
                    {
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                    if model.demoImportStep.hasPrefix("error") {
                        try? model.demoImportStep.write(
                            to: dir.appending(path: "diarize-result.txt"), atomically: true, encoding: .utf8)
                    }
                    await step(model.demoImportStep.hasPrefix("cleanup") ? "6d-cleanup-diarization-only" : "6d-diarization-error", delay: 1.5)
                    model.showImport = false
                }
                model.demoAudioMode = ""

                // 7. Back to the transcript with the sidebar and nothing selected.
                model.selection = nil
                model.compactColumn = .sidebar
                await step("7-workspace-home", delay: 1.5)

                // 8. Highlighting one code, with the inspector's empty state.
                model.compactColumn = .detail
                model.highlightedCode = model.project.activeCodes.first { $0.name == "Workarounds" }
                model.showInspector = true
                await step("8-highlight-code", delay: 1.5)
                model.showInspector = false
                model.highlightedCode = nil
                await sheetDismissed()

                // 9. New Code sheet and Project Settings sheet.
                model.showNewCode = true
                await step("9-new-code", delay: 1.5)
                model.showNewCode = false
                try? await Task.sleep(for: .seconds(1))
                model.showProjectSettings = true
                await step("10-project-settings", delay: 1.5)
                model.showProjectSettings = false

                try? Data().write(to: dir.appending(path: "done"))
                print("GLADE_DEMO done \(dir.path)")
            }
        }

        /// Attaches the bundled sample recording to the first transcript (with
        /// turn times spread over it, since the sample text has none) and
        /// plays it, to show the playback bar and the sentence marker.
        static func playback(_ model: WorkspaceModel) async {
            let app = model.app
            guard let t = model.transcript, let id = t.id, let src = app.sampleRecordingURL else { return }
            let name = "demo-\(id.uuidString).wav"
            let dest = app.controller.rawMediaDirectory.appending(path: name)
            try? FileManager.default.createDirectory(
                at: app.controller.rawMediaDirectory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.copyItem(at: src, to: dest) }
            let moc = app.controller.viewContext
            if app.audioURL(for: t) == nil {
                let media = RawMedia(context: moc)
                media.id = UUID()
                media.transcriptID = id
                media.relativePath = name
                media.duration = 62
            }
            let turns = t.orderedTurns
            let total = Double(turns.reduce(0) { $0 + ($1.text as NSString).length })
            var at = 0.0
            for turn in turns {
                let d = 62 * Double((turn.text as NSString).length) / max(total, 1)
                turn.startTime = at
                turn.endTime = at + d
                at += d
            }
            try? moc.save()
            model.selection = nil
            try? await Task.sleep(for: .seconds(1))
            model.play(t, from: 8)
            await step("11-playback", delay: 2.5)
            app.player.pauseTranscript()
        }

        /// Applies a code to fresh text, undoes and redoes it, and writes the
        /// coding counts to `undo-result.txt` ("before after-apply after-undo
        /// after-redo action-name"), then shows the confirmation for removing
        /// another coder's coding.
        static func undoCheck(_ model: WorkspaceModel) async {
            var log: [String] = []
            guard let t = model.transcript,
                let turn = t.orderedTurns.first(where: { $0.speakerRole == .interviewee && ($0.text as NSString).length > 20 }),
                let code = model.project.activeCodes.first
            else {
                try? "no turn".write(to: dir.appending(path: "undo-result.txt"), atomically: true, encoding: .utf8)
                return
            }
            for _ in 0..<50 where model.undoManager == nil { try? await Task.sleep(for: .milliseconds(100)) }
            let count = { model.app.controller.viewContext.fetchAll(Coding.self).count }
            let sel = TurnSelection(turn: turn, range: NSRange(location: (turn.text as NSString).length - 10, length: 10))
            log.append("\(count())")
            model.applyCode(code, to: sel)
            log.append("\(count())")
            let name = model.undoManager?.undoActionName ?? "-"
            model.undoManager?.undo()
            log.append("\(count())")
            model.undoManager?.redo()
            log.append("\(count())")
            log.append(name.replacingOccurrences(of: " ", with: "_"))
            // The rotor's stops, built the way TranscriptViewiOS builds them.
            var offset = 0
            let ranges = t.orderedTurns.map { turn -> (turn: SpeakerTurn, range: NSRange) in
                defer { offset += (turn.text as NSString).length + 1 }
                return (turn, NSRange(location: offset, length: (turn.text as NSString).length))
            }
            let items = model.rotorItems(notes: false, turnRanges: ranges)
            log.append("rotor:\(items.count)")
            log.append("first:\(items.first?.label ?? "-")")
            try? log.joined(separator: " ").write(to: dir.appending(path: "undo-result.txt"), atomically: true, encoding: .utf8)
            model.viewMode = .all
            if let other = t.orderedTurns.flatMap(\.codings).first(where: { $0.coderID != model.coderID }) {
                model.reveal(other)
                try? await Task.sleep(for: .seconds(1))
                model.removeCoding(other)
                await step("undo-confirm-removal", delay: 1.5)
            }
        }

        /// On iPhone the inspector is a sheet; UIKit drops a presentation that
        /// starts while another sheet is still dismissing, so wait it out.
        static func sheetDismissed() async {
            if UIDevice.current.userInterfaceIdiom == .phone { try? await Task.sleep(for: .milliseconds(700)) }
        }

        static func step(_ name: String, delay: Double = 1.2) async {
            try? await Task.sleep(for: .seconds(delay))
            try? Data().write(to: dir.appending(path: "\(name).ready"))
            print("GLADE_DEMO ready \(name)")
            let ack = dir.appending(path: "\(name).ack")
            for _ in 0..<300 {
                if FileManager.default.fileExists(atPath: ack.path) { return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }


        /// The two codes whose visible codings overlap most often.
        static func coOccurringPair(_ model: WorkspaceModel) -> [Code] {
            var counts: [[NSManagedObjectID]: (Int, [Code])] = [:]
            for t in model.project.orderedTranscripts {
                for turn in t.orderedTurns {
                    let cs = model.visibleCodings(in: turn)
                    for (i, a) in cs.enumerated() {
                        for b in cs.dropFirst(i + 1) {
                            guard let ca = a.code, let cb = b.code, ca != cb,
                                NSIntersectionRange(a.range, b.range).length > 0
                            else { continue }
                            let pair = [ca, cb].sorted { $0.name < $1.name }
                            let key = pair.map(\.objectID)
                            counts[key, default: (0, pair)].0 += 1
                        }
                    }
                }
            }
            return counts.values.max { $0.0 < $1.0 }?.1 ?? Array(model.project.activeCodes.prefix(2))
        }
    }
#endif
