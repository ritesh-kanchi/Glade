import CoreData
import GladeImport
import GladeStore
import SwiftUI
import UIKit

/// The transcript on iPad: every speaker turn of one transcript in one
/// non-editable, selectable `UITextView`. Codings are background highlights in
/// their code's color; notes are dotted orange underlines.
///
/// Touch: long-press or double-tap and drag the handles to select text. When
/// the selection settles, the system edit menu appears with “Code…” first
/// (opening the quick-code popover at the selection) next to Copy, Look Up,
/// and the rest; it also offers “Add Note…”, “Play from Here”, “Play Turn
/// Audio”, and “Edit Turn Text…”. A single tap inside a highlight selects the
/// shortest visible coding or note there and shows its codes in the popover.
/// ⌘K opens the popover from a hardware keyboard; Space plays or pauses the
/// recording. While the recording plays, the sentence being spoken is marked
/// and kept in view.
struct TranscriptViewiOS: UIViewRepresentable {
    @Environment(WorkspaceModel.self) private var model
    @AppStorage(TranscriptPrefs.textScaleKey) private var textScale = TranscriptPrefs.defaultScale
    let transcript: Transcript

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> TranscriptTextView {
        let tv = TranscriptTextView(usingTextLayoutManager: true)
        tv.isEditable = false
        tv.isSelectable = true
        tv.backgroundColor = .systemBackground
        tv.textContainerInset = UIEdgeInsets(top: 20, left: 24, bottom: 60, right: 24)
        tv.alwaysBounceVertical = true
        tv.isFindInteractionEnabled = true
        tv.dataDetectorTypes = []
        tv.adjustsFontForContentSizeCategory = true
        tv.accessibilityLabel = "Transcript"
        tv.accessibilityHint = "Select text, then choose Code… in the edit menu to code it. Tap a highlight to see its codes."
        let c = context.coordinator
        tv.delegate = c
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = c
        tv.addGestureRecognizer(tap)
        let overlay = TranscriptOverlayView(frame: .zero)
        tv.addSubview(overlay)
        c.overlay = overlay
        c.textView = tv
        tv.accessibilityCustomRotors = [c.rotor("Coded Excerpts", notes: false), c.rotor("Notes", notes: true)]
        c.quickCodeToken = model.quickCodeToken
        c.findToken = model.findToken
        tv.onSpace = { [weak c] in c?.togglePlayback() ?? false }
        c.startTimer()
        return tv
    }

    static func dismantleUIView(_ tv: TranscriptTextView, coordinator: Coordinator) {
        coordinator.timer?.invalidate()
        coordinator.timer = nil
    }

