import AppKit
import SwiftUI
import StickiesCore

/// The open note: text and pictures together, as on its card. Built on
/// AppKit's text view because SwiftUI's can't hold pictures. The note's file
/// stays plain Markdown: each picture is one character here (an
/// "attachment") and one link in the file, swapped on the way in and out.
struct NoteEditor: NSViewRepresentable {
    let noteID: Note.ID
    let text: String
    let scale: Double
    let onChange: (String) -> Void
    /// Escape, or the keyboard went elsewhere.
    let onEnd: () -> Void
    /// The height its text and pictures need, so the card can grow with them.
    let onHeight: (CGFloat) -> Void
    let addImage: (IncomingImage) -> (NoteImage, NSImage)?

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        // TextKit 1 on purpose: it measures and draws attachments reliably,
        // which picture resizing depends on.
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)

        let tv = NoteTextView(frame: .zero, textContainer: container)
        tv.isRichText = true          // needed to hold pictures; text stays plain
        tv.importsGraphics = false    // pictures come in through paste/drop below
        tv.allowsImageEditing = false
        tv.allowsUndo = true
        tv.usesFontPanel = false
        tv.usesRuler = false
        tv.drawsBackground = false
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.setAccessibilityLabel("Note text")
        tv.setAccessibilityIdentifier("noteEditor")
        tv.delegate = context.coordinator
        tv.owner = self
        tv.scale = scale
        tv.load(text)

        let scroll = NoteScrollView()
        scroll.documentView = tv
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay
        DispatchQueue.main.async {
            tv.window?.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
            tv.reportHeight()
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NoteTextView else { return }
        tv.owner = self
        if tv.scale != scale {
            // Text size changed (⌘+ / ⌘−): same words, new size.
            let selection = tv.selectedRange()
            tv.scale = scale
            tv.load(tv.markdown())
            tv.setSelectedRange(selection)
            tv.reportHeight()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, NSTextViewDelegate {
        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NoteTextView else { return }
            tv.owner?.onChange(tv.markdown())
            tv.reportHeight()
            // A whole-note card doesn't scroll itself, so the board follows the
            // caret: now, and again once the card has grown (NoteScrollView).
            tv.wantsReveal = true
            DispatchQueue.main.async { [weak tv] in tv?.revealCaret() }
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            // Typing after a picture types text, not more picture.
            if let tv = textView as? NoteTextView { tv.typingAttributes = tv.baseAttributes }
            return true
        }
    }
}

/// One picture in the editor. It keeps its link (file and width), so saving
/// writes back exactly what it read.
@MainActor
final class NoteImageAttachment: NSTextAttachment {
    var noteImage: NoteImage
    var picture: NSImage?

    init(_ noteImage: NoteImage, picture: NSImage?) {
        self.noteImage = noteImage
        self.picture = picture
        super.init(data: nil, ofType: nil)
        attachmentCell = NoteImageCell(self)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// As set, never wider than the card. Full width means as wide as the
    /// card but no wider than the picture really is, so small ones stay sharp.
    func size(available: CGFloat) -> CGSize {
        let natural = picture?.size ?? CGSize(width: 240, height: 64)
        let full = min(available, max(natural.width, NoteImages.minWidth))
        let w = max(min(NoteImages.minWidth, available), min(noteImage.width.map { CGFloat($0) } ?? full, available))
        let aspect = natural.width > 0 ? natural.height / natural.width : 0.6
        return CGSize(width: w.rounded(), height: max(24, (w * aspect).rounded()))
    }
}

/// Draws a picture with softly rounded corners, or a quiet box if its file is gone.
final class NoteImageCell: NSTextAttachmentCell {
    weak var owner: NoteImageAttachment?

    init(_ owner: NoteImageAttachment) {
        self.owner = owner
        super.init(imageCell: nil)
    }

    required init(coder: NSCoder) { fatalError("not used") }

