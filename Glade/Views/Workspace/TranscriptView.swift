import AppKit
import CoreData
import GladeImport
import GladeStore
import SwiftUI

/// The transcript: every speaker turn of one transcript in one text view, with
/// codings highlighted by code color and notes underlined. Selecting text (or
/// clicking an existing excerpt) sets the workspace selection and opens the
/// quick-code popover. While the recording plays, the sentence being spoken
/// is marked and kept in view.
struct TranscriptView: NSViewRepresentable {
    @Environment(WorkspaceModel.self) private var model
    @AppStorage(TranscriptPrefs.fontSizeKey) private var fontSize = TranscriptPrefs.defaultFontSize
    let transcript: Transcript

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        let tv = TranscriptTextView(usingTextLayoutManager: true)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.drawsBackground = true
        tv.backgroundColor = .textBackgroundColor
        tv.textContainerInset = NSSize(width: 28, height: 24)
        tv.delegate = context.coordinator
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.setAccessibilityLabel("Transcript")
        tv.setAccessibilityHelp("Select text to code it. A popover opens where you can type a code name.")
        scroll.documentView = tv

        let c = context.coordinator
        let marker = SentenceMarkerView(frame: tv.bounds)
        marker.autoresizingMask = [.width, .height]
        tv.addSubview(marker)
        c.marker = marker
        c.textView = tv
        tv.setAccessibilityCustomRotors([
            NSAccessibilityCustomRotor(label: "Coded Excerpts", itemSearchDelegate: c),
            NSAccessibilityCustomRotor(label: "Notes", itemSearchDelegate: c),
        ])
        tv.onMouseSelectionEnded = { [weak c] in c?.mouseSelectionEnded() }
        tv.onSpace = { [weak c] in c?.togglePlayback() ?? false }
        c.startPlaybackTimer()
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.timer?.invalidate()
        coordinator.popover?.close()
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.model = model
        c.transcript = transcript
        _ = model.app.changeToken  // re-render on any data change
        let doc = TranscriptDocument.build(transcript: transcript, model: model, fontSize: fontSize)
        if doc.signature != c.signature {
            c.signature = doc.signature
            c.turnRanges = doc.turnRanges
            c.sentences = doc.sentences
            c.isUpdating = true
            c.textView?.textStorage?.setAttributedString(doc.text)
            c.isUpdating = false
            // Force the marker to redraw (and clear) for the new text.
            c.markedSentence = -1
        }
        c.syncSelection(from: model.selection)
        if model.focusToken != c.focusToken {
            c.focusToken = model.focusToken
            c.revealFocus()
        }
        if model.quickCodeToken != c.quickCodeToken {
            c.quickCodeToken = model.quickCodeToken
            DispatchQueue.main.async { c.showQuickCode() }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSPopoverDelegate, NSAccessibilityCustomRotorItemSearchDelegate {
        /// VoiceOver rotors "Coded Excerpts" and "Notes": step through the
        /// visible codings or notes, labeled with code, coder, and quote.
        nonisolated func rotor(
            _ rotor: NSAccessibilityCustomRotor, resultFor search: NSAccessibilityCustomRotor.SearchParameters
        ) -> NSAccessibilityCustomRotor.ItemResult? {
            let notes = rotor.label == "Notes"
            let current = search.currentItem?.targetRange.location
            let forward = search.searchDirection == .next
            // AppKit calls this on the main thread; the result object isn't
            // Sendable, so it's built inside and handed out through a local.
            nonisolated(unsafe) var result: NSAccessibilityCustomRotor.ItemResult?
            MainActor.assumeIsolated {
                guard let tv = textView, let model else { return }
                let items = model.rotorItems(notes: notes, turnRanges: turnRanges)
                guard let item = WorkspaceModel.rotorStep(items, from: current, forward: forward) else { return }
                tv.scrollRangeToVisible(item.range)
                let r = NSAccessibilityCustomRotor.ItemResult(targetElement: tv)
                r.targetRange = item.range
                r.customLabel = item.label
                result = r
            }
            return result
        }

        weak var textView: NSTextView?
        weak var marker: SentenceMarkerView?
        var model: WorkspaceModel?
        var transcript: Transcript?
        var signature = 0
        var turnRanges: [(turn: SpeakerTurn, range: NSRange)] = []
        var sentences: [TranscriptDocument.Sentence] = []
        var isUpdating = false
        var focusToken = 0
        var quickCodeToken = 0
        var popover: NSPopover?
        var timer: Timer?
        var markedSentence: Int?
        private var markedWidth: CGFloat = 0
        /// Set when the popover closes by Escape, Return, or Details, so focus
        /// returns to the transcript; a click elsewhere keeps focus there.
        private var refocusOnClose = false
        /// Height kept clear above the floating playback bar.
        static let playbackBarClearance: CGFloat = 96

        private var hasAudio: Bool {
            guard let model, let transcript else { return false }
            return model.app.hasAudio(transcript)
        }

        /// Scrolls so `range` is visible and not under the playback bar.
        func scrollClear(of range: NSRange) {
            guard let tv = textView else { return }
            tv.scrollRangeToVisible(range)
            guard hasAudio, let last = lineRects(for: range).last else { return }
            let visible = tv.visibleRect
            let limit = visible.maxY - Self.playbackBarClearance
            if last.maxY > limit {
                tv.scroll(NSPoint(x: visible.minX, y: visible.minY + (last.maxY - limit)))
            }
        }

        /// Space in the transcript plays or pauses the recording, as in QuickTime.
        func togglePlayback() -> Bool {
            guard let model, let transcript, hasAudio else { return false }
            model.togglePlayback(transcript)
            return true
        }

        func global(_ sel: TurnSelection) -> NSRange? {
            guard let tr = turnRanges.first(where: { $0.turn == sel.turn }) else { return nil }
            return NSRange(location: tr.range.location + sel.range.location, length: sel.range.length)
        }

        func syncSelection(from sel: TurnSelection?) {
            guard let tv = textView else { return }
            if let sel, let g = global(sel) {
                if tv.selectedRange() != g {
                    isUpdating = true
                    tv.setSelectedRange(g)
                    isUpdating = false
                }
            }
        }

        func revealFocus() {
            guard let tv = textView, let sel = model?.selection, let g = global(sel) else { return }
            scrollClear(of: g)
            tv.showFindIndicator(for: g)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdating, let tv = textView, let model else { return }
            let r = tv.selectedRange()
            guard let tr = turnRanges.first(where: {
                NSLocationInRange(r.location, $0.range) || r.location == $0.range.end
            }) else {
                model.selection = nil
                return
            }
            var local = NSRange(location: r.location - tr.range.location, length: r.length)
            local.length = min(local.length, tr.range.length - local.location)
            if local.length == 0 {
                // A click inside an excerpt selects the shortest visible coding or note there.
                let hits = model.visibleCodings(in: tr.turn).map(\.range)
                    + model.visibleNotes(in: tr.turn).map(\.range)
                if let best = hits.filter({ NSLocationInRange(local.location, $0) }).min(by: { $0.length < $1.length }) {
                    model.selection = TurnSelection(turn: tr.turn, range: best)
                    model.inspectorTab = .selection
                    syncSelection(from: model.selection)
                } else {
                    model.selection = nil
                }
                return
            }
            model.selection = TurnSelection(turn: tr.turn, range: local)
            model.inspectorTab = .selection
        }

        // MARK: Quick-code popover

        /// A mouse drag, double-click, or click on an excerpt just finished.
        func mouseSelectionEnded() {
            guard TranscriptPrefs.showsCodingPopover,
                let tv = textView, tv.selectedRange().length > 0, let model, model.selection != nil,
                // The Selection inspector already shows the same controls.
                !model.showsSelectionInspector
            else { return }
            DispatchQueue.main.async { self.showQuickCode() }
        }

        func showQuickCode() {
            guard let tv = textView, let model, let sel = model.selection, let g = global(sel) else { return }
            let rects = lineRects(for: g)
            guard let anchor = rects.last else { return }
            popover?.close()
            refocusOnClose = false
            let pop = NSPopover()
            pop.behavior = .transient
            pop.animates = true
            pop.delegate = self
            let view = QuickCodeView(
                selection: sel,
                showDetails: { [weak pop, weak model] in
                    pop?.performClose(nil)
                    model?.inspectorTab = .selection
                    model?.showInspector = true
                },
                close: { [weak self, weak pop] in
                    self?.refocusOnClose = true
                    pop?.performClose(nil)
                }
            )
            .environment(model)
            .environment(model.app)
            let host = NSHostingController(rootView: view)
            host.sizingOptions = [.preferredContentSize]
            pop.contentViewController = host
            popover = pop
            // Below the selection's last line (the text view is flipped).
            pop.show(relativeTo: anchor, of: tv, preferredEdge: .maxY)
        }

        func popoverDidClose(_ notification: Notification) {
            guard (notification.object as? NSPopover) === popover else { return }
            popover = nil
            let responder = textView?.window?.firstResponder
            if refocusOnClose || responder == nil || responder === textView?.window {
                textView?.window?.makeFirstResponder(textView)
            }
            refocusOnClose = false
        }

        /// One rectangle per line fragment of `range`, in text view coordinates.
        func lineRects(for range: NSRange) -> [NSRect] {
            guard let tv = textView, let window = tv.window else { return [] }
            var out: [NSRect] = []
            var location = range.location
            let end = range.location + range.length
            while location < end, out.count < 400 {
                var actual = NSRange()
                let screen = tv.firstRect(forCharacterRange: NSRange(location: location, length: end - location), actualRange: &actual)
                guard actual.length > 0 else { break }
                out.append(tv.convert(window.convertFromScreen(screen), from: nil))
                location = actual.location + actual.length
            }
            return out
        }

        // MARK: Follow-along

        func startPlaybackTimer() {
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateSentenceMarker() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }

        /// Marks the sentence at the player's position when this transcript's
        /// recording is loaded, and scrolls it into view as playback moves on.
        func updateSentenceMarker() {
            guard let tv = textView, let marker, let model, let transcript, !transcript.isDeleted else { return }
            let player = model.app.player
            let following = model.isFollowing(transcript) && (player.isTranscriptPlaying || player.currentTime > 0)
            let index = following ? TranscriptDocument.sentenceIndex(in: sentences, at: player.currentTime) : nil
            let width = tv.bounds.width
            guard index != markedSentence || width != markedWidth else { return }
            let moved = index != markedSentence
            markedSentence = index
            markedWidth = width
            guard let index else {
                marker.rects = []
                return
            }
            var range = sentences[index].range
            // Don't mark trailing spaces.
            let ns = tv.string as NSString
            while range.length > 0,
                let scalar = UnicodeScalar(ns.character(at: range.location + range.length - 1)),
                CharacterSet.whitespacesAndNewlines.contains(scalar)
            {
                range.length -= 1
            }
            let rects = lineRects(for: range)
            marker.frame = tv.bounds
            marker.rects = rects
            marker.setAccessibilityLabel("Now playing: " + ns.substring(with: range))
            if moved, player.isTranscriptPlaying || model.isScrubbing, model.followsPlayback, let first = rects.first {
                let visible = tv.visibleRect
                let union = rects.reduce(first) { $0.union($1) }
                var clear = visible
                clear.origin.y += 24
                clear.size.height -= 24 + Self.playbackBarClearance
                if !clear.contains(union) {
                    tv.scroll(NSPoint(x: 0, y: max(0, first.minY - visible.height / 3)))
                }
            }
        }

        // MARK: Context menu

        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
            guard let tr = turnRanges.first(where: { NSLocationInRange(charIndex, $0.range) }) else { return menu }
            var next = 0
            if let sel = model?.selection, sel.turn == tr.turn, sel.range.length > 0 {
                let apply = NSMenuItem(title: "Apply Code…", action: #selector(applyCode(_:)), keyEquivalent: "k")
                apply.target = self
                menu.insertItem(apply, at: next)
                let note = NSMenuItem(title: "Add Note…", action: #selector(addNote(_:)), keyEquivalent: "k")
                note.keyEquivalentModifierMask = [.command, .option]
                note.target = self
                menu.insertItem(note, at: next + 1)
                menu.insertItem(.separator(), at: next + 2)
                next += 3
            }
            let item = NSMenuItem(title: "Edit Turn Text…", action: #selector(editTurn(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tr.turn
            menu.insertItem(item, at: next)
            next += 1
            if let t = tr.turn.transcript, model?.app.audioURL(for: t) != nil, tr.turn.endTime > 0 {
                if let s = sentences.first(where: { NSLocationInRange(charIndex, $0.range) }) {
                    let from = NSMenuItem(title: "Play from Here", action: #selector(playFromHere(_:)), keyEquivalent: "")
                    from.target = self
                    from.representedObject = s.start
                    menu.insertItem(from, at: next)
                    next += 1
                }
                let play = NSMenuItem(title: "Play Turn Audio", action: #selector(playTurn(_:)), keyEquivalent: "")
                play.target = self
                play.representedObject = tr.turn
                menu.insertItem(play, at: next)
                next += 1
            }
            menu.insertItem(.separator(), at: next)
            return menu
        }

        @objc func playFromHere(_ sender: NSMenuItem) {
            guard let time = sender.representedObject as? Double, let model, let transcript else { return }
            model.play(transcript, from: time)
        }

        @objc func playTurn(_ sender: NSMenuItem) {
            guard let turn = sender.representedObject as? SpeakerTurn, let model,
                let t = turn.transcript, let url = model.app.audioURL(for: t)
            else { return }
            model.app.player.play(url, from: turn.startTime, to: turn.endTime, key: turn.objectID.uriRepresentation().absoluteString)
        }

        @objc func applyCode(_ sender: NSMenuItem) { showQuickCode() }

        @objc func addNote(_ sender: NSMenuItem) { model?.focusInspectorField(.note) }

        @objc func editTurn(_ sender: NSMenuItem) {
            model?.editingTurn = sender.representedObject as? SpeakerTurn
        }
    }
}

/// The transcript's text view. Reports when a mouse selection finishes so
/// the quick-code popover opens after a drag, not during it.
final class TranscriptTextView: NSTextView {
    var onMouseSelectionEnded: (() -> Void)?
    /// Returns true if Space was used (to play or pause the recording).
    var onSpace: (() -> Bool)?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if event.charactersIgnoringModifiers == " ", mods.isEmpty, onSpace?() == true { return }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        // NSTextView tracks the drag inside mouseDown and returns on mouse up.
        super.mouseDown(with: event)
        if !event.modifierFlags.contains(.control) { onMouseSelectionEnded?() }
    }
}

/// Draws a tint over the sentence being played. Passes clicks through.
final class SentenceMarkerView: NSView {
    var rects: [NSRect] = [] {
        didSet {
            needsDisplay = true
            setAccessibilityElement(!rects.isEmpty)
        }
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let first = rects.first else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.2).setFill()
        for r in rects {
            NSBezierPath(roundedRect: r.insetBy(dx: -3, dy: -1), xRadius: 4, yRadius: 4).fill()
        }
        // A bar in the margin, so the position reads even on coded text.
        let all = rects.reduce(first) { $0.union($1) }
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: 12, y: all.minY, width: 3, height: all.height), xRadius: 1.5, yRadius: 1.5).fill()
    }
}

/// Builds the attributed transcript and records where each turn's text sits.
@MainActor
enum TranscriptDocument {
    /// A sentence of a timed turn, with its estimated place in the recording.
    /// Only turns are timed, so a sentence's time is interpolated by its
    /// position in the turn's text.
    struct Sentence {
        let range: NSRange
        let start: Double
        let end: Double
    }