    func updateUIView(_ tv: TranscriptTextView, context: Context) {
        let c = context.coordinator
        c.model = model
        c.transcript = transcript
        _ = model.app.changeToken  // re-render on any data change
        _ = context.environment.dynamicTypeSize  // and when the text size changes
        let hasAudio = model.app.hasAudio(transcript)
        c.hasAudio = hasAudio
        // Room to scroll the last lines above the floating playback bar: its
        // measured height (it grows with Dynamic Type) plus a little air.
        let bottom: CGFloat = hasAudio ? model.playbackBarHeight + 12 : 0
        c.playbackBarClearance = bottom
        if tv.contentInset.bottom != bottom {
            tv.contentInset.bottom = bottom
            tv.verticalScrollIndicatorInsets.bottom = bottom
        }
        let doc = TranscriptDocument.build(transcript: transcript, model: model, textScale: textScale)
        var rebuilt = false
        if doc.signature != c.signature {
            c.signature = doc.signature
            c.turnRanges = doc.turnRanges
            c.sentences = doc.sentences
            c.isUpdating = true
            let offset = tv.contentOffset
            let sameTranscript = c.transcriptID == transcript.objectID
            tv.attributedText = doc.text
            if sameTranscript {
                tv.setContentOffset(offset, animated: false)
            } else if model.selection == nil, let saved = model.readingPosition,
                saved.transcript == transcript.objectID
            {
                // A rebuilt view (a fold, a new layout): back to where the
                // reader was. (With a selection, focusToken scrolls to it.)
                DispatchQueue.main.async { c.scroll(toCharacter: saved.offset) }
            }
            c.transcriptID = transcript.objectID
            c.isUpdating = false
            c.textChanged()
            rebuilt = true
        }
        if model.focusToken != c.focusToken {
            c.focusToken = model.focusToken
            // Wait one runloop turn so a new transcript is laid out first.
            DispatchQueue.main.async { c.syncSelection(from: c.model?.selection, reveal: true, takeFocus: true) }
        } else {
            c.syncSelection(from: model.selection, reveal: false, force: rebuilt)
        }
        if model.quickCodeToken != c.quickCodeToken {
            c.quickCodeToken = model.quickCodeToken
            DispatchQueue.main.async { c.showQuickCode(focusField: true) }
        }
        if model.findToken != c.findToken {
            c.findToken = model.findToken
            DispatchQueue.main.async { tv.findInteraction?.presentFindNavigator(showingReplace: false) }
        }
        // Narrower side margins on a phone: every point of width is text.
        let side: CGFloat = context.environment.horizontalSizeClass == .compact ? 16 : 24
        if tv.textContainerInset.left != side {
            tv.textContainerInset = UIEdgeInsets(top: 20, left: side, bottom: 60, right: side)
        }
        let showingQuickCode = model.quickCode != nil
        if c.wasShowingQuickCode, !showingQuickCode {
            DispatchQueue.main.async { c.restoreFocus() }
        }
        c.wasShowingQuickCode = showingQuickCode
        // Outside this update, so reading the player's position doesn't make
        // SwiftUI rebuild the transcript ten times a second while it plays.
        DispatchQueue.main.async { c.updateOverlays() }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        weak var textView: TranscriptTextView?
        weak var overlay: TranscriptOverlayView?
        var model: WorkspaceModel?
        var transcript: Transcript?
        var signature = 0
        var transcriptID: NSManagedObjectID?
        var turnRanges: [(turn: SpeakerTurn, range: NSRange)] = []
        var sentences: [TranscriptDocument.Sentence] = []
        var isUpdating = false
        var focusToken = 0
        var quickCodeToken = 0
        var findToken = 0
        var wasShowingQuickCode = false
        var hasAudio = false
        var timer: Timer?
        private var markedSentence: Int?
        private var markedWidth: CGFloat = 0
        private var echo: EchoState?
        /// Height kept clear for the floating playback bar (0 without audio).
        var playbackBarClearance: CGFloat = 0

        private struct EchoState: Equatable {
            let range: NSRange?
            let width: CGFloat
            let signature: Int
        }

        func global(_ sel: TurnSelection) -> NSRange? {
            guard let tr = turnRanges.first(where: { $0.turn == sel.turn }) else { return nil }
            return NSRange(location: tr.range.location + sel.range.location, length: sel.range.length)
        }

        func turn(containing location: Int) -> (turn: SpeakerTurn, range: NSRange)? {
            turnRanges.first { NSLocationInRange(location, $0.range) || location == $0.range.end }
        }

        /// Shows the model's selection in the text view (and scrolls to it).
        /// `takeFocus` makes the text view first responder so the system
        /// selection shows; a data refresh doesn't, so typing in the popover
        /// or the inspector isn't interrupted (the overlay echoes the
        /// selection meanwhile).
        func syncSelection(from sel: TurnSelection?, reveal: Bool, force: Bool = false, takeFocus: Bool = false) {
            guard let tv = textView else { return }
            guard let sel, let g = global(sel), g.end <= tv.textStorage.length else {
                if sel == nil, tv.selectedRange.length > 0, !tv.isFirstResponder || force {
                    isUpdating = true
                    tv.selectedRange = NSRange(location: 0, length: 0)
                    isUpdating = false
                }
                return
            }
            if tv.selectedRange != g || force || reveal || takeFocus {
                isUpdating = true
                if takeFocus, !tv.isFirstResponder { tv.becomeFirstResponder() }
                tv.selectedRange = g
                isUpdating = false
            }
            if reveal { scroll(to: g) }
        }

        private func scroll(to range: NSRange, animated: Bool = true) {
            guard let tv = textView else { return }
            tv.scrollRangeToVisible(range)
            tv.layoutIfNeeded()
            guard let rect = rects(for: range).first else { return }
            // Place the excerpt about a third of the way down the view.
            tv.setContentOffset(CGPoint(x: 0, y: clampedOffset(rect.minY - tv.bounds.height / 3)), animated: animated)
        }

        // MARK: Reading position

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { rememberPosition() }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { rememberPosition() }

        /// Notes the first character in view, so a rebuilt transcript view
        /// (after folding or a layout change) can come back to it.
        private func rememberPosition() {
            guard let tv = textView, let id = transcript?.objectID else { return }
            let point = CGPoint(
                x: tv.textContainerInset.left + 1, y: tv.contentOffset.y + tv.adjustedContentInset.top + 4)
            guard let pos = tv.closestPosition(to: point) else { return }
            model?.readingPosition = (id, tv.offset(from: tv.beginningOfDocument, to: pos))
        }

        func scroll(toCharacter offset: Int) {
            guard let tv = textView, let start = tv.position(from: tv.beginningOfDocument, offset: offset),
                let end = tv.position(from: start, offset: 1) ?? Optional(start),
                let range = tv.textRange(from: start, to: end)
            else { return }
            let rect = tv.firstRect(for: range)
            guard !rect.isNull, !rect.isInfinite else { return }
            tv.setContentOffset(CGPoint(x: 0, y: clampedOffset(rect.minY - tv.adjustedContentInset.top - 4)), animated: false)
        }

        private func clampedOffset(_ y: CGFloat) -> CGFloat {
            guard let tv = textView else { return y }
            let minY = -tv.adjustedContentInset.top
            let maxY = max(minY, tv.contentSize.height - tv.bounds.height + tv.adjustedContentInset.bottom)
            return min(max(minY, y), maxY)
        }

        /// One rectangle per line of `range`, in the text view's (content) coordinates.
        func rects(for range: NSRange) -> [CGRect] {
            guard let tv = textView, range.length > 0, range.end <= tv.textStorage.length,
                let start = tv.position(from: tv.beginningOfDocument, offset: range.location),
                let end = tv.position(from: start, offset: range.length),
                let r = tv.textRange(from: start, to: end)
            else { return [] }
            return tv.selectionRects(for: r).map(\.rect).filter { !$0.isNull && !$0.isInfinite && $0.width > 1 }
        }

        /// A VoiceOver rotor that steps through the visible codings (or
        /// notes), announcing each one's code, coder, and quote.
        func rotor(_ name: String, notes: Bool) -> UIAccessibilityCustomRotor {
            UIAccessibilityCustomRotor(name: name) { [weak self] predicate in
                MainActor.assumeIsolated {
                    guard let self, let tv = self.textView, let model = self.model else { return nil }
                    let items = model.rotorItems(notes: notes, turnRanges: self.turnRanges)
                    let current = predicate.currentItem.targetRange.map {
                        tv.offset(from: tv.beginningOfDocument, to: $0.start)
                    }
                    guard
                        let item = WorkspaceModel.rotorStep(
                            items, from: current, forward: predicate.searchDirection == .next),
                        let start = tv.position(from: tv.beginningOfDocument, offset: item.range.location),
                        let end = tv.position(from: start, offset: item.range.length),
                        let range = tv.textRange(from: start, to: end)
                    else { return nil }
                    tv.scrollRangeToVisible(item.range)
                    let label = item.label
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        UIAccessibility.post(notification: .announcement, argument: label)
                    }
                    return UIAccessibilityCustomRotorItemResult(targetElement: tv, targetRange: range)
                }
            }
        }