    override func cellFrame(for textContainer: NSTextContainer, proposedLineFragment lineFrag: NSRect,
                            glyphPosition position: NSPoint, characterIndex charIndex: Int) -> NSRect {
        let available = max(40, textContainer.size.width - 2 * textContainer.lineFragmentPadding - 2)
        // Text layout runs on the main thread here.
        let s = MainActor.assumeIsolated { owner?.size(available: available) } ?? CGSize(width: 100, height: 60)
        return NSRect(origin: NSPoint(x: 0, y: 0), size: s)
    }

    override func cellSize() -> NSSize {
        MainActor.assumeIsolated { owner?.size(available: 300) } ?? NSSize(width: 100, height: 60)
    }
    override func cellBaselineOffset() -> NSPoint { .zero }
    override func wantsToTrackMouse() -> Bool { false }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        let path = NSBezierPath(roundedRect: cellFrame, xRadius: 6, yRadius: 6)
        if let picture = owner?.picture {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            picture.draw(in: cellFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            NSGraphicsContext.restoreGraphicsState()
            NSColor.black.withAlphaComponent(0.08).setStroke()
            path.lineWidth = 1
            path.stroke()
        } else {
            Theme.quietNS.withAlphaComponent(0.12).setFill()
            path.fill()
            let label = "Picture not found" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Theme.quietNS]
            let size = label.size(withAttributes: attrs)
            label.draw(at: NSPoint(x: cellFrame.midX - size.width / 2, y: cellFrame.midY - size.height / 2), withAttributes: attrs)
        }
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int, layoutManager: NSLayoutManager) {
        draw(withFrame: cellFrame, in: controlView)
    }
}

/// Tells the text view when the card has grown around it, so the board can
/// follow the caret down a whole-note card.
final class NoteScrollView: NSScrollView {
    override func setFrameSize(_ newSize: NSSize) {
        let grew = newSize.height > frame.height
        super.setFrameSize(newSize)
        if grew, let tv = documentView as? NoteTextView, tv.wantsReveal {
            tv.wantsReveal = false
            DispatchQueue.main.async { [weak tv] in tv?.revealCaret() }
        }
    }
}

final class NoteTextView: NSTextView {
    var owner: NoteEditor?
    var scale: Double = 1
    private var hovered: Int?
    private var lastHeight: CGFloat = 0
    /// Typed since the card last grew: when it grows, show the caret.
    var wantsReveal = false
    private static let handle: CGFloat = 14

    var baseAttributes: [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 2
        return [.font: Theme.bodyNSFont(scale), .foregroundColor: Theme.inkNS, .paragraphStyle: p]
    }

    // MARK: Markdown in and out

    func load(_ text: String) {
        textStorage?.setAttributedString(attributed(text))
        typingAttributes = baseAttributes
        insertionPointColor = Theme.inkNS
        undoManager?.removeAllActions()
    }

    /// Text with picture links turned into pictures.
    func attributed(_ text: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var cursor = text.startIndex
        for m in NoteImages.matches(in: text) {
            out.append(NSAttributedString(string: String(text[cursor..<m.range.lowerBound]), attributes: baseAttributes))
            out.append(picture(m.image, NoteImageCache.shared.imageNow(m.image.fileName)))
            cursor = m.range.upperBound
        }
        out.append(NSAttributedString(string: String(text[cursor...]), attributes: baseAttributes))
        return out
    }

    private func picture(_ image: NoteImage, _ shown: NSImage?) -> NSAttributedString {
        let a = NSMutableAttributedString(attachment: NoteImageAttachment(image, picture: shown))
        a.addAttributes(baseAttributes, range: NSRange(location: 0, length: a.length))
        return a
    }

    /// What goes in the file: the text, with each picture as its link.
    func markdown(in range: NSRange? = nil) -> String {
        guard let storage = textStorage else { return string }
        let r = range ?? NSRange(location: 0, length: storage.length)
        var out = ""
        storage.enumerateAttribute(.attachment, in: r) { value, sub, _ in
            if let a = value as? NoteImageAttachment {
                out += String(repeating: a.noteImage.markdown, count: sub.length)
            } else {
                out += (storage.string as NSString).substring(with: sub)
            }
        }
        return out
    }

