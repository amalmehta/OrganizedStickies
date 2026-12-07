import SwiftUI
import StickiesCore
import UniformTypeIdentifiers

struct StickyCard: View {
    @Environment(Board.self) private var board
    @Environment(\.textScale) private var scale
    let note: Note
    let folder: Folder
    var showFolder = false
    /// Called after notes are dropped onto this card (they now sit before it).
    var onDropBefore: ([Note.ID]) -> Void = { _ in }
    /// While a card is dragged over this one: what letting go would do.
    @State private var dropZone: CardDropZone?
    @State private var hovering = false
    /// What the open editor's text and pictures need.
    @State private var editorHeight: CGFloat = 0
    /// The preview's full height, before any cut.
    @State private var naturalHeight: CGFloat = 0
    /// While dragging the bottom edge: the height being dragged to.
    @State private var dragHeight: CGFloat?
    @State private var dragStart: CGFloat?

    /// Open on this card. A note being edited full screen stays closed here,
    /// so only one editor holds its text.
    private var isEditing: Bool { board.editingNoteID == note.id && board.fullScreenNoteID != note.id }
    private var isSelected: Bool { board.selectedNoteID == note.id }
    /// Set from Show Whole Note (or by dragging past the end). It stays that
    /// way, while editing too, until Shrink Note.
    private var isWhole: Bool { (note.cardHeight ?? 0) >= Double(Note.wholeNote) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isEditing {
                editor
            } else {
                preview
            }
            footer
        }
        .padding(14)
        .overlay(alignment: .bottom) { if !isEditing && !isWhole { resizeEdge } }
        // As tall as its text: short notes make short cards.
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.paper(folder.color))
                .shadow(color: .black.opacity(hovering || isEditing ? 0.12 : 0.06), radius: hovering || isEditing ? 6 : 2, y: 1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected || dropZone == .folder ? Theme.accent : Theme.hairline, lineWidth: isSelected || dropZone == .folder ? 2 : 1)
        }
        .overlay { if dropZone == .folder { makeFolderBadge.transition(.opacity) } }
        .overlay(alignment: .top) {
            // Dropped here, the note goes before this one: a line in the gap above.
            if dropZone == .before {
                Capsule().fill(Theme.accent).frame(height: 3).offset(y: -BoardView.spacing / 2 - 1.5)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .scaleEffect(dropZone == .folder ? 1.02 : 1)
        .animation(.easeOut(duration: 0.15), value: dropZone)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        .onTapGesture {
            if showFolder { board.select(folder.id) }
            board.beginEditing(note.id)
        }
        .modifier(DraggableUnlessEditing(id: note.id, isEditing: isEditing, title: note.title, color: folder.color))
        .onDrop(of: [.plainText], delegate: CardDropDelegate(noteID: note.id, board: board, zone: $dropZone, onDropBefore: onDropBefore))
        .contextMenu { menu }
        // One VoiceOver element per card; its buttons become named actions
        // (fewer swipes, and a small accessibility tree with many cards).
        .accessibilityElement(children: isEditing ? .contain : .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(named: "Edit") { board.beginEditing(note.id) }
        .accessibilityAction(named: "Full screen") { board.showFullScreen(note.id) }
        .accessibilityActions {
            if case let .suggest(name, _, _)? = board.suggestion(for: note) {
                Button("Move to \(name)") { board.acceptSuggestion(note.id) }
                Button("Dismiss suggestion") { board.dismissSuggestion(note.id) }
            }
            if folder.kind != .archive { Button("Archive") { board.archive(note.id) } }
            if !isWhole { Button("Show whole note") { board.setCardHeight(note.id, Note.wholeNote) } }
            if note.cardHeight != nil { Button("Shrink note") { board.setCardHeight(note.id, nil) } }
            Button("Move to new folder") { board.makeFolder(named: "New Folder", with: [note.id]) }
            Button("Move to Trash") { board.delete(note.id) }
        }
        .accessibilityIdentifier("note-\(note.title)")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { board.frames.cards[note.id] = $0 }
        .onDisappear { board.frames.cards[note.id] = nil }
    }

    // MARK: Parts

    /// What letting go over the middle of this card does.
    private var makeFolderBadge: some View {
        Label("Make Folder", systemImage: "folder.badge.plus")
            .font(.callout.weight(.semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(Theme.accent.opacity(0.6)) }
            .shadow(color: .black.opacity(0.1), radius: 4, y: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var editor: some View {
        NoteEditor(
            noteID: note.id,
            text: board.library.note(note.id)?.text ?? "",
            scale: scale,
            onChange: { [board, id = note.id] in board.setText(id, $0) },
            onEnd: { [board, id = note.id] in if board.editingNoteID == id { board.endEditing() } },
            onHeight: { editorHeight = $0 },
            addImage: { [board] in board.addImage($0) })
            // Grows with its text and pictures, then scrolls; a whole note never scrolls.
            .frame(height: isWhole ? max(editorHeight, 110 * scale) : min(max(editorHeight, 110 * scale), 560 * scale))
            .accessibilityLabel("Note text")
    }

    // MARK: Preview

    private var customHeight: CGFloat? { dragHeight ?? note.cardHeight.map { CGFloat($0) * scale } }
    private var shownHeight: CGFloat? {
        guard let c = customHeight, naturalHeight > 0 else { return nil }
        return min(c, naturalHeight)
    }
    private var isCut: Bool { customHeight.map { $0 < naturalHeight - 1 } ?? false }
    /// A note that's only pictures doesn't need "Untitled" above them.
    private var showsTitle: Bool { !(note.title.isEmpty && !note.images.isEmpty) }

    private var preview: some View {
        let plan = CardPreview.plan(note.body, full: customHeight != nil)
        return VStack(alignment: .leading, spacing: 6) {
            if showsTitle {
                Text(note.title.isEmpty ? "Untitled" : note.title)
                    .font(Theme.titleFont(scale))
                    .foregroundStyle(note.title.isEmpty ? Theme.quiet : Theme.ink)
                    .lineLimit(2)
            }
            ForEach(plan.items) { item in
                switch item.segment {
                case let .text(t):
                    Text(t)
                        .font(Theme.bodyFont(scale))
                        .foregroundStyle(Theme.ink.opacity(0.82))
                        .lineSpacing(2)
                        .lineLimit(item.lineLimit)
                case let .image(image):
                    CardPicture(image: image, maxHeight: customHeight == nil ? CardPreview.pictureCap * scale : nil)
                }
            }
            if plan.hiddenPictures > 0 {
                Label(plan.hiddenPictures == 1 ? "1 more picture" : "\(plan.hiddenPictures) more pictures", systemImage: "photo")
                    .font(Theme.smallFont(scale))
                    .foregroundStyle(Theme.quiet)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { naturalHeight = $0 }
        .frame(height: shownHeight, alignment: .top)
        .clipped()
        .overlay(alignment: .bottom) {
            // A soft fade says there's more below the cut.
            if isCut {
                LinearGradient(colors: [Theme.paper(folder.color).opacity(0), Theme.paper(folder.color)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 24)
                    .allowsHitTesting(false)
            }
        }
        .padding(.bottom, 4)
    }

    /// The card's bottom edge: drag to show more or less of the note, from
    /// about three lines to all of it. Width stays the column's.
    private var resizeEdge: some View {
        Color.clear
            .frame(height: 9)
            .contentShape(Rectangle())
            .overlay {
                if hovering || dragHeight != nil {
                    Capsule().fill(Theme.quiet.opacity(dragHeight != nil ? 0.7 : 0.4)).frame(width: 30, height: 3)
                        .transition(.opacity)
                }
            }
            .pointerStyle(.frameResize(position: .bottom))
            .highPriorityGesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { v in
                        let start = dragStart ?? (shownHeight ?? naturalHeight)
                        dragStart = start
                        dragHeight = max(CardPreview.minHeight * scale, start + v.translation.height)
                    }
                    .onEnded { _ in
                        if let h = dragHeight {
                            // Dragged past the end: show the whole note, even as it grows.
                            let value = h >= naturalHeight - 4 ? Note.wholeNote : Double(h / scale).rounded()
                            board.setCardHeight(note.id, value)
                        }
                        dragHeight = nil
                        dragStart = nil
                    })
            .onTapGesture(count: 2) { board.setCardHeight(note.id, nil) }
            .help("Drag to show more or less of this note. Drag past the end to keep it whole. Double-click to shrink it.")
            .accessibilityHidden(true)
    }

    /// One footer row per card. A folder suggestion comes first (filing beats
    /// archiving), then the stale offer, then "No clear match". Old Inbox
    /// notes would otherwise never offer Archive, since every one gets a
    /// sorting result.
    @ViewBuilder
    private var footer: some View {
        let outcome = isEditing ? nil : board.suggestion(for: note)
        if case let .suggest(name, _, reason)? = outcome {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Button { board.acceptSuggestion(note.id) } label: {
                        Label("Move to \(name)", systemImage: "arrow.right")
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.accent)
                    .help("Move this note to \(name) (⌘Y)")
                    .accessibilityIdentifier("acceptSuggestion")
                    Button { board.dismissSuggestion(note.id) } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .foregroundStyle(Theme.quiet)
                    .help("Not there. Keep it in Inbox.")
                    .accessibilityLabel("Dismiss suggestion")
                }
                Text(reason)
                    .font(Theme.smallFont(scale))
                    .foregroundStyle(Theme.quiet)
                    .lineLimit(2)
                    .help(reason)
            }
        } else if !isEditing, board.isStale(note, in: folder) {
            HStack(spacing: 6) {
                Label("Untouched \(Staleness.ageLabel(note.modified).replacingOccurrences(of: " ago", with: ""))", systemImage: "clock")
                    .font(Theme.smallFont(scale))
                    .foregroundStyle(Theme.terracotta)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Button("Archive") { board.archive(note.id) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Move to Archive. It stays searchable.")
                Button { board.dismissedStale.insert(note.id) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .foregroundStyle(Theme.quiet)
                    .help("Keep it here")
                    .accessibilityLabel("Keep note here")
            }
        } else if case let .noClearMatch(reason)? = outcome {
            VStack(alignment: .leading, spacing: 2) {
                Label("No clear match", systemImage: "questionmark.folder")
                Text(reason).lineLimit(2).opacity(0.85)
            }
            .font(Theme.smallFont(scale))
            .foregroundStyle(Theme.quiet)
            .help(reason)
        } else {
            HStack(spacing: 6) {
                if showFolder {
                    Circle().fill(Theme.dot(folder.color)).frame(width: 7, height: 7)
                    Text(folder.name).lineLimit(1)
                    Text("·")
                }
                Text(isEditing ? "Editing · Esc when done" : "Edited \(Staleness.ageLabel(note.modified))")
                    .lineLimit(1)
            }
            .font(Theme.smallFont(scale))
            .foregroundStyle(Theme.quiet)
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button("Edit") { board.beginEditing(note.id) }
        Button("Full Screen") { board.showFullScreen(note.id) }
        Menu("Move To") {
            ForEach(board.library.folders.filter { $0.id != folder.id }) { f in
                Button(f.name) { board.move(note.id, to: f.id) }
            }
            Divider()
            Button("New Folder") { board.makeFolder(named: "New Folder", with: [note.id]) }
        }
        if folder.kind != .archive {
            Button("Archive") { board.archive(note.id) }
        }
        Button("Copy Text") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(note.text, forType: .string)
        }
        if !isWhole { Button("Show Whole Note") { board.setCardHeight(note.id, Note.wholeNote) } }
        if note.cardHeight != nil { Button("Shrink Note") { board.setCardHeight(note.id, nil) } }
        if note.isOnDisk {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([board.root.appendingPathComponent(folder.name).appendingPathComponent(note.fileName)])
            }
        }
        Divider()
        Button("Move to Trash", role: .destructive) { board.delete(note.id) }
    }

    private var accessibilityText: String {
        var parts = [note.title.isEmpty ? "Untitled note" : note.title]
        let body = NoteImages.stripped(note.body)
        if !body.isEmpty { parts.append(String(body.prefix(140))) }
        let pictures = note.images.count
        if pictures > 0 { parts.append(pictures == 1 ? "1 picture" : "\(pictures) pictures") }
        if showFolder { parts.append("in \(folder.name)") }
        parts.append("edited \(Staleness.ageLabel(note.modified))")
        // Same order as the footer: a suggestion, else the stale offer.
        if case let .suggest(name, _, _)? = board.suggestion(for: note) {
            parts.append("suggested folder: \(name)")
        } else if board.isStale(note, in: folder) {
            parts.append("untouched for \(Staleness.ageLabel(note.modified).replacingOccurrences(of: " ago", with: "")), Archive offered")
        }
        return parts.joined(separator: ". ")
    }
}

/// Cards drag as "note:<uuid>" — but not while you're selecting text in one.
/// The board notes which card is moving, so that card doesn't offer to make
/// a folder with itself.
private struct DraggableUnlessEditing: ViewModifier {
    @Environment(Board.self) private var board
    let id: Note.ID
    let isEditing: Bool
    let title: String
    let color: FolderColor

    func body(content: Content) -> some View {
        if isEditing {
            content
        } else {
            content.onDrag {
                board.draggingNoteID = id
                return NSItemProvider(object: NoteDragID.string(id) as NSString)
            } preview: {
                Text(title.isEmpty ? "Untitled" : title)
                    .font(.system(size: 13, weight: .semibold, design: .serif))
                    .padding(10)
                    .frame(width: 160, alignment: .leading)
                    .background(Theme.paper(color), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

/// What a card shows of a note's body, in order. The usual preview stops at
/// about 8 lines and 2 pictures; a card you've dragged taller lays out all
/// of it and is cut at its height.
enum CardPreview {
    static let bodyLines = 8
    static let pictures = 2
    /// Tallest a picture gets in the usual preview, at the default text size.
    static let pictureCap: CGFloat = 180
    /// About three lines: the shortest a dragged card gets.
    static let minHeight: CGFloat = 64

    struct Item: Identifiable {
        let id: Int
        let segment: NoteSegment
        let lineLimit: Int?
    }

    static func plan(_ body: String, full: Bool) -> (items: [Item], hiddenPictures: Int) {
        var items: [Item] = []
        var lines = 0, shown = 0, hidden = 0
        for (i, segment) in NoteImages.segments(body).enumerated() {
            switch segment {
            case let .text(t):
                if full { items.append(Item(id: i, segment: segment, lineLimit: nil)); continue }
                guard lines < bodyLines else { continue }
                let left = bodyLines - lines
                items.append(Item(id: i, segment: segment, lineLimit: left))
                lines += min(left, t.components(separatedBy: "\n").count)
            case .image:
                if full || shown < pictures {
                    items.append(Item(id: i, segment: segment, lineLimit: nil))
                    shown += 1
                } else {
                    hidden += 1
                }
            }
        }
        return (items, hidden)
    }
}

/// One picture on a card: as wide as set (or its real size), never wider
/// than the card, rounded like the card.
struct CardPicture: View {
    let image: NoteImage
    let maxHeight: CGFloat?
    private var cache: NoteImageCache { .shared }

    var body: some View {
        if let shown = cache.image(image.fileName) {
            Image(nsImage: shown)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.hairline) }
                .frame(maxWidth: image.width.map { CGFloat($0) } ?? max(shown.size.width, NoteImages.minWidth),
                       maxHeight: maxHeight, alignment: .leading)
                .accessibilityLabel("Picture")
        } else if cache.missing.contains(image.fileName) {
            Label("Picture not found", systemImage: "photo")
                .font(.caption)
                .foregroundStyle(Theme.quiet)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Theme.quiet.opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .help("The note links to \(image.fileName), which isn't in the .images folder any more.")
        } else {
            // Loading: about the shape of a screenshot, so little moves when it arrives.
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Theme.quiet.opacity(0.08))
                .frame(maxWidth: .infinity)
                .aspectRatio(1.6, contentMode: .fit)
                .frame(maxHeight: maxHeight)
        }
    }
}

/// A quick guess at a card's height from its text and pictures, used only to
/// decide which column it goes in (the card itself is always as tall as its
/// content). Close enough that columns end at about the same place.
enum CardHeight {
    @MainActor
    static func estimate(_ note: Note, width: CGFloat, scale: Double, hasFooterNote: Bool) -> Double {
        let textWidth = max(60, Double(width) - 28)
        func lines<S: StringProtocol>(_ s: S, charWidth: Double) -> Int {
            max(1, Int((Double(s.count) * charWidth * scale / textWidth).rounded(.up)))
        }
        let hasTitle = !(note.title.isEmpty && !note.images.isEmpty)
        let title = hasTitle ? min(2, lines(note.title.isEmpty ? "Untitled" : note.title, charWidth: 8.4)) : 0
        let full = note.cardHeight != nil
        let plan = CardPreview.plan(note.body, full: full)
        var text = Double(title) * 19   // at the default size; scaled below
        var pictures = 0.0              // in points already
        for item in plan.items {
            switch item.segment {
            case let .text(t):
                var n = 0
                for paragraph in t.split(separator: "\n", omittingEmptySubsequences: false) { n += lines(paragraph, charWidth: 6.9) }
                if let limit = item.lineLimit { n = min(n, limit) }
                text += 6 + Double(n) * 17.5
            case let .image(image):
                let natural = NoteImageCache.shared.images[image.fileName]?.size
                let w = min(textWidth, image.width ?? Double(natural?.width ?? CGFloat(textWidth)))
                var h = w * (NoteImageCache.shared.aspect(image.fileName) ?? 0.62)
                if !full { h = min(h, Double(CardPreview.pictureCap) * scale) }
                pictures += 6 + h
            }
        }
        if plan.hiddenPictures > 0 { text += 20 }
        var content = text * scale + pictures
        if let custom = note.cardHeight { content = min(content, custom * scale) }
        let footer = hasFooterNote ? 56.0 : 18.0
        return content + (28 + 10 + footer) * scale
    }
}

/// Where on a card a dragged note would land.
enum CardDropZone: Equatable {
    /// The top strip: the note goes before this one (reorder or move here).
    case before
    /// The middle: a new folder with both notes.
    case folder

    /// The top quarter of the card, between 18 and 34 points, reorders; the
    /// rest makes a folder. A thin strip keeps the new gesture easy to hit.
    static func at(y: CGFloat, height: CGFloat) -> CardDropZone {
        y < max(18, min(34, height * 0.25)) ? .before : .folder
    }
}

/// A card as a drop target. Notes dropped on its middle make a folder with
/// it; on its top strip, they go before it. Text from another app makes a
/// new note, as it does on the board.
struct CardDropDelegate: DropDelegate {
    let noteID: Note.ID
    let board: Board
    @Binding var zone: CardDropZone?
    let onDropBefore: ([Note.ID]) -> Void

    private func zone(for info: DropInfo) -> CardDropZone? {
        // Over its own card, a note has nothing to join.
        guard board.draggingNoteID != noteID else { return nil }
        let height = board.frames.cards[noteID]?.height ?? 120
        // Text from another app isn't a note: it can only go before.
        guard board.draggingNoteID != nil else { return .before }
        return CardDropZone.at(y: info.location.y, height: height)
    }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.plainText]) }

    func dropEntered(info: DropInfo) { zone = zone(for: info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let z = zone(for: info)
        if zone != z { zone = z }
        return DropProposal(operation: z == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) { zone = nil }

    func performDrop(info: DropInfo) -> Bool {
        let landed = zone(for: info)
        zone = nil
        guard let landed else { return false }
        let providers = info.itemProviders(for: [.plainText])
        let board = board, noteID = noteID, onDropBefore = onDropBefore
        Task { @MainActor in
            let strings = await DropReader.strings(providers)
            let ids = strings.compactMap(NoteDragID.parse)
            board.draggingNoteID = nil
            if ids.isEmpty {
                for text in strings where !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    board.newNote(text: text)
                    board.endEditing()
                }
            } else if landed == .folder, ids.count == 1, ids[0] != noteID {
                board.makeFolder(from: ids[0], onto: noteID)
            } else {
                for id in ids { board.reorder(id, before: noteID) }
                onDropBefore(ids)
            }
        }
        return true
    }
}

/// Reads what was dropped: note IDs and text, picture files, picture data.
@MainActor enum DropReader {
    static func strings(_ providers: [NSItemProvider]) async -> [String] {
        var out: [String] = []
        for p in providers where p.canLoadObject(ofClass: String.self) {
            if let s = await withCheckedContinuation({ (c: CheckedContinuation<String?, Never>) in
                _ = p.loadObject(ofClass: String.self) { s, _ in c.resume(returning: s) }
            }) { out.append(s) }
        }
        return out
    }

    /// Pictures first (files, then data), else text, for a new note.
    static func incoming(_ providers: [NSItemProvider]) async -> (noteIDs: [Note.ID], images: [IncomingImage], text: String?) {
        var images: [IncomingImage] = []
        var texts: [String] = []
        var ids: [Note.ID] = []
        for p in providers {
            if p.canLoadObject(ofClass: URL.self), p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = await withCheckedContinuation({ (c: CheckedContinuation<URL?, Never>) in
                   _ = p.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) }
               }), url.isFileURL {
                if IncomingImage.fileExtensions.contains(url.pathExtension.lowercased()) { images.append(.file(url)) }
                continue
            }
            if let (type, ext) = [(UTType.png, "png"), (.jpeg, "jpg"), (.heic, "heic"), (.gif, "gif")]
                .first(where: { p.hasItemConformingToTypeIdentifier($0.0.identifier) }),
               let data = await loadData(p, type) {
                images.append(.data(data, ext: ext))
                continue
            }
            if p.hasItemConformingToTypeIdentifier(UTType.tiff.identifier), let data = await loadData(p, .tiff) {
                images.append(.tiff(data))
                continue
            }
            for s in await strings([p]) {
                if let id = NoteDragID.parse(s) { ids.append(id) } else { texts.append(s) }
            }
        }
        let text = texts.isEmpty ? nil : texts.joined(separator: "\n\n")
        return (ids, images, text)
    }

    private static func loadData(_ p: NSItemProvider, _ type: UTType) async -> Data? {
        await withCheckedContinuation { (c: CheckedContinuation<Data?, Never>) in
            _ = p.loadDataRepresentation(forTypeIdentifier: type.identifier) { d, _ in c.resume(returning: d) }
        }
    }
}