        func textChanged() {
            // Force the marker to redraw (and clear) for the new text.
            markedSentence = -1
            echo = nil
        }

        // MARK: Selection

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isUpdating, let model else { return }
            let r = textView.selectedRange
            // Zero-length changes come from taps, handled in `tapped`.
            guard r.length > 0 else { return }
            guard let tr = turn(containing: r.location) else {
                model.selection = nil
                return
            }
            var local = NSRange(location: r.location - tr.range.location, length: r.length)
            local.length = min(local.length, tr.range.length - local.location)
            guard local.length > 0 else { return }
            let sel = TurnSelection(turn: tr.turn, range: local)
            if model.selection != sel { model.selection = sel }
        }

        /// A single tap inside an excerpt selects the shortest visible coding
        /// or note there and shows its codes; a tap elsewhere clears the selection.
        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let tv = textView, let model else { return }
            let before = selectionAtTouch
            let point = gesture.location(in: tv)
            var index: Int?
            if let r = tv.characterRange(at: point) {
                index = tv.offset(from: tv.beginningOfDocument, to: r.start)
            } else if let p = tv.closestPosition(to: point) {
                index = tv.offset(from: tv.beginningOfDocument, to: p)
            }
            let hit: TurnSelection? = index.flatMap { i in
                guard let tr = turnRanges.first(where: { NSLocationInRange(i, $0.range) }) else { return nil }
                let local = i - tr.range.location
                let ranges = model.visibleCodings(in: tr.turn).map(\.range) + model.visibleNotes(in: tr.turn).map(\.range)
                guard let best = ranges.filter({ NSLocationInRange(local, $0) }).min(by: { $0.length < $1.length })
                else { return nil }
                return TurnSelection(turn: tr.turn, range: best)
            }
            // Apply after UITextView's own tap handling, which clears its selection.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // UITextView just made a selection of its own (a double-tap
                // selecting a word, or a press that selected text): keep it.
                if tv.selectedRange.length > 0, tv.selectedRange != before { return }
                if let hit {
                    model.selection = hit
                    self.syncSelection(from: hit, reveal: false, force: true, takeFocus: true)
                    self.updateOverlays()
                    // The Selection inspector already lists the codes when it is open.
                    if !(model.showInspector && model.inspectorTab == .selection) {
                        self.showQuickCode(focusField: false)
                    }
                } else if model.selection != nil {
                    model.selection = nil
                    self.isUpdating = true
                    tv.selectedRange = NSRange(location: 0, length: 0)
                    self.isUpdating = false
                    self.updateOverlays()
                }
            }
        }

        /// When the touch went down, and the text view's selection then.
        private var touchStart: TimeInterval = 0
        private var selectionAtTouch = NSRange(location: 0, length: 0)

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touchStart = touch.timestamp
            selectionAtTouch = textView?.selectedRange ?? NSRange(location: 0, length: 0)
            return true
        }

        /// Leaves selecting to UITextView: no highlight tap after a press
        /// that was held (that's a long-press selecting text), and none on
        /// the current selection (that tap shows or hides the edit menu, and
        /// the selection handles sit there).
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let tv = textView else { return false }
            if ProcessInfo.processInfo.systemUptime - touchStart > 0.35 { return false }
            // The selection when the finger went down: UITextView may have
            // changed it by the time this tap is recognized.
            let sel = selectionAtTouch
            if sel.length > 0, tv.isFirstResponder {
                let point = gestureRecognizer.location(in: tv)
                let handleSlop: CGFloat = 22
                if rects(for: sel).contains(where: { $0.insetBy(dx: -handleSlop, dy: -handleSlop).contains(point) }) {
                    return false
                }
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }

        // MARK: Quick-code popover

        /// Asks the workspace to show the quick-code popover, anchored to the
        /// selection's last visible line. Falls back to the inspector when the
        /// transcript isn't on screen.
        func showQuickCode(focusField: Bool) {
            guard let model, let sel = model.selection else { return }
            guard let tv = textView, tv.window != nil, let g = global(sel), g.end <= tv.textStorage.length else {
                model.focusInspector(note: false)
                return
            }
            var lines = rects(for: g)
            if !lines.contains(where: { $0.intersects(tv.bounds) }) {
                scroll(to: g, animated: false)
                lines = rects(for: g)
            }
            guard let last = lines.last(where: { $0.intersects(tv.bounds) }) else {
                model.focusInspector(note: false)
                return
            }
            let visible = last.intersection(tv.bounds)
            let anchor = visible.offsetBy(dx: -tv.bounds.minX, dy: -tv.bounds.minY)
            model.quickCode = QuickCodeRequest(selection: sel, anchor: anchor, focusField: focusField)
        }

        /// After the popover closes, give the selection back to the text view
        /// (unless the inspector took over).
        func restoreFocus() {
            guard let model, model.quickCode == nil, let sel = model.selection else { return }
            if model.showInspector, model.inspectorTab == .selection { return }
            syncSelection(from: sel, reveal: false, force: true, takeFocus: true)
        }

        // MARK: Follow-along

        /// Space plays or pauses the recording (when this iPad has it).
        func togglePlayback() -> Bool {
            guard let model, let transcript, hasAudio else { return false }
            model.togglePlayback(transcript)
            return true
        }

        func startTimer() {
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateOverlays() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }

        /// Echoes the selection while the text view isn't first responder,
        /// and marks the sentence at the player's position, scrolling it into
        /// view as playback moves on.
        func updateOverlays() {
            guard let tv = textView, let overlay, let model, let transcript, !transcript.isDeleted else { return }
            let width = tv.bounds.width

            let g = model.selection.flatMap { global($0) }.flatMap { $0.end <= tv.textStorage.length ? $0 : nil }
            let state = EchoState(range: tv.isFirstResponder ? nil : g, width: width, signature: signature)
            if state != echo {
                echo = state
                overlay.setSelection(state.range.map { rects(for: $0) } ?? [])
            }

            let player = model.app.player
            let following = hasAudio && model.isFollowing(transcript) && (player.isTranscriptPlaying || player.currentTime > 0)
            let index = following ? TranscriptDocument.sentenceIndex(in: sentences, at: player.currentTime) : nil
            guard index != markedSentence || width != markedWidth else { return }
            let moved = index != markedSentence
            markedSentence = index
            markedWidth = width
            guard let index, sentences.indices.contains(index) else {
                overlay.setSentence([])
                return
            }
            var range = sentences[index].range
            // Don't mark trailing spaces.
            let ns = tv.textStorage.string as NSString
            while range.length > 0, range.end <= ns.length,
                let scalar = UnicodeScalar(ns.character(at: range.end - 1)),
                CharacterSet.whitespacesAndNewlines.contains(scalar)
            {
                range.length -= 1
            }
            let lines = rects(for: range)
            overlay.setSentence(lines)
            // Follow along, unless the reader is scrolling by hand.
            if moved, player.isTranscriptPlaying || model.isScrubbing, model.followsPlayback, !tv.isTracking, !tv.isDecelerating,
                let first = lines.first
            {
                let union = lines.reduce(first) { $0.union($1) }
                let visible = tv.bounds
                let top = tv.adjustedContentInset.top + 16
                let clear = CGRect(
                    x: visible.minX, y: visible.minY + top, width: visible.width,
                    height: max(0, visible.height - top - playbackBarClearance))
                if !clear.contains(union) {
                    tv.setContentOffset(CGPoint(x: 0, y: clampedOffset(first.minY - visible.height / 3)), animated: true)
                }
            }
        }

        // MARK: Edit menu

        func textView(
            _ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            guard let model, let tr = turn(containing: range.location) else { return UIMenu(children: suggestedActions) }
            var lead: [UIMenuElement] = []
            if range.length > 0 {
                lead.append(
                    UIAction(title: "Code…", image: UIImage(systemName: "tag")) { [weak self] _ in
                        // Let the edit menu go away before the popover appears.
                        DispatchQueue.main.async { self?.showQuickCode(focusField: true) }
                    })
                lead.append(
                    UIAction(title: "Add Note…", image: UIImage(systemName: "note.text.badge.plus")) { _ in
                        model.focusInspector(note: true)
                    })
            }
            var trail: [UIMenuElement] = []
            if hasAudio, let transcript, tr.turn.endTime > 0, let url = model.app.audioURL(for: transcript) {
                if let s = sentences.first(where: { NSLocationInRange(range.location, $0.range) }) {
                    let start = s.start
                    lead.append(
                        UIAction(title: "Play from Here", image: UIImage(systemName: "play")) { _ in
                            model.play(transcript, from: start)
                        })
                }
                let turn = tr.turn
                trail.append(
                    UIAction(title: "Play Turn Audio", image: UIImage(systemName: "play.square")) { _ in
                        model.app.player.play(
                            url, from: turn.startTime, to: turn.endTime,
                            key: "turn-\(turn.objectID.uriRepresentation().absoluteString)")
                    })
            }
            trail.append(
                UIAction(title: "Edit Turn Text…", image: UIImage(systemName: "pencil")) { _ in
                    model.editingTurn = tr.turn
                })
            // Coding first, then the system's Copy, Look Up, Share, …, then
            // the less frequent turn actions.
            return UIMenu(
                children: [UIMenu(options: .displayInline, children: lead)] + suggestedActions
                    + [UIMenu(options: .displayInline, children: trail)])
        }
    }
}