    struct Doc {
        let text: NSAttributedString
        let turnRanges: [(turn: SpeakerTurn, range: NSRange)]
        let sentences: [Sentence]
        let signature: Int
    }

    static func build(transcript: Transcript, model: WorkspaceModel, fontSize: Double = TranscriptPrefs.defaultFontSize) -> Doc {
        let out = NSMutableAttributedString()
        var ranges: [(SpeakerTurn, NSRange)] = []
        var sentences: [Sentence] = []
        var hasher = Hasher()
        hasher.combine(transcript.objectID)
        hasher.combine(model.viewMode)
        hasher.combine(model.highlightedCode?.objectID)
        hasher.combine(fontSize)
        let words = model.app.recordingWords(for: transcript)
        hasher.combine(model.app.wordsRevision)
        let spans = words.map { alignedSpans(transcript, words: $0) }

        let body = NSFont.systemFont(ofSize: fontSize)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 3
        para.paragraphSpacing = 14
        let headerPara = NSMutableParagraphStyle()
        headerPara.paragraphSpacingBefore = 4
        headerPara.paragraphSpacing = 2

        for (k, turn) in transcript.orderedTurns.enumerated() {
            hasher.combine(turn.objectID)
            hasher.combine(turn.text)
            var header = turn.speakerLabel
            if turn.endTime > 0 { header += "   " + timestamp(turn.startTime) }
            out.append(
                NSAttributedString(
                    string: header + "\n",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: max(10, (fontSize * 11 / 14).rounded()), weight: .semibold),
                        .foregroundColor: turn.speakerRole == .interviewer ? NSColor.secondaryLabelColor : participantColor,
                        .paragraphStyle: headerPara,
                    ]))
            let start = out.length
            let text = NSMutableAttributedString(
                string: turn.text,
                attributes: [
                    .font: body,
                    .foregroundColor: turn.speakerRole == .interviewer ? interviewerColor : NSColor.labelColor,
                    .paragraphStyle: para,
                ])
            decorate(text, turn: turn, model: model, hasher: &hasher)
            out.append(text)
            ranges.append((turn, NSRange(location: start, length: text.length)))
            sentences += timedSentences(turn, offset: start, spans: spans?[k] ?? [])
            out.append(NSAttributedString(string: "\n", attributes: [.font: body, .paragraphStyle: para]))
        }
        if model.app.hasAudio(transcript) {
            // Room to scroll the last lines above the floating playback bar.
            let pad = NSMutableParagraphStyle()
            pad.minimumLineHeight = 72
            out.append(NSAttributedString(string: "\n", attributes: [.font: body, .paragraphStyle: pad]))
            hasher.combine(true)
        }
        return Doc(text: out, turnRanges: ranges, sentences: sentences, signature: hasher.finalize())
    }

    /// The turn's sentences, timed from the words matched in it (`spans`)
    /// and otherwise interpolated across the turn (see SentenceTimer).
    static func timedSentences(_ turn: SpeakerTurn, offset: Int, spans: [TimedSpan]) -> [Sentence] {
        SentenceTimer.sentences(text: turn.text, spans: spans, turnStart: turn.startTime, turnEnd: turn.endTime)
            .map { Sentence(range: NSRange(location: offset + $0.range.location, length: $0.range.length), start: $0.start, end: $0.end) }
    }

    /// Word-to-text alignment, cached by the transcript's text and words: it
    /// takes a fraction of a second for an hour-long interview, so it runs
    /// only when the text or the timings change.
    private static var alignmentCache: [Int: [[TimedSpan]]] = [:]

    static func alignedSpans(_ transcript: Transcript, words: [WordTiming]) -> [[TimedSpan]] {
        let texts = transcript.orderedTurns.map(\.text)
        var h = Hasher()
        h.combine(transcript.objectID)
        h.combine(words.count)
        h.combine(words.first?.start)
        h.combine(words.last?.end)
        h.combine(texts)
        let key = h.finalize()
        if let hit = alignmentCache[key] { return hit }
        let spans = WordTimingAligner.align(words: words, turns: texts)
        if alignmentCache.count > 16 { alignmentCache.removeAll() }
        alignmentCache[key] = spans
        return spans
    }

    /// The sentence playing at `time`: the one spanning it, or during a pause
    /// between turns, the last one heard.
    static func sentenceIndex(in sentences: [Sentence], at time: Double) -> Int? {
        if let i = sentences.firstIndex(where: { $0.start <= time && time < $0.end }) { return i }
        return sentences.lastIndex(where: { $0.start <= time })
    }

    static func decorate(
        _ text: NSMutableAttributedString, turn: SpeakerTurn, model: WorkspaceModel, hasher: inout Hasher
    ) {
        let length = text.length
        let codings = model.visibleCodings(in: turn)
        let notes = model.visibleNotes(in: turn)
        let me = model.coderID

        // Split the turn at every coding boundary and color each segment by the codings covering it.
        var cuts = Set([0, length])
        for c in codings {
            hasher.combine(c.objectID)
            hasher.combine(c.startOffset)
            hasher.combine(c.endOffset)
            hasher.combine(c.code?.objectID)
            cuts.insert(max(0, min(length, Int(c.startOffset))))
            cuts.insert(max(0, min(length, Int(c.endOffset))))
        }
        let points = cuts.sorted()
        for (a, b) in zip(points, points.dropFirst()) where b > a {
            let seg = NSRange(location: a, length: b - a)
            let covering = codings.filter { NSIntersectionRange($0.range, seg).length == seg.length }
            guard let first = covering.first else { continue }
            let highlighted = model.highlightedCode.flatMap { h in covering.first { $0.code == h } }
            let lead = highlighted ?? first
            var strength = min(0.38 + 0.18 * Double(covering.count - 1), 0.75)
            if model.highlightedCode != nil { strength = highlighted != nil ? 0.95 : 0.15 }
            text.addAttribute(.backgroundColor, value: CodeColor.highlight(for: lead.code, strength: strength), range: seg)
            let names = covering.map { c -> String in
                let who = c.coderID == me ? "" : " — \(model.app.identity.displayName(for: c.coderID))"
                return (c.code?.name ?? "?") + who
            }
            text.addAttribute(.toolTip, value: names.joined(separator: "\n"), range: seg)
            if model.viewMode == .all, covering.contains(where: { $0.coderID != me }) {
                text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDash.rawValue, range: seg)
                text.addAttribute(.underlineColor, value: NSColor.tertiaryLabelColor, range: seg)
            }
        }
        for n in notes {
            hasher.combine(n.objectID)
            hasher.combine(n.startOffset)
            hasher.combine(n.endOffset)
            hasher.combine(n.body)
            let r = NSIntersectionRange(n.range, NSRange(location: 0, length: length))
            guard r.length > 0 else { continue }
            text.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue, range: r)
            text.addAttribute(.underlineColor, value: NSColor.systemOrange, range: r)
            let existing = text.attribute(.toolTip, at: r.location, effectiveRange: nil) as? String
            text.addAttribute(.toolTip, value: [existing, "Note: " + n.body].compactMap { $0 }.joined(separator: "\n"), range: r)
        }
    }

    /// Interviewer turns: quieter than participant text but still above 4.5:1
    /// on the text background (secondaryLabelColor is about 3.9:1), and plain
    /// label color when Increase Contrast is on.
    static let interviewerColor = NSColor(name: nil) { appearance in
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast { return .labelColor }
        return appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 0.72, alpha: 1)
            : NSColor(white: 0.33, alpha: 1)
    }

    /// Participant speaker labels: Glade's green, dark enough on white and
    /// light enough on dark backgrounds for small bold text.
    static let participantColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor.systemGreen
            : NSColor(red: 0.11, green: 0.49, blue: 0.22, alpha: 1)
    }

    static func timestamp(_ t: Double) -> String {
        let s = Int(t)
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
}

/// Transcript reading preferences (View > Make Text Bigger/Smaller, and
/// Coding > Show Coding Popover When Selecting Text).
enum TranscriptPrefs {
    static let fontSizeKey = "transcriptFontSize"
    static let popoverKey = "showsCodingPopover"
    static let defaultFontSize = 14.0
    static let fontSizes: [Double] = [11, 12, 13, 14, 16, 18, 20, 24, 28]

    static var showsCodingPopover: Bool {
        UserDefaults.standard.object(forKey: popoverKey) as? Bool ?? true
    }

    static func step(_ size: Double, by delta: Int) -> Double {
        let i = fontSizes.firstIndex { $0 >= size } ?? fontSizes.count - 1
        return fontSizes[max(0, min(fontSizes.count - 1, i + delta))]
    }
}
