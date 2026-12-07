#if DEBUG
    import AVFoundation
    import AppKit
    import GladeCodebook
    import GladeStore
    import SwiftUI

    /// Debug-only self-check: launch with `-GladeDemo` to load the sample
    /// project, open it, step through the main panels, and write a PNG of each
    /// window state into the app's temporary folder. The app then quits.
    @MainActor
    enum DebugSnapshot {
        static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-GladeDemo") }
        static var outputDir: URL { URL(filePath: NSTemporaryDirectory()).appending(path: "glade-snapshots") }

        static var openWindow: OpenWindowAction?

        static func openSampleIfNeeded(app: AppModel, openWindow: OpenWindowAction) {
            guard isEnabled else { return }
            Self.openWindow = openWindow
            Task {
                while app.coderID == nil { try? await Task.sleep(for: .milliseconds(100)) }
                guard let p = try? app.loadSampleProject(), let id = p.id else { return }
                openWindow(id: "workspace", value: id)
            }
        }

        static var wantsAudio: Bool { isEnabled }

        /// SwiftUI sometimes launches this sandboxed app with no window (for
        /// example while the screen is locked). For the demo run, open the
        /// project list through Window > Projects, as a user would.
        static func ensureProjectsWindow() {
            guard isEnabled else { return }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                guard !NSApp.windows.contains(where: \.isVisible) else { return }
                performMenuItem { $0 == "Projects" }
            }
        }

        /// Writes the menu bar (titles and key equivalents) to menus.txt.
        static func dumpMenus() {
            func lines(_ menu: NSMenu, _ depth: Int) -> [String] {
                menu.items.filter { !$0.isHidden }.flatMap { item -> [String] in
                    if item.isSeparatorItem { return [String(repeating: "  ", count: depth) + "—"] }
                    var mods = ""
                    let m = item.keyEquivalentModifierMask
                    if m.contains(.control) { mods += "⌃" }
                    if m.contains(.option) { mods += "⌥" }
                    if m.contains(.shift) { mods += "⇧" }
                    if m.contains(.command) { mods += "⌘" }
                    let key = item.keyEquivalent.isEmpty ? "" : "  [\(mods)\(item.keyEquivalent.uppercased())]"
                    let line = String(repeating: "  ", count: depth) + item.title + key + (item.isEnabled ? "" : "  (disabled)")
                    return [line] + (item.submenu.map { lines($0, depth + 1) } ?? [])
                }
            }
            guard let menu = NSApp.mainMenu else { return }
            try? lines(menu, 0).joined(separator: "\n").write(
                to: outputDir.appending(path: "menus.txt"), atomically: true, encoding: .utf8)
        }

        /// Runs the first menu bar item whose title matches.
        static func performMenuItem(_ matches: (String) -> Bool) {
            for top in NSApp.mainMenu?.items ?? [] {
                guard let sub = top.submenu, let i = sub.items.firstIndex(where: { matches($0.title) }) else { continue }
                sub.performActionForItem(at: i)
                return
            }
        }

        /// Posted to move the import sheet from cleanup to the privacy check.
        static let advanceImport = Notification.Name("GladeDebugAdvanceImport")

        static func run(_ model: WorkspaceModel) {
            guard isEnabled else { return }
            try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                // `-GladeDemoUndo`: apply, undo, redo through the window's undo
                // manager; counts and the Edit menu go to undo-result.txt and
                // menus.txt, then the removal confirmation is snapped.
                if ProcessInfo.processInfo.arguments.contains("-GladeDemoUndo") {
                    await undoCheck(model)
                    NSApp.terminate(nil)
                    return
                }
                dumpMenus()
                // Dark mode (the system appearance on this Mac), then light mode.
                for (suffix, appearance) in [("", NSAppearance.Name?.none), ("-light", .aqua)] {
                    NSApp.appearance = appearance.flatMap(NSAppearance.init(named:))
                    model.viewMode = .individual
                    model.highlightedCode = nil
                    // 1. Transcript with a selected excerpt.
                    model.tab = .transcripts
                    if let t = model.transcript,
                        let c = t.orderedTurns.flatMap(\.codings).filter({ $0.coderID == model.coderID }).min(by: {
                            ($0.turn?.index ?? 0) < ($1.turn?.index ?? 0)
                        })
                    {
                        model.reveal(c)
                    }
                    model.inspectorTab = .selection
                    model.showInspector = false
                    await snap("1-transcript-selection" + suffix)
                    model.showInspector = true
                    // 2. Codebook tab: a code and its excerpts.
                    model.tab = .codebook
                    if let w = model.project.activeCodes.first(where: { $0.name == "Workarounds" }) {
                        model.selectedCodes = [w.objectID]
                    }
                    model.inspectorTab = .review
                    await snap("2-codebook-code" + suffix)
                    // 3. Filter tab: two codes, All view.
                    model.viewMode = .all
                    model.tab = .filter
                    model.filterCodes = Set(
                        model.project.activeCodes.filter { ["AI trust", "Trust in AI"].contains($0.name) }.map(\.objectID))
                    model.filterMatch = .any
                    model.inspectorTab = .disagreements
                    await snap("3-filter-any" + suffix)
                    model.filterMatch = .all
                    await snap("4-filter-all" + suffix)
                }
                // Light mode extras: highlighting a code, notes, popover, sheets, Settings.
                model.tab = .transcripts
                model.highlightedCode = model.project.activeCodes.first { $0.name == "Workarounds" }
                model.inspectorTab = .notes
                await snap("5-highlight-notes-light")
                model.highlightedCode = nil
                model.inspectorTab = .notices
                model.startNewCode()
                await snap("6-new-code-light", delay: 1.2)
                model.showNewCode = false
                try? await Task.sleep(for: .seconds(0.5))
                model.showProjectSettings = true
                await snap("7-project-settings-light", delay: 1.2)
                model.showProjectSettings = false
                try? await Task.sleep(for: .seconds(0.8))
                let before = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
                performMenuItem { $0.hasPrefix("Settings") }
                await snap("8-settings-light", delay: 1.5)
                for w in NSApp.windows where w.isVisible && !before.contains(ObjectIdentifier(w)) { w.close() }
                // New in the UI pass: quick-code popover, follow-along playback,
                // the overlap chart, and a transcript in its own window (light).
                NSApp.appearance = NSAppearance(named: .aqua)
                model.showInspector = false
                model.viewMode = .individual
                model.tab = .transcripts
                attachSampleRecording(model)
                if let t = model.transcript, let turn = t.orderedTurns.first(where: { $0.speakerRole != .interviewer }) {
                    let len = (turn.text as NSString).length
                    model.selection = TurnSelection(turn: turn, range: NSRange(location: 0, length: min(len, 40)))
                    model.focus = turn.objectID
                    model.focusToken &+= 1
                    try? await Task.sleep(for: .seconds(0.6))
                    model.requestQuickCode()
                    await snap("12-quick-code-popover-light", delay: 1.2)
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    for w in NSApp.windows where w.className.contains("Popover") { w.orderOut(nil) }
                    model.selection = nil
                    let mid = (t.orderedTurns.dropFirst(2).first?.startTime ?? 0) + 1
                    model.seek(t, to: mid)
                    await snap("13-playback-light", delay: 1.2)
                    NSApp.appearance = nil
                    await snap("13-playback-dark", delay: 1.0)
                    NSApp.appearance = NSAppearance(named: .aqua)
                    model.app.player.stop()
                }
                model.viewMode = .all
                model.tab = .filter
                model.filterCodes = Set(
                    model.project.activeCodes.filter { ["AI trust", "Trust in AI", "Policy friction", "Workarounds"].contains($0.name) }
                        .map(\.objectID))
                model.filterMatch = .any
                await snap("14-filter-chart-light", delay: 1.2)
                NSApp.appearance = nil
                await snap("14-filter-chart-dark", delay: 1.0)
                NSApp.appearance = NSAppearance(named: .aqua)
                model.tab = .transcripts
                if let t = model.transcript, let id = model.windowID(for: t) { openWindow?(id: "transcript", value: id) }
                await snap("15-transcript-window-light", delay: 2.0)
                for w in NSApp.windows where w.isVisible && w.title == model.transcript?.title { w.close() }
                // Audio import to the cleanup step, then the privacy check (dark).
                NSApp.appearance = nil
                model.viewMode = .individual
                model.tab = .transcripts
                model.inspectorTab = .selection
                model.showImport = true
                await snap("9-import-progress", delay: 2.0)
                await snap("10-import-cleanup", delay: 25.0)
                NotificationCenter.default.post(name: advanceImport, object: nil)
                await snap("11-import-review", delay: 8.0)
                print("GLADE_SNAPSHOTS \(outputDir.path)")
                NSApp.terminate(nil)
            }
        }

        /// Links the bundled sample recording to the first sample transcript
        /// and spreads its turns across the recording, so the playback bar and
        /// sentence marker can be captured. Debug snapshots only.
        static func attachSampleRecording(_ model: WorkspaceModel) {
            let app = model.app
            guard let t = model.transcript, let tid = t.id, !app.hasAudio(t),
                let src = app.sampleRecordingURL
            else { return }
            let moc = app.controller.viewContext
            let name = "debug-sample-\(tid.uuidString).wav"
            let dst = app.controller.rawMediaDirectory.appending(path: name)
            try? FileManager.default.createDirectory(at: app.controller.rawMediaDirectory, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: src, to: dst)
            let duration = (try? AVAudioPlayer(contentsOf: dst))?.duration ?? 60
            let media = app.controller.insertLocal(RawMedia.self, in: moc)
            media.id = UUID()
            media.transcriptID = tid
            media.relativePath = name
            media.duration = duration
            let turns = t.orderedTurns
            let total = Double(max(turns.reduce(0) { $0 + ($1.text as NSString).length }, 1))
            var clock = 0.0
            for turn in turns where turn.endTime <= 0 {
                let share = duration * Double((turn.text as NSString).length) / total
                turn.startTime = clock
                turn.endTime = clock + share
                clock += share
            }
            try? moc.save()
        }

        static func undoCheck(_ model: WorkspaceModel) async {
            var log: [String] = []
            guard let t = model.transcript,
                let turn = t.orderedTurns.first(where: { $0.speakerRole == .interviewee && ($0.text as NSString).length > 20 }),
                let code = model.project.activeCodes.first
            else { return }
            for _ in 0..<50 where model.undoManager == nil { try? await Task.sleep(for: .milliseconds(100)) }
            let count = { model.app.controller.viewContext.fetchAll(Coding.self).count }
            let sel = TurnSelection(turn: turn, range: NSRange(location: (turn.text as NSString).length - 10, length: 10))
            log.append("\(count())")
            model.applyCode(code, to: sel)
            log.append("\(count())")
            dumpMenus()
            model.undoManager?.undo()
            log.append("\(count())")
            model.undoManager?.redo()
            log.append("\(count())")
            log.append(model.undoManager?.undoActionName ?? "-")
            try? log.joined(separator: " ").write(
                to: outputDir.appending(path: "undo-result.txt"), atomically: true, encoding: .utf8)
            model.viewMode = .all
            if let other = t.orderedTurns.flatMap(\.codings).first(where: { $0.coderID != model.coderID }) {
                model.reveal(other)
                model.removeCoding(other)
                await snap("undo-confirm-removal", delay: 1.5)
            }
        }

        static func snap(_ name: String, delay: Double = 0.8) async {
            try? await Task.sleep(for: .seconds(delay))
            for (i, w) in NSApp.windows.enumerated() where w.isVisible {
                guard let view = w.contentView?.superview ?? w.contentView,
                    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: outputDir.appending(path: "\(name)-w\(i).png"))
                }
            }
            // GLADE_DEMO_HOLD=<seconds>: pause after each snapshot so an outside
            // tool can capture the real window (Liquid Glass doesn't render
            // into cacheDisplay).
            if let hold = ProcessInfo.processInfo.environment["GLADE_DEMO_HOLD"].flatMap(Double.init) {
                try? "\(name)".write(to: outputDir.appending(path: "holding.txt"), atomically: true, encoding: .utf8)
                try? await Task.sleep(for: .seconds(hold))
            }
        }
    }
#endif
