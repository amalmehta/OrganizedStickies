import AppKit
import Observation
import StickiesCore

enum ImportStatus: Equatable {
    case working
    case done(String)
    /// macOS refused, which asking again can fix.
    case notAllowed(String)
    case failed(String)
}

/// The app's view of the notes. Edits apply in memory at once; disk work
/// goes through one serial queue in the background, so the UI never waits.
@MainActor @Observable
final class Board {
    private(set) var library = Library.empty()
    private(set) var loaded = false
    var selectedFolderID: Folder.ID?
    var selectedNoteID: Note.ID?
    var editingNoteID: Note.ID? {
        // Typing undo belongs to the editor that's closing.
        didSet { if editingNoteID != oldValue { textUndo.removeAllActions() } }
    }
    /// The note shown full screen (right-click › Full Screen), if any.
    private(set) var fullScreenNoteID: Note.ID?
    var searchText = "" {
        // Searching from the toolbar over a full-screen note shows the results.
        didSet { if !searchText.isEmpty, fullScreenNoteID != nil { closeFullScreen() } }
    }
    var importStatus: ImportStatus?
    private(set) var suggestions: [Note.ID: SortOutcome] = [:]
    private(set) var isSorting = false
    var dismissedSuggestions: Set<Note.ID> = []
    /// Groups found in the Inbox while there are no folders of your own.
    private var foundStarters: [StarterFolder] = []
    private var dismissedStarters: Set<StarterFolder.ID> = []
    /// "Not now" on the starter folders, until the app quits.
    private(set) var startersDismissed = false
    var dismissedStale: Set<Note.ID> = []
    var errorMessage: String?
    var renamingFolderID: Folder.ID?
    /// A folder just made, whose name field is open: naming it is part of
    /// making it, so ⌘Z takes back both in one step.
    private var freshFolderID: Folder.ID?
    /// The card being dragged, so it doesn't offer to make a folder with itself.
    var draggingNoteID: Note.ID?
    /// Pictures of notes moved to the Trash since launch. Undo can bring
    /// those notes back, so Clean Up Pictures keeps their pictures.
    private var keptPictures: Set<String> = []
    /// Ghost cards on their way to a folder after you accept a suggestion.
    private(set) var flights: [Flight] = []
    /// Counts notes landing in each folder, so its row can give a small bounce.
    private(set) var landings: [String: Int] = [:]
    /// Where cards and folder rows are on screen, for the flights. Not
    /// observed: it changes on every scroll and nothing needs to redraw.
    let frames = FrameBook()

    /// ⌘Z for the board (moves, trash, folders), kept apart from ⌘Z while
    /// typing, so undoing text never moves a note. The window picks one by
    /// what has the keyboard.
    let boardUndo = UndoManager()
    let textUndo = UndoManager()

    let root: URL
    let isDemo: Bool
    private let disk: NoteDisk
    private let jobs: AsyncStream<Job>.Continuation
    private var saveTasks: [Note.ID: Task<Void, Never>] = [:]
    private var sortTask: Task<Void, Never>?
    private var sortJob: Task<Void, Never>?
    private let embedder = AppleSentenceEmbedder()
    private let wordVectors = WordVectorEmbedder()

    private enum Job: Sendable {
        case ops([DiskOp])
        case reload
        case barrier(CheckedContinuation<Void, Never>)
    }

    init(root: URL, isDemo: Bool) {
        self.root = root
        self.isDemo = isDemo
        let disk = NoteDisk(root: root)
        self.disk = disk
        NoteImageCache.shared.root = root
        boardUndo.levelsOfUndo = 100
        let (stream, continuation) = AsyncStream<Job>.makeStream()
        jobs = continuation
        // Load the language data now, while the board appears, so the first
        // sort doesn't spend its first second or two on it.
        let embedder = embedder, wordVectors = wordVectors
        Task.detached(priority: .utility) {
            Sorter.warmUp(embedder)
            Sorter.warmUp(wordVectors)
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            for await job in stream {
                switch job {
                case let .ops(ops):
                    let failures = await disk.run(ops)
                    if let first = failures.first {
                        await self?.report("Couldn't save a change: \(first.message). Your text is still here; try again or check the notes folder.")
                    }
                case .reload:
                    do {
                        let fresh = try LibraryLoader.load(root: root)
                        await self?.adopt(fresh)
                    } catch {
                        await self?.report("Couldn't read the notes folder: \(error.localizedDescription)")
                    }
                case let .barrier(c):
                    c.resume()
                }
            }
        }
    }

