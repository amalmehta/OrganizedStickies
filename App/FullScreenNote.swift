import SwiftUI
import StickiesCore

/// One note over the whole window: its title, text and every picture as big
/// as the window allows (up to its real size), on its folder's paper. Read
/// first; Edit (or Return) opens the same editor as a card, bigger. Esc
/// leaves editing, then Full Screen.
struct FullScreenNote: View {
    @Environment(Board.self) private var board
    @Environment(\.textScale) private var scale
    let note: Note
    let folder: Folder
    @FocusState private var focused: Bool

    private var isEditing: Bool { board.editingNoteID == note.id }
    /// Text reads at about 17 points here, not a card's 13.
    private var readScale: Double { scale * 17 / 13 }
    private var showsTitle: Bool { !(note.title.isEmpty && !note.images.isEmpty) }

    var body: some View {
        GeometryReader { geo in
            let margin: CGFloat = geo.size.width > 900 ? 64 : 32
            // A comfortable line for reading; pictures may go wider.
            let column = min(geo.size.width - 2 * margin, 720 * scale)
            // Kept below the title bar and toolbar; the paper runs under them,
            // edge to edge. New Note and search there go back to the board.
            ZStack(alignment: .top) {
                if isEditing {
                    editor
                        .frame(width: column)
                        .padding(.top, 56)
                        .padding(.bottom, 24)
                } else {
                    reader(column: column, page: CGSize(width: geo.size.width - 2 * margin, height: geo.size.height - 120))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .overlay(alignment: .topTrailing) { controls.padding(.top, 16).padding(.trailing, margin / 2 + 8) }
        }
        .background { Theme.paper(folder.color).ignoresSafeArea() }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        // Esc steps back one level: from editing to reading, then to the board.
        // This page can see the key before its editor does, so check which.
        .onKeyPress(.escape) {
            if isEditing { board.endEditing() } else { board.closeFullScreen() }
            return .handled
        }
        .onKeyPress(.return) {
            guard !isEditing else { return .ignored }
            board.beginEditing(note.id)
            return .handled
        }
        // ← and → page through the folder's notes, in board order, while reading.
        .onKeyPress(.leftArrow) { !isEditing && board.stepFullScreen(by: -1) ? .handled : .ignored }
        .onKeyPress(.rightArrow) { !isEditing && board.stepFullScreen(by: 1) ? .handled : .ignored }
        .onAppear { focused = true }
        // Back from editing: Esc and Return work again straight away.
        .onChange(of: isEditing) { _, editing in if !editing { focused = true } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Full screen: \(note.title.isEmpty ? "Untitled note" : note.title)")
        .accessibilityIdentifier("fullScreenNote")
    }

    // MARK: Reading

    private func reader(column: CGFloat, page: CGSize) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                if showsTitle {
                    Text(note.title.isEmpty ? "Untitled" : note.title)
                        .font(.system(size: 30 * scale, weight: .semibold, design: .serif))
                        .foregroundStyle(note.title.isEmpty ? Theme.quiet : Theme.ink)
                        .textSelection(.enabled)
                        .frame(width: column, alignment: .leading)
                }
                ForEach(Array(NoteImages.segments(note.body).enumerated()), id: \.offset) { _, segment in
                    switch segment {
                    case let .text(t):
                        Text(t)
                            .font(.system(size: 17 * scale))
                            .foregroundStyle(Theme.ink.opacity(0.88))
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(width: column, alignment: .leading)
                    case let .image(image):
                        FullScreenPicture(image: image, page: page)
                    }
                }
                if note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !showsTitle {
                    Text("This note is empty. Press Return to write in it.")
                        .font(.system(size: 15 * scale))
                        .foregroundStyle(Theme.quiet)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 56)
            .padding(.bottom, 64)
        }
        .scrollContentBackground(.hidden)
        .scrollIndicators(.automatic)
    }

    // MARK: Editing

    private var editor: some View {
        NoteEditor(
            noteID: note.id,
            text: board.library.note(note.id)?.text ?? "",
            scale: readScale,
            onChange: { [board, id = note.id] in board.setText(id, $0) },
            onEnd: { [board, id = note.id] in if board.editingNoteID == id { board.endEditing() } },
            onHeight: { _ in },
            addImage: { [board] in board.addImage($0) })
            // Fills the page and scrolls itself.
            .frame(maxHeight: .infinity)
            .accessibilityLabel("Note text")
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 8) {
            if !isEditing, let place = board.fullScreenPosition, place.count > 1 {
                HStack(spacing: 2) {
                    Button { board.stepFullScreen(by: -1) } label: { Label("Previous Note", systemImage: "chevron.left").frame(width: 28, height: 28).contentShape(Rectangle()) }
                        .disabled(place.index == 0)
                        .help("Previous note in \(folder.name) (←)")
                        .accessibilityIdentifier("fullScreenPrevious")
                    Text("\(place.index + 1) of \(place.count)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Theme.quiet)
                        .frame(minWidth: 54)
                        .accessibilityIdentifier("fullScreenPlace")
                    Button { board.stepFullScreen(by: 1) } label: { Label("Next Note", systemImage: "chevron.right").frame(width: 28, height: 28).contentShape(Rectangle()) }
                        .disabled(place.index + 1 >= place.count)
                        .help("Next note in \(folder.name) (→)")
                        .accessibilityIdentifier("fullScreenNext")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .padding(.trailing, 6)
            }
            if isEditing {
                Button { board.endEditing() } label: { Label("Done", systemImage: "checkmark") }
                    .help("Stop editing (Esc)")
                    .accessibilityIdentifier("fullScreenDone")
            } else {
                Button { board.beginEditing(note.id) } label: { Label("Edit", systemImage: "pencil") }
                    .help("Write in this note (Return)")
                    .accessibilityIdentifier("fullScreenEdit")
            }
            Button { board.closeFullScreen() } label: {
                Label("Exit Full Screen", systemImage: "arrow.down.right.and.arrow.up.left")
            }
            .help("Back to the board (Esc)")
            .accessibilityIdentifier("exitFullScreen")
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .tint(Theme.accent)
    }
}

/// A picture at its real size, or as big as the window allows (whole, without
/// scrolling past it), whatever width it has on its card. Shows the card's
/// copy at once, then the full-resolution one when it's loaded.
private struct FullScreenPicture: View {
    let image: NoteImage
    let page: CGSize
    @State private var sharp: NSImage?
    private var cache: NoteImageCache { .shared }

    var body: some View {
        if let shown = sharp ?? cache.image(image.fileName) {
            Image(nsImage: shown)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline) }
                .frame(maxWidth: min(shown.size.width, page.width), maxHeight: max(200, page.height))
                .accessibilityLabel("Picture")
                .task(id: image.fileName) { await loadSharp() }
        } else if cache.missing.contains(image.fileName) {
            Label("Picture not found", systemImage: "photo")
                .foregroundStyle(Theme.quiet)
                .frame(maxWidth: min(page.width, 720), minHeight: 64)
                .background(Theme.quiet.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .help("The note links to \(image.fileName), which isn't in the .images folder any more.")
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.quiet.opacity(0.08))
                .frame(maxWidth: min(page.width, 720))
                .aspectRatio(1.6, contentMode: .fit)
        }
    }

    private func loadSharp() async {
        guard sharp == nil, let url = cache.url(image.fileName) else { return }
        guard let (cg, size) = await Task.detached(priority: .userInitiated, operation: { NoteImageCache.fullSize(url: url) }).value else { return }
        sharp = NSImage(cgImage: cg, size: size)
    }
}