/// The transcript's text view: Space plays or pauses the recording.
final class TranscriptTextView: UITextView {
    /// Returns true if Space was used (to play or pause the recording).
    var onSpace: (() -> Bool)?

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.count == 1, let key = presses.first?.key, key.keyCode == .keyboardSpacebar,
            key.modifierFlags.intersection([.command, .alternate, .control, .shift]).isEmpty,
            onSpace?() == true
        {
            return
        }
        super.pressesBegan(presses, with: event)
    }
}

/// Tints drawn over the transcript text, in the text view's content
/// coordinates: the selection while the text view isn't first responder
/// (the popover's or inspector's field has focus), and the sentence being
/// played with a bar in the margin. Shape layers, so a long transcript
/// doesn't need a full-height bitmap. Ignores touches.
final class TranscriptOverlayView: UIView {
    private let selectionLayer = CAShapeLayer()
    private let sentenceLayer = CAShapeLayer()
    private let barLayer = CAShapeLayer()
    private var selectionRects: [CGRect] = []
    private var sentenceRects: [CGRect] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = false
        for l in [selectionLayer, sentenceLayer, barLayer] { layer.addSublayer(l) }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (view: TranscriptOverlayView, _: UITraitCollection) in view.redraw()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setSelection(_ rects: [CGRect]) {
        guard rects != selectionRects else { return }
        selectionRects = rects
        redraw()
    }