    // MARK: Paste and drop

    override func paste(_ sender: Any?) { insert(from: .general) }
    override func pasteAsPlainText(_ sender: Any?) { insert(from: .general) }
    override func pasteAsRichText(_ sender: Any?) { insert(from: .general) }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .png, .tiff, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic"), .string, .rtf]
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        insert(from: pboard)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(paste(_:)), #selector(pasteAsPlainText(_:)), #selector(pasteAsRichText(_:)):
            return isEditable && IncomingImage.canRead(.general)
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    /// Pictures go on a line of their own; text arrives cleaned of styling.
    /// Picture links in text (copied from another note) come back as pictures.
    @discardableResult
    private func insert(from pb: NSPasteboard) -> Bool {
        let incoming = IncomingImage.read(pb)
        let piece = NSMutableAttributedString()
        if !incoming.images.isEmpty {
            for (i, item) in incoming.images.enumerated() {
                guard let (link, shown) = owner?.addImage(item) else { continue }
                if i > 0 { piece.append(NSAttributedString(string: "\n", attributes: baseAttributes)) }
                piece.append(picture(link, shown))
            }
            guard piece.length > 0 else { NSSound.beep(); return false }
            let range = selectedRange()
            let text = string as NSString
            if range.location > 0, text.character(at: range.location - 1) != 10 {
                piece.insert(NSAttributedString(string: "\n", attributes: baseAttributes), at: 0)
            }
            let end = NSMaxRange(range)
            if end >= text.length || text.character(at: end) != 10 {
                piece.append(NSAttributedString(string: "\n", attributes: baseAttributes))
            }
        } else if let text = incoming.text {
            piece.append(attributed(PasteText.clean(text)))
        } else {
            return false
        }
        insertText(piece, replacementRange: selectedRange())
        typingAttributes = baseAttributes
        scrollRangeToVisible(selectedRange())
        return true
    }