    // MARK: Settings

    var staleDays: Int {
        let v = UserDefaults.standard.integer(forKey: "staleDays")
        return v == 0 ? Staleness.defaultDays : v
    }

    var strictness: Double { UserDefaults.standard.double(forKey: "sortStrictness") }

    // MARK: Loading

    func reload() { jobs.yield(.reload) }

    private func adopt(_ fresh: Library) {
        library = library.merged(withDisk: fresh)
        if selectedFolderID == nil || library.folder(selectedFolderID!) == nil {
            selectedFolderID = library.inbox.id
            // For documentation screenshots: -folder Cooking, -search miso.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-folder"), i + 1 < args.count, let f = library.folder(named: args[i + 1]) {
                selectedFolderID = f.id
            }
            if let i = args.firstIndex(of: "-search"), i + 1 < args.count { searchText = args[i + 1] }
        }
        loaded = true
        scheduleSort()
        // Pictures load in the background now, so cards rarely wait for one.
        NoteImageCache.shared.retryMissing()
        NoteImageCache.shared.load(library.allNotes.flatMap { $0.images.map(\.fileName) })
    }

    private func report(_ message: String) { errorMessage = message }

    private func apply(_ ops: [DiskOp]) {
        guard !ops.isEmpty else { return }
        jobs.yield(.ops(ops))
    }

    /// Write everything and wait until it's on disk (quitting, tests).
    func flushAndWait() async {
        for t in saveTasks.values { t.cancel() }
        saveTasks = [:]
        apply(library.persistAll())
        await withCheckedContinuation { jobs.yield(.barrier($0)) }
    }

    func flush() {
        for t in saveTasks.values { t.cancel() }
        saveTasks = [:]
        apply(library.persistAll())
    }

    // MARK: Derived

    var selectedFolder: Folder? { selectedFolderID.flatMap(library.folder) ?? library.folders.first }

    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Matches across every folder, in folder order.
    var searchResults: [(note: Note, folder: Folder)] {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return library.folders.flatMap { f in
            f.notes.filter { $0.plainText.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }.map { ($0, f) }
        }
    }

    var hasAnyNotes: Bool { library.folders.contains { !$0.notes.isEmpty } }

    func isStale(_ note: Note, in folder: Folder) -> Bool {
        !dismissedStale.contains(note.id) && Staleness.isStale(note, in: folder.kind, days: staleDays)
    }

    func staleCount(in folder: Folder) -> Int { folder.notes.filter { isStale($0, in: folder) }.count }

    /// Suggestion to show on a card (Inbox only, not dismissed).
    func suggestion(for note: Note) -> SortOutcome? {
        guard !dismissedSuggestions.contains(note.id), library.folderOf(note: note.id)?.kind == .inbox else { return nil }
        return suggestions[note.id]
    }

    var suggestedMoves: [(Note.ID, String)] {
        library.inbox.notes.compactMap { n in suggestion(for: n)?.folder.map { (n.id, $0) } }
    }

    // MARK: Notes

    func newNote(text: String = "") {
        closeFullScreen()
        searchText = ""
        guard var folder = selectedFolder else { return }
        if folder.kind == .archive { folder = library.inbox; selectedFolderID = folder.id }
        guard let id = library.createNote(in: folder.id, text: text) else { return }
        selectedNoteID = id
        editingNoteID = id
        if !text.isEmpty { scheduleSave(id) }
    }

    func setText(_ id: Note.ID, _ text: String) {
        library.setText(id, text)
        suggestions[id] = nil
        dismissedStale.remove(id)
        scheduleSave(id)
    }

    private func scheduleSave(_ id: Note.ID) {
        saveTasks[id]?.cancel()
        saveTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            self.saveTasks[id] = nil
            self.apply(self.library.persist(id))
            if self.library.folderOf(note: id)?.kind == .inbox { self.scheduleSort() }
        }
    }

    /// How much of a note its card shows, from dragging its bottom edge
    /// (nil: the usual preview). In points at the default text size.
    func setCardHeight(_ id: Note.ID, _ height: Double?) {
        apply(library.setCardHeight(id, height))
    }

    // MARK: Pictures

    /// Saves a pasted or dropped picture into the hidden `.images` folder (in
    /// the background) and returns its link, plus a copy to show right away.
    func addImage(_ incoming: IncomingImage) -> (NoteImage, NSImage)? {
        let name: String
        let shown: NSImage
        switch incoming {
        case let .file(url):
            guard let s = NoteImageCache.thumbnail(url: url) else { return nil }
            name = NoteImages.newFileName(ext: url.pathExtension)
            shown = s
            apply([.copyImage(file: name, from: url)])
        case let .data(data, ext):
            guard let s = NoteImageCache.thumbnail(data: data) else { return nil }
            name = NoteImages.newFileName(ext: ext)
            shown = s
            apply([.writeImage(file: name, data: data)])
        case let .tiff(data):
            guard let s = NoteImageCache.thumbnail(data: data) else { return nil }
            name = NoteImages.newFileName(ext: "png")
            shown = s
            // Converting a big TIFF takes a moment; do it off the main thread.
            Task.detached(priority: .userInitiated) { [weak self] in
                guard let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else {
                    await self?.report("Couldn't save a pasted picture: its format isn't one this Mac can convert.")
                    return
                }
                await self?.apply([.writeImage(file: name, data: png)])
            }
        }
        NoteImageCache.shared.put(name, shown)
        return (NoteImage(fileName: name), shown)
    }

    func beginEditing(_ id: Note.ID) {
        if let current = editingNoteID, current != id { endEditing() }
        selectedNoteID = id
        editingNoteID = id
    }

    func endEditing() {
        guard let id = editingNoteID else { return }
        editingNoteID = nil
        saveTasks[id]?.cancel()
        saveTasks[id] = nil
        apply(library.persist(id))
        let discard = library.discardIfBlank(id)
        if library.note(id) == nil {
            apply(discard)
            if selectedNoteID == id { selectedNoteID = nil }
            if fullScreenNoteID == id { fullScreenNoteID = nil }
        }
    }

    /// Shows one note over the whole screen, for reading; Edit is a click away.
    func showFullScreen(_ id: Note.ID) {
        if editingNoteID != nil { endEditing() }
        guard library.note(id) != nil else { return }
        selectedNoteID = id
        fullScreenNoteID = id
    }

    func closeFullScreen() {
        guard let id = fullScreenNoteID else { return }
        if editingNoteID == id { endEditing() }
        fullScreenNoteID = nil
    }

    /// Where the full-screen note sits in its folder: "3 of 12".
    var fullScreenPosition: (index: Int, count: Int)? {
        guard let id = fullScreenNoteID, let l = library.location(of: id) else { return nil }
        return (l.note, library.folders[l.folder].notes.count)
    }

    /// ← and → in Full Screen: the previous or next note in the folder, in
    /// board order. Returns false at either end.
    @discardableResult
    func stepFullScreen(by delta: Int) -> Bool {
        guard let id = fullScreenNoteID, editingNoteID != id, let l = library.location(of: id) else { return false }
        let notes = library.folders[l.folder].notes
        let j = l.note + delta
        guard notes.indices.contains(j) else { return false }
        selectedNoteID = notes[j].id
        fullScreenNoteID = notes[j].id
        return true
    }

    /// ⌘V with no note open, or pictures and text dropped on the board: a new
    /// note in this folder holding them, open so you can add a title.
    @discardableResult
    func newNote(images: [IncomingImage], text: String?) -> Bool {
        var parts: [String] = []
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append(PasteText.clean(text)) }
        for image in images { if let (link, _) = addImage(image) { parts.append(link.markdown) } }
        guard !parts.isEmpty else { return false }
        newNote(text: parts.joined(separator: "\n"))
        return true
    }

    /// Reads the clipboard into a new note (see above).
    @discardableResult
    func pasteAsNewNote(from pb: NSPasteboard = .general) -> Bool {
        let incoming = IncomingImage.read(pb)
        return newNote(images: incoming.images, text: incoming.text)
    }

    /// ⌘V makes a note only on the board itself: not while a note is open,
    /// shown full screen, or a name is being typed.
    var canPasteAsNewNote: Bool {
        editingNoteID == nil && fullScreenNoteID == nil && renamingFolderID == nil && IncomingImage.canRead(.general)
    }

    func delete(_ id: Note.ID) {
        if editingNoteID == id { editingNoteID = nil }
        if fullScreenNoteID == id { fullScreenNoteID = nil }
        saveTasks[id]?.cancel()
        let neighbor = neighbor(of: id)
        apply(library.persist(id))
        keptPictures.formUnion(library.note(id)?.images.map(\.fileName) ?? [])
        let change = library.restoration(of: id)
        apply(library.trash(id))
        if let change { register(change, named: "Move to Trash") }
        selectedNoteID = neighbor
    }

    func move(_ id: Note.ID, to folderID: Folder.ID, at position: Int? = nil, undoName: String = "Move") {
        if editingNoteID == id { endEditing() }
        saveTasks[id]?.cancel()
        saveTasks[id] = nil
        let neighbor = library.folderOf(note: id)?.id == folderID ? id : neighbor(of: id)
        let change = library.placement(of: id)
        let ops = library.move(id, to: folderID, at: position)
        apply(ops)
        if let change, !ops.isEmpty { register(change, named: undoName) }
        suggestions[id] = nil
        dismissedStale.remove(id)
        if selectedNoteID == id { selectedNoteID = neighbor }
        scheduleSort()
    }

    func move(_ id: Note.ID, toFolderNamed name: String) {
        guard let f = library.folder(named: name) else { return }
        move(id, to: f.id)
    }

    func archive(_ id: Note.ID) { move(id, to: library.archive.id, undoName: "Archive") }

    /// Drop `id` where `target` is, within the same folder.
    func reorder(_ id: Note.ID, before target: Note.ID) {
        guard id != target, let t = library.location(of: target), let s = library.location(of: id) else { return }
        if s.folder != t.folder {
            move(id, to: library.folders[t.folder].id, at: t.note)
        } else {
            let change = library.placement(of: id)
            let ops = library.reorder(id, to: t.note)
            apply(ops)
            if let change, !ops.isEmpty { register(change, named: "Move") }
        }
    }

    private func neighbor(of id: Note.ID) -> Note.ID? {
        guard let l = library.location(of: id) else { return nil }
        let notes = library.folders[l.folder].notes
        if l.note + 1 < notes.count { return notes[l.note + 1].id }
        if l.note > 0 { return notes[l.note - 1].id }
        return nil
    }

    /// Arrow-key selection within the current grid.
    func moveSelection(by delta: Int) {
        guard let folder = selectedFolder, !folder.notes.isEmpty else { return }
        guard let current = selectedNoteID, let i = folder.notes.firstIndex(where: { $0.id == current }) else {
            selectedNoteID = folder.notes.first?.id
            return
        }
        selectedNoteID = folder.notes[min(max(i + delta, 0), folder.notes.count - 1)].id
    }

    // MARK: Folders

    func select(_ folderID: Folder.ID) {
        guard folderID != selectedFolderID else { return }
        endEditing()
        flush()
        selectedFolderID = folderID
        selectedNoteID = nil
        searchText = ""
    }

    func newFolder() {
        endEditing()
        let (id, ops) = library.createFolder(named: "New Folder")
        apply(ops)
        register(.removeFolder(id), named: "New Folder")
        selectedFolderID = id
        selectedNoteID = nil
        searchText = ""
        renamingFolderID = id
        freshFolderID = id
    }

    func renameFolder(_ id: Folder.ID, to name: String) {
        let old = library.folder(id)?.name
        let ops = library.renameFolder(id, to: name)
        apply(ops)
        // Naming a folder you just made is part of making it.
        if let old, !ops.isEmpty, freshFolderID != id { register(.renameFolder(id, to: old), named: "Rename Folder") }
        freshFolderID = nil
        renamingFolderID = nil
        scheduleSort()
    }

    /// Esc in the name field: keep the name it had.
    func cancelRename() {
        renamingFolderID = nil
        freshFolderID = nil
    }

    func setColor(_ id: Folder.ID, _ color: FolderColor) {
        guard let old = library.folder(id)?.color else { return }
        let ops = library.setColor(id, color)
        apply(ops)
        if !ops.isEmpty { register(.recolorFolder(id, old), named: "Change Color") }
    }

    /// Drop one card on the middle of another: a new folder holding both,
    /// named from a word they share, with its name field open to change it.
    func makeFolder(from dragged: Note.ID, onto target: Note.ID) {
        draggingNoteID = nil
        guard dragged != target, let a = library.note(target), let b = library.note(dragged) else { return }
        endEditing()
        let texts = [a.plainText, b.plainText]
        // The rest of your notes say which shared words are rare enough to be a
        // topic. Capped so a big library still names the folder at once.
        let others = Array(library.allNotes.lazy.filter { $0.id != a.id && $0.id != b.id }.prefix(400).map(\.plainText))
        let taken = library.folders.map(\.name)
        Task { [weak self] in
            let name = await Task.detached(priority: .userInitiated) {
                FolderFinder.draftName(for: texts, among: others, avoiding: taken)
            }.value
            self?.makeFolder(named: name ?? "New Folder", with: [target, dragged])
        }
    }

    /// A new folder with these notes in it, in this order, each card flying to
    /// its row. One ⌘Z puts the notes back and removes the folder.
    func makeFolder(named name: String, with notes: [Note.ID]) {
        draggingNoteID = nil
        let notes = notes.filter { library.note($0) != nil }
        guard !notes.isEmpty else { return }
        endEditing()
        let (folderID, ops) = library.createFolder(named: name)
        apply(ops)
        guard let folderName = library.folder(folderID)?.name else { return }
        renamingFolderID = folderID
        freshFolderID = folderID
        Task { [weak self] in
            // Let the new row appear first, so the cards have somewhere to fly.
            try? await Task.sleep(for: .milliseconds(120))
            guard let self else { return }
            for (i, note) in notes.enumerated() { fly(note, to: folderName, delay: Double(i) * 0.04) }
            undoGroup(named: "Make Folder") {
                register(.removeFolder(folderID), named: "Make Folder")
                for (i, note) in notes.enumerated() { move(note, to: folderID, at: i, undoName: "Make Folder") }
            }
            // Registering the moves ended "just made"; the name field is still open.
            if renamingFolderID == folderID { freshFolderID = folderID }
        }
    }

    func deleteFolder(_ id: Folder.ID) {
        endEditing()
        flush()
        guard let folder = library.folder(id), let restore = library.restoration(ofFolder: id) else { return }
        undoGroup(named: "Delete Folder") {
            // Last note first, so undo brings them back top to bottom after the folder.
            for note in folder.notes.reversed() {
                if let change = library.placement(of: note.id) { register(change, named: "Delete Folder") }
            }
            register(restore, named: "Delete Folder")
            apply(library.deleteFolder(id))
        }
        if selectedFolderID == id { selectedFolderID = library.inbox.id }
        scheduleSort()
    }

    func moveFolder(_ id: Folder.ID, to position: Int) { apply(library.moveFolder(id, to: position)) }

    // MARK: Undo

    private func register(_ change: LibraryChange, named name: String) {
        // Any other step ends "just made": renaming after it is its own step.
        if case .removeFolder = change {} else { freshFolderID = nil }
        boardUndo.registerUndo(withTarget: self) { $0.perform(change) }
        boardUndo.setActionName(name)
    }

    /// Everything `body` does comes back with one ⌘Z.
    private func undoGroup(named name: String, _ body: () -> Void) {
        boardUndo.beginUndoGrouping()
        body()
        boardUndo.setActionName(name)
        boardUndo.endUndoGrouping()
    }

    /// Runs one undo or redo step, leaves its reverse for the other direction,
    /// and shows you the note it brought back.
    private func perform(_ change: LibraryChange) {
        endEditing()
        var shown: (note: Note.ID, folder: Folder.ID)?
        var next: Note.ID?
        switch change {
        case let .place(id, folder, _, _, _):
            shown = (id, folder)
            saveTasks[id]?.cancel()
            saveTasks[id] = nil
            suggestions[id] = nil
        case let .restore(note, folder, _, _, _):
            shown = (note.id, library.folder(folder) == nil ? library.inbox.id : folder)
        case let .trash(id):
            saveTasks[id]?.cancel()
            saveTasks[id] = nil
            if selectedNoteID == id { next = neighbor(of: id) }
        case .removeFolder, .restoreFolder, .renameFolder, .recolorFolder:
            renamingFolderID = nil
            freshFolderID = nil
        }
        guard let (reverse, ops) = library.apply(change) else {
            report("Couldn't undo that: the note or folder is no longer here.")
            return
        }
        apply(ops)
        boardUndo.registerUndo(withTarget: self) { $0.perform(reverse) }
        if let shown {
            if !isSearching { selectedFolderID = shown.folder }
            selectedNoteID = shown.note
        } else if case .trash = change {
            selectedNoteID = next ?? selectedNoteID
        }
        if selectedFolderID.flatMap(library.folder) == nil { selectedFolderID = library.inbox.id }
        scheduleSort()
    }

    /// One undo step for a starter folder's tile: it goes when the folder is
    /// made and comes back with undo.
    private func setStarter(_ id: StarterFolder.ID, dismissed: Bool) {
        if dismissed { dismissedStarters.insert(id) } else { dismissedStarters.remove(id) }
        boardUndo.registerUndo(withTarget: self) { $0.setStarter(id, dismissed: !dismissed) }
    }

    // MARK: Sorting

    /// Recompute Inbox suggestions shortly after things settle.
    func scheduleSort() {
        sortTask?.cancel()
        sortJob?.cancel()
        sortTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.sortInbox()
        }
    }

    func sortInbox() async {
        // Sorting reads words only: picture links are left out, and a note
        // that's only a picture gets no suggestion.
        let notes = library.inbox.notes
            .map { (id: $0.id, text: $0.plainText) }
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let candidates = library.userFolders.map {
            SortCandidate(name: $0.name, notes: $0.notes.map(\.plainText), suggestedNotes: $0.notes.count - $0.filedByHand)
        }
        guard !notes.isEmpty else { suggestions = [:]; isSorting = false; return }
        let config = SorterConfig.standard.shifted(by: strictness)
        let embedder = embedder
        isSorting = true
        if candidates.isEmpty && !startersDismissed {
            // Nothing to sort into yet: look for groups that could be folders.
            let words = wordVectors, taken = library.folders.map(\.name)
            let found = await Task.detached(priority: .userInitiated) {
                FolderFinder(embedder: words).propose(notes: notes, avoiding: taken)
            }.value
            guard !Task.isCancelled else { return }
            foundStarters = found
        }
        // Suggestions arrive a dozen notes at a time, top of the Inbox first,
        // so the cards you see fill in while the rest are worked out. Old
        // suggestions stay until their note's new one arrives: no flicker.
        let (batches, sink) = AsyncStream<[Note.ID: SortOutcome]>.makeStream()
        let job = Task.detached(priority: .userInitiated) {
            Sorter(config: config, embedder: embedder).suggest(notes: notes, folders: candidates) { sink.yield($0) }
            sink.finish()
        }
        sortJob = job
        for await batch in batches {
            guard !Task.isCancelled else { return }
            suggestions.merge(batch) { _, new in new }
        }
        guard !Task.isCancelled else { return }
        let current = Set(notes.map(\.id))
        suggestions = suggestions.filter { current.contains($0.key) }
        isSorting = false
    }

    func acceptSuggestion(_ id: Note.ID) {
        guard let name = suggestion(for: library.note(id) ?? Note(fileName: "", text: "", modified: .now))?.folder else { return }
        fly(id, to: name)
        move(id, toFolderNamed: name)
    }

    func acceptAllSuggestions() {
        let moves = suggestedMoves
        for (i, (id, name)) in moves.enumerated() { fly(id, to: name, delay: Double(min(i, 12)) * 0.03) }
        undoGroup(named: "Move All Suggested") {
            for (id, name) in moves { move(id, toFolderNamed: name) }
        }
    }

    /// Sends a ghost of the card to its folder row, so you see where it went.
    /// Only for cards on screen, and never with Reduce Motion on.
    private func fly(_ id: Note.ID, to folderName: String, delay: Double = 0) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let from = frames.cards[id], from.intersects(frames.board),
              let to = frames.folders[folderName],
              let note = library.note(id), let source = library.folderOf(note: id),
              let target = library.folder(named: folderName) else { return }
        let flight = Flight(folder: folderName, from: from, to: to, title: note.title.isEmpty ? "Untitled" : note.title,
                            fromColor: source.color, toColor: target.color, delay: delay)
        flights.append(flight)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Flight.duration + delay))
            self?.landings[folderName, default: 0] += 1
            self?.flights.removeAll { $0.id == flight.id }
        }
    }

    func dismissSuggestion(_ id: Note.ID) { dismissedSuggestions.insert(id) }

    // MARK: Starter folders

    /// Suggested folders still worth showing: notes that left the Inbox drop
    /// out, and a group left with fewer than two notes goes.
    var starterFolders: [StarterFolder] {
        guard !startersDismissed else { return [] }
        let inInbox = Set(library.inbox.notes.map(\.id))
        return foundStarters.compactMap { s in
            guard !dismissedStarters.contains(s.id) else { return nil }
            var s = s
            s.noteIDs = s.noteIDs.filter(inInbox.contains)
            return s.noteIDs.count >= 2 ? s : nil
        }
    }

    /// Makes a suggested folder and moves its notes in, each card flying to
    /// the new folder's row.
    func createStarterFolder(_ id: StarterFolder.ID, named name: String) {
        guard let starter = starterFolders.first(where: { $0.id == id }) else { return }
        endEditing()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let (folderID, ops) = library.createFolder(named: trimmed.isEmpty ? starter.name : trimmed)
        apply(ops)
        dismissedStarters.insert(id)
        guard let folderName = library.folder(folderID)?.name else { return }
        Task { [weak self] in
            // Let the new row appear first, so the cards have somewhere to fly.
            try? await Task.sleep(for: .milliseconds(120))
            guard let self else { return }
            for (i, note) in starter.noteIDs.enumerated() { fly(note, to: folderName, delay: Double(min(i, 12)) * 0.03) }
            var moved: [Note.ID] = []
            undoGroup(named: "Make Folder") {
                setStarter(id, dismissed: true)
                register(.removeFolder(folderID), named: "Make Folder")
                for note in starter.noteIDs where library.folderOf(note: note)?.kind == .inbox {
                    move(note, to: folderID)
                    moved.append(note)
                }
            }
            // They came with a suggestion, so they don't count as filed by
            // hand: the folder stays young until you file notes into it.
            apply(library.markSuggested(moved, in: folderID))
        }
    }

    func dismissStarterFolder(_ id: StarterFolder.ID) { dismissedStarters.insert(id) }

    func dismissStarterFolders() { startersDismissed = true }

    /// Notes in a folder minus cards still flying there, so the sidebar count
    /// ticks up as each one lands.
    func shownCount(_ folder: Folder) -> Int {
        folder.notes.count - flights.filter { $0.folder == folder.name }.count
    }

    // MARK: Pictures no note uses

    /// Pictures in `.images` that no note links to, and their total size. Waits
    /// for queued writes, so a picture pasted a moment ago counts as used.
    func unusedPictures() async -> (names: [String], bytes: Int) {
        flush()
        await withCheckedContinuation { jobs.yield(.barrier($0)) }
        let root = root, texts = library.allNotes.map(\.text), keep = keptPictures
        return await Task.detached(priority: .userInitiated) {
            let files = NoteDisk.imageFiles(root: root)
            let unused = NoteImages.unused(files: files.map(\.name), linkedFrom: texts, keep: keep)
            let set = Set(unused)
            return (unused, files.filter { set.contains($0.name) }.reduce(0) { $0 + $1.bytes })
        }.value
    }

    /// Sends pictures no note uses to the Trash, working them out again
    /// first. Closes the open note, whose typing undo could bring a removed
    /// picture back. Returns how many went.
    func cleanUpPictures() async -> Int {
        endEditing()
        let (names, _) = await unusedPictures()
        guard !names.isEmpty else { return 0 }
        apply([.trashImages(names)])
        await withCheckedContinuation { jobs.yield(.barrier($0)) }
        return names.count
    }

    // MARK: Import and samples

    /// The offer stays until you import or say no thanks. It can't count your
    /// Apple Stickies first: reading them at all is what makes macOS ask.
    var showsImportPanel: Bool {
        importStatus != nil || (!isDemo && library.importedStickies.isEmpty && !library.importOfferDismissed)
    }

    func importFromAppleStickies() {
        guard importStatus != .working else { return }
        endEditing()
        selectedFolderID = library.inbox.id
        selectedNoteID = nil
        searchText = ""
        importStatus = .working
        let args = ProcessInfo.processInfo.arguments
        let dir = args.firstIndex(of: "-stickiesDir").flatMap { args.indices.contains($0 + 1) ? URL(fileURLWithPath: args[$0 + 1], isDirectory: true) : nil }
            ?? StickiesImporter.defaultDirectory
        Task {
            do {
                // Waits here while macOS asks, so it runs off the main thread.
                let read = try await Task.detached { try StickiesImporter.read(from: dir) }.value
                let (added, ops) = library.addImported(read.notes)
                apply(ops)
                // Answering macOS makes the app active, which starts a reload that
                // can read the folder before these are written and lose them from
                // the board. One more after the writes puts them back.
                reload()
                scheduleSort()
                importStatus = .done(StickiesImporter.summary(read: read, added: added))
            } catch StickiesImporter.ImportError.notAllowed {
                importStatus = .notAllowed(StickiesImporter.ImportError.notAllowed.errorDescription ?? "")
            } catch {
                importStatus = .failed(error.localizedDescription)
            }
        }
    }

    /// macOS only asks once, and I found no switch for this permission in
    /// Settings. Forgetting its answer makes it ask again.
    func askAgainForStickies() {
        importStatus = .working
        Task {
            let forgot = await Task.detached { Self.forgetStickiesAnswer() }.value
            importStatus = nil
            if forgot {
                importFromAppleStickies()
            } else {
                importStatus = .failed("macOS wouldn't ask again. Turn on Organized Stickies in System Settings › Privacy & Security › Full Disk Access, then try again.")
            }
        }
    }

    private nonisolated static func forgetStickiesAnswer() -> Bool {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        tool.arguments = ["reset", "SystemPolicyAppData", Bundle.main.bundleIdentifier ?? ""]
        tool.standardOutput = FileHandle.nullDevice
        tool.standardError = FileHandle.nullDevice
        do {
            try tool.run()
            tool.waitUntilExit()
            return tool.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// Closes the result, and says no thanks if the offer was still open.
    func dismissImportPanel() {
        if library.importedStickies.isEmpty && !library.importOfferDismissed {
            apply(library.dismissImportOffer())
        }
        importStatus = nil
    }

    func addSampleNotes() async {
        flush()
        let root = root
        await withCheckedContinuation { jobs.yield(.barrier($0)) }
        do {
            try await Task.detached { try SampleSet.load().write(to: root) }.value
        } catch {
            report("Couldn't add sample notes: \(error.localizedDescription)")
        }
        reload()
    }

    func revealInFinder(_ folder: Folder? = nil) {
        let url = folder.map { root.appendingPathComponent($0.name, isDirectory: true) } ?? root
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// A card on its way to a folder row.
struct Flight: Identifiable {
    static let duration = 0.3
    let id = UUID()
    let folder: String
    let from: CGRect
    let to: CGRect
    let title: String
    let fromColor: FolderColor
    let toColor: FolderColor
    let delay: Double
}

/// Window positions of cards, folder rows and the visible board, in global
/// coordinates. Plain storage, deliberately not observed.
@MainActor final class FrameBook {
    var cards: [Note.ID: CGRect] = [:]
    var folders: [String: CGRect] = [:]
    var board: CGRect = .zero
}