    func setSentence(_ rects: [CGRect]) {
        guard rects != sentenceRects else { return }
        sentenceRects = rects
        redraw()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        redraw()
    }

    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let tint = tintColor.resolvedColor(with: traitCollection)
        selectionLayer.fillColor = tint.withAlphaComponent(0.22).cgColor
        selectionLayer.path = Self.path(selectionRects, dx: 0, dy: 0, radius: 2)
        sentenceLayer.fillColor = tint.withAlphaComponent(0.2).cgColor
        sentenceLayer.path = Self.path(sentenceRects, dx: -3, dy: -1, radius: 4)
        barLayer.fillColor = tint.cgColor
        if let first = sentenceRects.first {
            let all = sentenceRects.reduce(first) { $0.union($1) }
            barLayer.path = UIBezierPath(
                roundedRect: CGRect(x: 10, y: all.minY, width: 3, height: all.height), cornerRadius: 1.5
            ).cgPath
        } else {
            barLayer.path = nil
        }
        CATransaction.commit()
    }

    private static func path(_ rects: [CGRect], dx: CGFloat, dy: CGFloat, radius: CGFloat) -> CGPath? {
        guard !rects.isEmpty else { return nil }
        let p = UIBezierPath()
        for r in rects { p.append(UIBezierPath(roundedRect: r.insetBy(dx: dx, dy: dy), cornerRadius: radius)) }
        return p.cgPath
    }
}