    // MARK: Copy

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        selectedPicture() == nil ? [.string] : [.string, .png]
    }

    /// Copies Markdown, so pictures survive a trip to another note and other
    /// apps get readable text. A single picture also copies as a picture.
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let range = selectedRange()
        guard range.length > 0 else { return false }
        pboard.declareTypes(writablePasteboardTypes, owner: nil)
        pboard.setString(markdown(in: range), forType: .string)
        if let (_, a) = selectedPicture(), let url = NoteImageCache.shared.url(a.noteImage.fileName),
           let rep = (try? Data(contentsOf: url)).flatMap(NSBitmapImageRep.init(data:)),
           let png = rep.representation(using: .png, properties: [:]) {
            pboard.setData(png, forType: .png)
        }
        return true
    }

    private func selectedPicture() -> (Int, NoteImageAttachment)? {
        let r = selectedRange()
        guard r.length == 1, let a = textStorage?.attribute(.attachment, at: r.location, effectiveRange: nil) as? NoteImageAttachment else { return nil }
        return (r.location, a)
    }

    // MARK: Resizing pictures

    private var available: CGFloat {
        guard let c = textContainer else { return 200 }
        return max(40, c.size.width - 2 * c.lineFragmentPadding - 2)
    }

    private func pictures() -> [(Int, NoteImageAttachment)] {
        guard let storage = textStorage else { return [] }
        var out: [(Int, NoteImageAttachment)] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let a = value as? NoteImageAttachment { out.append((range.location, a)) }
        }
        return out
    }

    private func rect(ofPictureAt index: Int) -> NSRect? {
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        let glyphs = lm.glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
        guard glyphs.length > 0 else { return nil }
        let line = lm.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let loc = lm.location(forGlyphAt: glyphs.location)
        let size = lm.attachmentSize(forGlyphAt: glyphs.location)
        guard size.width > 0, lm.textContainer(forGlyphAt: glyphs.location, effectiveRange: nil) === tc else { return nil }
        let origin = textContainerOrigin
        // `loc.y` is the baseline; the picture sits on it.
        return NSRect(x: origin.x + line.minX + loc.x, y: origin.y + line.minY + loc.y - size.height,
                      width: size.width, height: size.height)
    }

    private func handleRect(_ r: NSRect) -> NSRect {
        NSRect(x: r.maxX - Self.handle, y: r.maxY - Self.handle, width: Self.handle + 4, height: Self.handle + 4)
    }

    private func picture(at point: NSPoint) -> (Int, NoteImageAttachment, NSRect)? {
        for (i, a) in pictures() {
            if let r = rect(ofPictureAt: i), r.insetBy(dx: -4, dy: -4).contains(point) { return (i, a, r) }
        }
        return nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self && t.userInfo?["pictures"] != nil { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: ["pictures": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let p = convert(event.locationInWindow, from: nil)
        let hit = picture(at: p)
        if hit?.0 != hovered { hovered = hit?.0; needsDisplay = true }
        if let hit, handleRect(hit.2).contains(p) {
            NSCursor.frameResize(position: .bottomRight, directions: .all).set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if hovered != nil { hovered = nil; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let (index, a, r) = picture(at: p), handleRect(r).contains(p) else {
            super.mouseDown(with: event)
            return
        }
        resize(a, at: index, from: r, startingAt: p)
    }

    /// Drag the corner: wider or narrower, height following. Snaps to full
    /// width near the edge. One undo step per drag.
    private func resize(_ a: NoteImageAttachment, at index: Int, from start: NSRect, startingAt p0: NSPoint) {
        let before = a.noteImage.width
        let maxW = available
        while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let p = convert(e.locationInWindow, from: nil)
            // Dragging down counts too, so the corner follows the hand.
            let dx = p.x - p0.x, dy = (p.y - p0.y) * (start.width / max(start.height, 1))
            let w = min(maxW, max(NoteImages.minWidth, start.width + (abs(dx) > abs(dy) ? dx : dy)))
            setWidth(of: a, at: index, to: w >= maxW - 8 ? nil : Double(w.rounded()))
            NSCursor.frameResize(position: .bottomRight, directions: .all).set()
            if e.type == .leftMouseUp { break }
        }
        if a.noteImage.width != before { registerWidthUndo(a, at: index, was: before) }
    }

    private func setWidth(of a: NoteImageAttachment, at index: Int, to width: Double?) {
        guard a.noteImage.width != width else { return }
        a.noteImage.width = width
        layoutManager?.invalidateLayout(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
        needsDisplay = true
        reportHeight()
    }

    private func registerWidthUndo(_ a: NoteImageAttachment, at index: Int, was old: Double?) {
        let now = a.noteImage.width
        undoManager?.registerUndo(withTarget: self) { tv in
            tv.setWidth(of: a, at: index, to: old)
            tv.registerWidthUndo(a, at: index, was: now)
            tv.owner?.onChange(tv.markdown())
        }
        undoManager?.setActionName("Resize Picture")
        owner?.onChange(markdown())
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let selected = selectedPicture()?.0
        for i in Set([hovered, selected].compactMap { $0 }) {
            guard let r = rect(ofPictureAt: i) else { continue }
            Theme.accentNS.setStroke()
            let outline = NSBezierPath(roundedRect: r.insetBy(dx: -1, dy: -1), xRadius: 7, yRadius: 7)
            outline.lineWidth = i == selected ? 2 : 1
            outline.stroke()
            // The corner to drag.
            let h = NSRect(x: r.maxX - 9, y: r.maxY - 9, width: 12, height: 12)
            let dot = NSBezierPath(ovalIn: h)
            NSColor.white.setFill()
            dot.fill()
            dot.lineWidth = 1.5
            dot.stroke()
        }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        needsDisplay = true
    }

    // MARK: Picture menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        guard let (index, a, _) = picture(at: p) else { return super.menu(for: event) }
        setSelectedRange(NSRange(location: index, length: 1))
        let menu = NSMenu()
        let maxW = Double(available)
        for (title, width) in [("Small", (maxW / 3).rounded()), ("Medium", (maxW / 2).rounded()), ("Full Width", nil as Double?)] {
            let item = NSMenuItem(title: title, action: #selector(pickSize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = PictureSize(index: index, width: width)
            item.state = (a.noteImage.width == nil) == (width == nil) && (width == nil || abs((a.noteImage.width ?? 0) - width!) < 2) ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let copy = NSMenuItem(title: "Copy Picture", action: #selector(copy(_:)), keyEquivalent: "")
        copy.target = self
        menu.addItem(copy)
        if let url = NoteImageCache.shared.url(a.noteImage.fileName), FileManager.default.fileExists(atPath: url.path) {
            let show = NSMenuItem(title: "Show in Finder", action: #selector(showInFinder(_:)), keyEquivalent: "")
            show.target = self
            show.representedObject = url
            menu.addItem(show)
        }
        menu.addItem(.separator())
        let remove = NSMenuItem(title: "Remove Picture", action: #selector(delete(_:)), keyEquivalent: "")
        remove.target = self
        menu.addItem(remove)
        return menu
    }

    private final class PictureSize: NSObject {
        let index: Int
        let width: Double?
        init(index: Int, width: Double?) { self.index = index; self.width = width }
    }

    @objc private func pickSize(_ item: NSMenuItem) {
        guard let s = item.representedObject as? PictureSize,
              let a = textStorage?.attribute(.attachment, at: s.index, effectiveRange: nil) as? NoteImageAttachment else { return }
        let before = a.noteImage.width
        setWidth(of: a, at: s.index, to: s.width)
        if before != s.width { registerWidthUndo(a, at: s.index, was: before) }
    }

    @objc private func showInFinder(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    // MARK: Size and keyboard

    /// Tells the card how tall the text and pictures are now.
    func reportHeight() {
        guard let lm = layoutManager, let tc = textContainer else { return }
        lm.ensureLayout(for: tc)
        let h = ceil(lm.usedRect(for: tc).height + textContainerInset.height * 2)
        guard abs(h - lastHeight) > 0.5 else { return }
        lastHeight = h
        let owner = owner
        DispatchQueue.main.async { owner?.onHeight(h) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged { reportHeight() }
    }

    /// Scrolls whatever holds the editor (its own scroll view, then the board)
    /// so the caret's line shows.
    func revealCaret() {
        guard let lm = layoutManager, let tc = textContainer, window != nil else { return }
        lm.ensureLayout(for: tc)
        let text = string as NSString
        let loc = selectedRange().location
        // The caret's line: the extra empty line after a final return, or
        // the line holding the character after the caret (before it, at the end).
        var rect: NSRect
        if text.length == 0 || (loc >= text.length && text.character(at: text.length - 1) == 10) {
            rect = lm.extraLineFragmentRect
        } else {
            let glyph = lm.glyphIndexForCharacter(at: min(loc, text.length - 1))
            rect = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        rect = rect.insetBy(dx: 0, dy: -12)
        scrollToVisible(rect)
        // The note's own scroll view stops there, so ask the board's too.
        var v = enclosingScrollView?.superview
        while let view = v {
            if let outer = view as? NSScrollView, let doc = outer.documentView {
                doc.scrollToVisible(convert(rect, to: doc))
                return
            }
            v = view.superview
        }
    }

    override func cancelOperation(_ sender: Any?) { owner?.onEnd() }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        // Clicking elsewhere closes the note, as before. The card checks it's
        // still this note's turn, since the next note may already be open.
        if ok, let owner { DispatchQueue.main.async { owner.onEnd() } }
        return ok
    }
}