/// Builds the attributed transcript and records where each turn's text sits.
@MainActor
enum TranscriptDocument {
    /// A sentence of a timed turn, with its place in the recording.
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

    /// `textScale` is the in-app text size (View > Make Text Bigger), on top
    /// of the system Dynamic Type size.
    static func build(transcript: Transcript, model: WorkspaceModel, textScale: Double = 1) -> Doc {
        let out = NSMutableAttributedString()
        var ranges: [(SpeakerTurn, NSRange)] = []
        var sentences: [Sentence] = []
        var hasher = Hasher()
        hasher.combine(transcript.objectID)
        hasher.combine(model.viewMode)
        hasher.combine(model.highlightedCode?.objectID)
        let words = model.app.recordingWords(for: transcript)
        hasher.combine(model.app.wordsRevision)
        let spans = words.map { alignedSpans(transcript, words: $0) }

        let scale = CGFloat(min(max(textScale, 0.5), 3))
        let dynamicBody = UIFont.preferredFont(forTextStyle: .body)
        let body = dynamicBody.withSize((dynamicBody.pointSize * scale).rounded())
        let headerFont = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: (13 * scale).rounded(), weight: .semibold))
        hasher.combine(body.pointSize)
        hasher.combine(headerFont.pointSize)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 4
        para.paragraphSpacing = 18
        let headerPara = NSMutableParagraphStyle()
        headerPara.paragraphSpacingBefore = 4
        headerPara.paragraphSpacing = 4

        for (k, turn) in transcript.orderedTurns.enumerated() {
            hasher.combine(turn.objectID)
            hasher.combine(turn.text)
            var header = turn.speakerLabel.uppercased()
            if turn.endTime > 0 { header += "   " + timestamp(turn.startTime) }
            out.append(
                NSAttributedString(
                    string: header + "\n",
                    attributes: [
                        .font: headerFont,
                        .foregroundColor: turn.speakerRole == .interviewer ? interviewerColor : participantColor,
                        .paragraphStyle: headerPara,
                        .kern: 0.6,
                    ]))
            let start = out.length
            let text = NSMutableAttributedString(
                string: turn.text,
                attributes: [
                    .font: body,
                    .foregroundColor: turn.speakerRole == .interviewer ? interviewerColor : UIColor.label,
                    .paragraphStyle: para,
                ])
            decorate(text, turn: turn, model: model, hasher: &hasher)
            out.append(text)
            ranges.append((turn, NSRange(location: start, length: text.length)))
            sentences += timedSentences(turn, offset: start, spans: spans?[k] ?? [])
            out.append(NSAttributedString(string: "\n", attributes: [.font: body, .paragraphStyle: para]))
        }
        return Doc(text: out, turnRanges: ranges, sentences: sentences, signature: hasher.finalize())
    }

    /// The turn's sentences with their times in the recording: from the
    /// recognized words matched in the turn (`spans`), otherwise interpolated
    /// across the turn (see SentenceTimer, shared with the Mac).
    static func timedSentences(_ turn: SpeakerTurn, offset: Int, spans: [TimedSpan]) -> [Sentence] {
        SentenceTimer.sentences(text: turn.text, spans: spans, turnStart: turn.startTime, turnEnd: turn.endTime)
            .map { Sentence(range: NSRange(location: offset + $0.range.location, length: $0.range.length), start: $0.start, end: $0.end) }
    }

    /// Word-to-text alignment, cached by the transcript's text and words.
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
            var strength = min(0.42 + 0.18 * Double(covering.count - 1), 0.8)
            if model.highlightedCode != nil { strength = highlighted != nil ? 0.95 : 0.15 }
            text.addAttribute(.backgroundColor, value: CodeColor.highlight(for: lead.code, strength: strength), range: seg)
            if model.viewMode == .all, covering.contains(where: { $0.coderID != me }) {
                text.addAttribute(
                    .underlineStyle,
                    value: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDash.rawValue, range: seg)
                text.addAttribute(.underlineColor, value: UIColor.tertiaryLabel, range: seg)
            }
        }
        for n in notes {
            hasher.combine(n.objectID)
            hasher.combine(n.startOffset)
            hasher.combine(n.endOffset)
            let r = NSIntersectionRange(n.range, NSRange(location: 0, length: length))
            guard r.length > 0 else { continue }
            text.addAttribute(
                .underlineStyle, value: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue, range: r)
            text.addAttribute(.underlineColor, value: UIColor.systemOrange, range: r)
        }
    }

    /// Interviewer turns: quieter than participant text but still above 4.5:1
    /// on the background (secondaryLabel is about 3.9:1 once its alpha is
    /// composited), and plain label color with Increase Contrast.
    static let interviewerColor = UIColor { traits in
        if traits.accessibilityContrast == .high { return .label }
        return traits.userInterfaceStyle == .dark ? UIColor(white: 0.72, alpha: 1) : UIColor(white: 0.33, alpha: 1)
    }

    /// Participant speaker labels: Glade green, dark enough on white and light
    /// enough on black for small bold text (systemGreen on white is about 2:1).
    static let participantColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemGreen
            : UIColor(red: 0.11, green: 0.47, blue: 0.22, alpha: 1)
    }

    static func timestamp(_ t: Double) -> String {
        let s = Int(t)
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
}

/// Transcript reading preferences: a text size on top of Dynamic Type
/// (Glade Settings, or View > Make Text Bigger / Smaller).
enum TranscriptPrefs {
    static let textScaleKey = "transcriptTextScale"
    static let defaultScale = 1.0
    static let scales: [Double] = [0.85, 1, 1.15, 1.3, 1.5, 1.75, 2]

    static func step(_ scale: Double, by delta: Int) -> Double {
        let i = scales.firstIndex { $0 >= scale - 0.001 } ?? scales.count - 1
        return scales[max(0, min(scales.count - 1, i + delta))]
    }
}
