# System Design

Organized Stickies is one Mac window, a backboard of Liquid Glass that lets the desktop show through. Folders sit
in the sidebar, and the chosen folder's notes sit in staggered columns, each
card as tall as its text. Every note is a plain Markdown file in a real Finder
folder. Sorting suggestions run on this Mac.

## Architecture

```mermaid
flowchart LR
  subgraph App["App (SwiftUI, main thread)"]
    UI[Views: Sidebar, Board grid, Sticky card, Settings, Feedback]
    Board["Board (@Observable)<br/>holds Library, debounces writes"]
  end
  subgraph Core["StickiesCore (Swift package, no UI)"]
    Library["Library (value type)<br/>folders, notes, order<br/>edits → [DiskOp]"]
    Loader[LibraryLoader]
    Disk["NoteDisk (actor)<br/>runs DiskOps in order"]
    Sorter["Sorter<br/>TF-IDF + sentence vectors"]
    Finder["FolderFinder<br/>TF-IDF + word vectors"]
    Stale[Staleness]
    Importer[StickiesImporter]
    Packing[ColumnPacking]
  end
  FS[("~/Documents/Organized Stickies/<br/>Inbox/ Archive/ Robotics/ …<br/>*.md + .organizedstickies.json + .images/")]
  AS[("Apple Stickies files<br/>(read only)")]
  NL[[Apple NaturalLanguage<br/>on-device]]

  UI --> Board --> Library
  Board -- DiskOps --> Disk --> FS
  Board -- background --> Loader --> FS
  Board -- background --> Sorter --> NL
  Board -- background --> Finder --> NL
  Board --> Stale
  UI --> Packing
  Board -- background --> Importer --> AS
```

| Component | Job |
|---|---|
| **Library** | The in-memory truth: folders in order, notes in order, folder colors. Every edit is a `mutating` method that returns the `DiskOp`s needed to make the disk match. It has no I/O, so it's fast and fully unit-testable. |
| **NoteDisk** | An actor that runs `DiskOp`s one at a time, off the main thread: write, rename, move, move to Trash, make or rename a folder, save the index. |
| **LibraryLoader** | Reads the root folder into a `Library`. Creates Inbox and Archive if they're missing. Notes the index doesn't know about (added in Finder) go first, newest first, so you notice them. |
| **Sorter** | Suggests a folder for each Inbox note, or says "No clear match". Explains why. |
| **FolderFinder** | With no folders of your own yet, groups Inbox notes that share words and meaning, and drafts a name for each group. The Inbox offers them as folders to start with. |
| **Staleness** | Decides which notes have been untouched for N days or more. |
| **StickiesImporter** | Copies Apple Stickies' notes (`.rtfd` packages) as plain text. Read only. |
| **ColumnPacking** | Puts cards of different heights into columns, each card into the shortest column so far. Cards keep their column while you work, so moving one out doesn't send the rest hopping. |
| **NoteEditor** (app) | The open note. An AppKit text view (TextKit 1), because SwiftUI's can't hold pictures. Each picture is one attachment character that remembers its link, so the file's Markdown is rebuilt exactly on every change. Handles paste and drop, corner-drag resizing, and the picture menu. |
| **NoteImageCache** (app) | Loads pictures in the background, shrunk to at most 1,200 pixels, and records each one's natural size in points from its DPI. Cards, the editor and column packing all read sizes from it. Full Screen asks it for one picture at full resolution, which isn't kept. |
| **FullScreenNote** (app) | One note over the whole board window, on its folder's paper: title, 17-point text in a 720-point column, and pictures at their real size, as big as the window allows. Reading first; Edit swaps in the same `NoteEditor` as a card, bigger. |
| **Board** (app) | Wraps a `Library` for SwiftUI. Applies edits straight away, then sends the disk work to one serial background queue (an `AsyncStream`, so writes, reloads and barriers keep their order). Debounces typing (writes 0.5 s after the last keystroke). Flushes when the app goes to the background, and waits for the queue before quitting. Reloads when the app becomes active. |
| **App shell** | One AppKit `NSWindow` hosting the SwiftUI board, opened by the app delegate. SwiftUI scene windows didn't always open at launch (with `-ApplePersistenceIgnoreState`, which UI tests pass), so the boring AppKit window is used. Settings is a SwiftUI `Settings` scene (⌘,). |

## Main flows

1. **Launch**: show the last snapshot straight away. Then `LibraryLoader` runs in the background and the board is replaced in place, with note IDs kept stable by matching (folder, file name).
2. **Type in a note**: the text changes in memory on every keystroke. After 0.5 s idle, `Library.persist(note)` works out whether the title changed. If it did, it plans a rename, and `NoteDisk` writes the file atomically.
3. **Move or reorder**: drag a card onto a sidebar folder (move), or onto another card's top strip (reorder). The UI updates at once; `DiskOp.move` and `saveIndex` follow in the background.
4. **Sort Inbox**: the Board takes a snapshot of the texts, then the Sorter runs on a background task and hands back results a dozen notes at a time, top of the Inbox first. Each card's chip appears as soon as its batch is done: **Move to Robotics**, with a reason line. You accept or dismiss each one. Nothing moves without a click.
5. **Accept**: the card's ghost flies from where it sat to its folder row in the sidebar (300 ms), and the folder's count ticks up as it lands. Only cards on screen fly, and nothing flies with Reduce Motion on. The move itself happens at once; the flight is only a picture of it.
6. **Stale**: a note untouched for N days or more (not in Archive) shows **Archive** with its age. On an Inbox card a folder suggestion comes first (filing beats archiving), but the Archive offer replaces "No clear match". Before 2026-10-29 every Inbox note's sorting result hid the offer, so old notes in the Inbox, where they pile up, never showed it.
7. **Starter folders**: while you have no folders of your own, each sort also runs `FolderFinder` on the Inbox. Groups of 3 or more appear above the cards under **Folders to start with**, each with a draft name you can change, what its notes share, and a few titles. **Make Folder with N Notes** creates the folder and moves the notes in, each card flying to the new row. **×** drops one group; **Not Now** hides them until the app quits.
8. **Undo**: before each move, trash or folder change, `Board` asks `Library` for the `LibraryChange` that would put things back and registers it with its own `UndoManager`. `Library.apply` makes a change and returns its reverse, so undo and redo are the same operation. A batch (Move All Suggested, a starter folder, a deleted folder) is one undo group. Undo trashes nothing it can't bring back: a trashed note's file comes back out of the Trash, or is written again from memory if the Trash was emptied, with its old date either way. After a step, the board shows the note it brought back.
9. **Import**: **Import** on the Inbox, File › Import from Apple Stickies, the first-run screen or Settings › Import all copy every note into Inbox, keeping each note's original edit date. IDs already imported are remembered, so running it twice doesn't duplicate notes; a blank note isn't remembered, so it comes across once it has words. The read runs off the main thread because it waits while macOS asks for permission, and the panel says what to do meanwhile. If macOS refuses, the panel says so and **Ask Again** runs `tccutil reset` on this app's own answer, then tries again.
10. **Paste a picture**: the editor reads the clipboard (picture files first, then picture data, unless it holds real text). `Board.addImage` names the file, shows a shrunk copy at once, and queues `writeImage` or `copyImage` on the same disk queue as the note. TIFF, which the Mac puts on the clipboard, is converted to PNG off the main thread. The editor inserts the picture on its own line, and the next save writes its link.
11. **Resize**: dragging a picture's corner changes its width live and registers one undo step at the end. A card's bottom edge sets how much of the note it shows; that height is saved in the index, not the note. Show Whole Note (or dragging past the end) saves 10,000: the card then has no drag edge, its editor isn't capped, and the board scrolls to the caret as the card grows, until Shrink Note clears it.
12. **Full Screen**: right-click › Full Screen, Space or ⇧⌘F sets `Board.fullScreenNoteID`, and a layer over the whole split view (sidebar included) shows that note. Pictures appear at once from the cache's shrunk copy, then swap to the full-resolution file, decoded off the main thread, at the same size, so nothing moves. Edit uses `editingNoteID` like a card, and the card under the layer stays closed, so only one editor holds the text. Esc steps back one level: from editing to reading, then to the board. ← and → (while reading) move to the previous or next note in the folder's order, which is the board's reading order. The note going to the Trash or vanishing on a reload closes it. New Note and typing a search close it first, since they change the board under it.
13. **Make a folder by dropping**: each card is a drop target with two zones (`CardDropZone`): the top quarter, 18–34 points tall, puts the note before it; the rest makes a folder. The card shows which before you let go (a line in the gap, or **Make Folder**). The dragged card's ID is noted when the drag starts, so it never offers to join itself. On a drop in the middle, `FolderFinder.draftName` picks a word both notes use that's rare among the rest (TF-IDF weighting, nouns first, units never, names already taken skipped), off the main thread; with none it's "New Folder". The folder is made, its name field opens, and 120 ms later both cards fly to its row and move in, target first. The folder and both moves are one undo group, and the name typed in that first field is part of it, so one ⌘Z undoes everything and redo brings the folder back under the typed name. The notes count as filed by hand. A note dropped on **New Folder**, or Move To › New Folder, gets the same treatment alone.
14. **Paste on the board**: ⌘V reaches `BoardWindow.paste` only when nothing that takes text has the keyboard (an open note, the search field and name fields paste for themselves). It reads the clipboard the same way the editor does (`IncomingImage.read`) and makes a new note in the folder, open. Drops onto the board read files, picture data and text the same way. Note IDs dropped there still move the note.
15. **Clean up pictures**: Settings asks `Board.unusedPictures`, which waits for queued writes, lists `.images` off the main thread and subtracts every picture any note links to, in memory (so unsaved text counts), plus pictures of notes trashed since launch, which undo can bring back. Move to Trash closes the open note (its typing undo could bring back a picture), works the list out again, and queues `trashImages`. Names are checked as for writing, so nothing outside `.images` can be trashed.

## Where data lives

```
~/Documents/Organized Stickies/
  .organizedstickies.json   ← folder order, colors, note order, notes that came with a starter folder (small; safe to delete)
  Inbox/
    Call dentist re crown.md
  Archive/
  Robot Learning/
    Sim-to-real checklist.md
```

- A note is its file. Its title is the first non-empty line, and the file name follows the title (made filename-safe, with " 2" added if the name is taken).
- "Untouched" means the file's modification date. Edits made in Finder or another editor count too.
- If the index file is deleted, nothing is lost. Order falls back to newest first, and colors are reassigned.
- Pictures live in the hidden `.images` folder at the root, named by when they were added (`2026-11-30-101203-a1b2c3.png`). A note links to them with `![](../.images/NAME)`, or `<img src="../.images/NAME" width="240">` once resized, so Obsidian, VS Code and GitHub show them too. Every note is one folder down, so the same link works from any folder and moving a note never moves its pictures. The loader skips hidden folders, so `.images` never shows as a folder.
- Card heights you set are in the index under `heights`, by file name, in points at the default text size. 10,000 means "the whole note".
- Backups: Time Machine already covers `~/Documents`. Delete moves to the Trash, never a hard delete.

## Smart sorting

The sorter gives each user folder (everything except Inbox and Archive) a score for the note:

$$
\text{score}(n, f) = w \cdot \cos\big(\mathbf{t}_n, \mathbf{t}_f\big) + (1-w) \cdot \cos\big(\mathbf{e}_n, \mathbf{e}_f\big)
$$

- $\mathbf{t}_n$: the note's TF-IDF word vector. TF-IDF stands for term frequency × inverse document frequency. It weights a word up when it's frequent in this note and down when it's common across all notes, so "the" counts for nothing and "Neuropixels" counts for a lot.
- $\mathbf{t}_f$: the folder's TF-IDF vector, built from its notes plus its name (the name counts 3×).
- $\mathbf{e}_n, \mathbf{e}_f$: 512-number sentence vectors from Apple's on-device model, for the note and for the average of the folder's notes. These capture meaning: "braise short ribs" sits near "slow-cook lamb shoulder" even with no words in common.
- $\cos$: cosine similarity, from 0 (unrelated) to 1 (same direction).
- $w$: how much word overlap counts versus meaning. It's an estimate tuned on sample data.

**In plain words**: a note goes where its words and its meaning look most like the notes already filed there.

The folder's meaning term blends the folder average and the single closest note: $\cos(\mathbf{e}_n, \mathbf{e}_f) = (1-v)\,\cos(\mathbf{e}_n, \bar{\mathbf{e}}_f) + v \max_{m \in f} \cos(\mathbf{e}_n, \mathbf{e}_m)$, where $v$ is the nearest-note weight.

A suggestion is shown only when the best folder's score clears a **threshold** and is at least a set **ratio** above the runner-up's. Both are estimates fitted on sample notes. With 7 words or fewer, the meaning vector is too noisy to trust, so a short note also needs a keyword hit (a word shared with the folder's name or notes).

**Young folders need a closer match.** A folder with fewer than 7 notes you filed yourself needs a score of 0.32 instead of 0.25. Notes that arrived with a starter folder don't count: a suggested group can mix topics, so a folder made from one stays young, however big, until you've filed 7 notes into it by drag, menu, or by accepting a suggestion. The reason line says which applies: "Maybe Cooking, but it has only 3 notes…" or "Maybe Cooking, but you've filed only 2 notes there yourself, so it needs a closer match."

- *Why*: a few notes say little about a topic. And right after an import, many notes belong to topics that have no folder yet, so they drift to the nearest young folder. In simulated first imports from the sample (25 notes each), once folders had been made, the remaining suggestions were right 49% of the time without the rule. Even when the folders were made by hand with the right notes and names (2–5 each), only 77% were right.
- *Why 7*: folders of 7 or 8 notes are where the sorter was measured above 90%. The sample's folders hold 8, and the leave-one-out cases leave 7. Folders of 2–5 notes were measured well below that, and 6 is untested, so it counts as young.
- *How 0.32 was chosen*: fitted the same way as the sorter. It's the lowest threshold with 90%+ right on imports drawn from the 70 tuning notes (31 of 34 right, from 352 suggestions in v1.2). It was then checked on imports drawn from the 22 held-out notes. There, v1.2 made 105 suggestions and every one was wrong; now it makes none. So the bar is met on held-out notes only in the sense that nothing wrong is shown. v1.2.1 shipped 0.33, fitted before starter notes stopped counting; refitting with them moved it to 0.32.
- *Big imports*: in v1.2.1, starter groups of 7 or more notes counted as grown, even when they mixed topics. On simulated 60-note imports, 7 of 28 suggestions after making them were right (3 of 26 renamed). Now that starter notes don't count, it's 4 of 4 (0 of 1 renamed). On the full 92-note pile, 1 suggestion is still shown, and it's wrong. Full tables: [SORTER-EVAL.md](SORTER-EVAL.md).
- *The cost*: new folders get few suggestions until you've filed a few more notes by hand. Strictness in Settings moves both thresholds together.

**Fitted values (estimates, not facts):** $w = 0.7$, $v = 0.75$, threshold $= 0.25$, ratio $= 1.0$. They were fitted on 70 tuning cases: 22 labelled Inbox notes, plus each of the 48 filed notes taken out of its folder in turn (leave-one-out). They were then checked on 22 held-out Inbox notes. Full table: [SORTER-EVAL.md](SORTER-EVAL.md).

| On the 22 held-out notes | Words + meaning (shipped) | Words only | Meaning only |
|---|---|---|---|
| Suggestions right (precision) | 10/10 | 9/9 | 1/1 |
| Longer notes that got one (coverage) | 9/12 | 8/12 | 1/12 |
| Top guess right if forced to guess | 83% | 89% | 56% |

What this shows: on its own, Apple's meaning model blurs the three research folders together (56%). Word overlap ranks better, but its scores are too small and uneven to threshold cleanly. The blend shows more correct suggestions than either alone. What it doesn't show: 10 out of 10 on 22 notes is consistent with a true precision as low as about 72% (Wilson 95% interval). The notes are invented, and your real notes are the actual test.

**Accepting round after round:** moving notes gives folders more evidence, so new suggestions can appear after **Move N Suggested**. On the whole sample Inbox, round 1 moved 19 notes (19 right) and round 2 moved 4 (3 right): 22 of 23 overall. A wrong move can pull in more, which is one more reason every round is a click.

**What didn't work:** the first version used an absolute margin over the runner-up and tuned only on the 22 Inbox notes. It reached 82% precision on the check set (2 wrong out of 11) and overfit. Switching to a scale-free ratio and adding leave-one-out cases fixed both.

**Streaming, and where the time goes.** Word weights (IDF) need every note's words before any note can be scored, so that part runs first; the meaning vectors, the slow part, then run a dozen notes at a time. A note's answer is the same whichever batch it lands in (tested). Finding each word's dictionary form uses Apple's `NLTagger`; making a tagger costs far more than using one, so taggers are now reused and each note's words are remembered. Measured on 200 notes: 2.4 s with a new tagger per note, 0.19 s reused. Spreading the tagging over cores was slower (2.1 s), because every core needs its own tagger. The first use in a session still loads macOS's language data, so the app warms it up in the background at launch.

## Starter folders

The sorter needs folders with notes in them: it compares each Inbox note with what's already filed. With no folders, it has nothing to compare with, and every card says "Make a folder first". Starter folders give it a start.

**How groups are found.** Agglomerative clustering with average linkage. Every note starts as its own group. The two most similar groups join, again and again, until no two are similar enough (the **join threshold**). Two groups' similarity is the average over every pair of notes across them, so one stray look-alike can't drag a whole group in. Groups of fewer than 3 notes are dropped, since the sorter needs a few examples, and at most 6 are offered, biggest first.

Two notes' similarity mixes the same two signals as the sorter, with one change:

$$
\text{sim}(a, b) = w \cdot \cos\big(\mathbf{t}_a, \mathbf{t}_b\big) + (1-w) \cdot \cos\big(\mathbf{u}_a - \bar{\mathbf{u}}, \mathbf{u}_b - \bar{\mathbf{u}}\big)
$$

- $\mathbf{t}_a$: the note's TF-IDF word vector, as above.
- $\mathbf{u}_a$: the sum of Apple's on-device **word** vectors for the note's words (filler words dropped), scaled to length 1. Not the sentence vector the sorter uses: see below.
- $\bar{\mathbf{u}}$: the average of those vectors over the notes being grouped. Subtracting it is called centering. These vectors all lean the same way, so any two notes look fairly alike; centering leaves what sets each note apart.
- $w$: word weight, fitted at 0.7. Join threshold fitted at 0.1125. Both are estimates.

**In plain words**: notes join a group when, on average, their rare words and their gist match the notes already in it.

**Why word vectors, not the sentence model.** Comparing a note with a whole folder averages away noise; comparing one note with one note doesn't. Measured as AUC (the chance that two notes from the same folder look more alike than two from different folders; 0.5 is a coin flip), on meaning alone Apple's sentence model scored 0.60 on the sample notes, its contextual (transformer) embedding 0.65 and summed word vectors 0.74 (a throwaway probe on 2026-10-29, not in the repo). Mixed with word overlap as shipped, sentence vectors score 0.63 and word vectors 0.73 ([SORTER-EVAL.md](SORTER-EVAL.md)). With the sentence model, the best fit on the tuning pile grouped a third of the notes, and on the held-out pile only 1 of the 4 notes it grouped was right. Apple's on-device language model (Foundation Models) could group and name notes far better, but this Mac reports it as not eligible, so it isn't an option yet.

**Naming.** The group's words that are common inside it and rare elsewhere, nouns first ("Sim", not "whether"), units and time words never ("Cup", "Month"). Written as the notes write it ("PPO", "RM"). Names are drafts: the panel asks you to rename before making the folder.

**How well it does (estimates on invented notes).** Fitted to get at least 90% of grouped notes right on 70 tuning notes, then checked on 22 held-out notes, about the size of a first import:

| | Tuning pile (70) | Held-out pile (22) | Everything (92) |
|---|---|---|---|
| Groups offered | 5 | 2 | 6 |
| Grouped notes right | 93% (28/30) | 5/6 | 90% (37/41) |
| Notes with a home that were grouped | 45% | 33% | 48% |
| Real folders found | 5 of 6 | 2 of 6 | 5 of 6 |

What this shows: the groups it offers are mostly right, and about a third to a half of notes land in one. On a 22-note pile, 5 of 6 right is consistent with a true rate anywhere from about 44% to 97% (Wilson 95% interval), so treat it as a sketch. What it doesn't do: make the sorter take off. In v1.2, once every suggested folder was made, the sorter's suggestions for the notes left in Inbox were mostly wrong: 20–24% right on simulated 25-note imports, and 4 of 8 on the full pile. Notes whose topic has no folder yet get pulled toward the nearest folder that exists. Since 2026-10-29, young folders need a closer match (above), so after a small import those suggestions are almost all held back. They're held back, not made right: you file the rest by hand until folders reach 7 notes. Starter notes don't count toward that, so big starter groups stay young too: on simulated 60-note imports, suggestions after making them went from 10 of 54 right (v1.2.1) to 4 of 5.

**Speed.** 250 notes take about 2.5 s in a release build once language data is loaded (the app loads it at launch), off the main thread. Each group remembers its most similar neighbour, so joining doesn't rescan every pair: about n² work instead of n³.

Why not an LLM? It would be more accurate on short notes, but it costs money, needs a key, and sends note text off the Mac. It's deferred as a swappable `Sorter` implementation.

## Key decisions and trade-offs

| Decision | Why | Cost |
|---|---|---|
| One board window, not floating windows | You chose a container. It fixes clutter directly. | Notes aren't visible over other apps. |
| Plain `.md` files in real folders | Readable without the app, Spotlight, Time Machine. | Renames on title change. External edits only show up when the app becomes active. |
| Color comes from the folder | Color carries meaning (which folder), not decoration. | Apple Stickies' per-note colors are dropped on import. |
| `Library` value type + `DiskOp` list | Logic is testable with no disk. The UI never waits on I/O. | Two places to keep in step (memory and disk), so a reload re-syncs them. |
| Suggest, never auto-move | A wrong automatic move costs more trust than a missed suggestion. | One click per note. |
| Unsandboxed local build | Needs to read Apple Stickies' container and ~/Documents. | Gatekeeper warns on other Macs. Not App Store ready. |
| System serif (New York) + SF | No font downloads or licensing work. | Not exactly Newsreader/Inter (bundling them is a proposal). |
| Liquid Glass window, solid paper cards | You asked for the window to feel part of the desktop. The older frosted materials (NSVisualEffectView) draw as flat grey on macOS 26, so the window is see-through with an `NSGlassEffectView` behind everything. Cards stay solid so text reads the same over any background. | The board's color shifts with what's behind it, and a loud wallpaper makes the board loud. It stays glass when the window isn't in front, unlike most Mac apps. Reduce Transparency gives solid paper. |
| Starter folders only while you have no folders | That's when the sorter has nothing to work with, and the groups are a draft for you to name. | Once you have one folder, unfiled topics get no group suggestions; they wait for a folder you make. |
| Folder suggestion before the stale offer on Inbox cards | Filing a note beats archiving it, and one footer row keeps cards quiet. | An old note with a confident suggestion shows only the suggestion; Archive stays one click away in its menu (⇧⌘E). |
| Board undo apart from typing undo | `BoardWindow` hands text views a manager of their own, cleared when the editor closes, and answers Edit › Undo with the board's, or with the manager of whichever text view has the keyboard. Text views don't answer `undo:` themselves, and SwiftUI's editor keeps the manager it was given first, so the window's `undoManager` must always be the text one. The search field keeps its own. Undoing typing can never move a note. | While a search or name field has the keyboard, ⌘Z only touches its text, so click the board first. |
| Stale at 60 days, not 14 | Imported notes keep their dates. At 14 days, 22 of my 25 Apple Stickies would offer Archive; at 60, 12 do. | Still about half on first import, and a guess until tried on real notes. |
| The import offer names no count | Reading Apple Stickies at all is what makes macOS ask, and a prompt nobody asked for at launch is worse than a plain offer. | It can't say how many notes are waiting, and it doesn't notice new ones after the first import. |
| Ask Again resets the app's own permission answer | macOS asks only once, and I found no switch for this permission in System Settings' own files, so a refusal would otherwise last until the next reinstall. | It shells out to `tccutil`. If that fails, the message points to Full Disk Access, which gives far more than this needs. |
| Pictures as links to files in one hidden folder | The note stays plain Markdown that other apps read, the sorter and search never see picture data, and moving a note is still one file move. | Deleting a note leaves its pictures behind (see Known limits), and a note copied elsewhere without `.images` shows "Picture not found". |
| Only `../.images/` links become pictures | A note edited in another app can't make the app read files outside the notes folder, or fetch anything from the internet. Names allow only letters, digits, `.`, `-` and `_`, and `..` is refused, both when reading a link and when writing a file. | Pictures linked any other way show as their Markdown text. |
| AppKit editor (TextKit 1) | Pictures between paragraphs, where you put them, was the reason given for this feature. TextKit 1 measures attachments reliably, which corner-dragging needs. | More code than SwiftUI's editor, and the paste, drop and copy paths are hand-written. |
| Full Screen inside the window, not the Mac's full screen | You asked for it "in the app, not the mac". It opens in 0.2 s with no Space change, the window stays where it was, and undo and typing work as on the board because it's the same window. | The title bar and toolbar stay above the page (SwiftUI owns the toolbar and puts it back if it's hidden), so New Note and search there close the note first. For more room, use the Mac's own ⌃⌘F as well. |
| Full Screen reads first, Edit a click away | Pictures show at their real size whatever width they have on the card, and nothing you set for the card changes. | One more keystroke (Return) to write. While editing, pictures keep their card width, so a small one stays small. |
| Drop on the middle makes a folder; the top strip reorders | You chose it over a hover delay or "always a folder": you see what will happen before letting go, and nothing waits on a timer. | Reordering takes more aim than before, and any drop on a card's middle that you meant as a reorder makes a folder (⌘Z undoes it). |
| A folder from dropped notes is named from shared words, words only | Quick enough to run as you drop (no meaning model), and a name you can keep or type over beats "New Folder" to replace. Only words both notes use count, so the name says what they share. | Two notes share few words, so many drops get "New Folder". The name can be a word you'd never pick. |
| Naming a folder you just made isn't its own undo step | Making and naming are one act; two ⌘Zs to undo one drop would feel broken. | Renaming it later, from the menu, is its own step. |
| Card height by dragging, width fixed | Keeps the column grid you chose, and lets a card with a big screenshot show all of it. | No wide cards; a big screenshot is as wide as a column. |
| ⌘+ / ⌘− change the one text size | One setting, already in Settings; nothing stored per note. | You can't make one note bigger than the rest. |
| Columns that keep their cards | Short notes get short cards, with no blank paper. Keeping each card's column stops cards jumping when one leaves. | After many moves, columns can end at different heights. They even out when you switch folders or resize the window. Reading order runs across columns, so the newest note isn't always top-left. |

## Scale and what would change

Sized for today: hundreds of notes, one Mac.

- **Pictures**: each loaded picture is kept shrunk in memory (at most 1,200 pixels, about 3–6 MB decoded). At a few hundred pictures that's fine; at thousands, evict pictures not on screen (an `NSCache`) and keep only their sizes.
- **~5,000+ notes**: loading every file at launch gets slow (about 1 s). Cache the snapshot and load folders lazily.
- **Sorting**: a meaning vector costs about 15–30 ms per note. Vectors are computed in parallel (one model copy per core) and cached in memory by text, as are each note's words, so only new or edited notes cost anything after the first sort. Measured on 2026-10-26 with the Mac otherwise quiet: 200 Inbox notes against 48 filed ones took 4.4 s the first time (release build), down from 9.1 s single-threaded. On 2026-10-27, with other apps keeping the CPU busy (load average 50–500), the same sort took 9–16 s in both the old and new code, run back to back, so streaming costs nothing in total. Under that load the first dozen suggestions arrived after about 1.7 s. At ~2,000 notes, persist the caches to disk and sort incrementally.
- **Two Macs**: put the root in iCloud Drive, then add a file watcher (FSEvents) and conflict handling (two edits to the same note).
- **Other people / sharing**: needs a sync service and an auth model. Out of scope.

## Testing

- `swift test` in `Core/` runs 101 unit tests: folders from dropped notes (draft names from shared words, capitals kept, nothing shared gives none, units and taken names skipped), folder rename and color undo and redo, unused pictures and sending only them to the Trash, pictures and pasted text (see below), undo and redo on a real temp folder (file names, dates, starter marks, the Trash, folders gone or renamed since), Library planning (create, rename on title change, collisions, move, reorder, trash, folders, import de-duplication), the disk round trip in a temp folder (starter-folder notes staying marked through a rename and a reload, case-only renames, Trash, external files, bad UTF-8, corrupt index, reload merge that keeps unsaved text), the importer (fixture `.rtfd` packages), staleness, the sorter (unit cases, young folders needing a closer match and saying why, starter notes not counting as filed by hand, strictness moving both thresholds, the spec's done criterion on the held-out half, streamed batches giving the same answers in order, and batches spreading out over the run), column packing (tall cards, keeping columns when a card leaves, new cards to the shortest column), starter folders (groups by shared words, names with the notes' capitals, units never a name, taken names avoided, too few or blank notes give nothing, sensible groups on the sample) and performance budgets (edits on a 500-note folder < 16 ms, loading 1,000 notes < 1 s, sorting 200 notes < 10 s, starter folders for 250 notes < 10 s in a debug build). The performance tests run one at a time, so two heavy ones don't slow each other past their budgets.
- `swift run sorter-eval` re-fits and re-reports the sorter against baselines, the starter folders against the sample's real folders, and the young-folder threshold on simulated first imports (fitted on tuning notes, checked on held-out ones). It takes about 4 minutes.
- `ImagesAndPasteTests` cover picture links both ways, links that try to leave `.images`, titles and word counts ignoring pictures, a picture-only note, pasted-text cleaning, card heights surviving reload, move and rename, and picture files landing only in `.images`.
- `PicturesUITests` run the real app on an empty folder (`-root`) and read the disk: paste a picture, drag its corner narrower, undo and redo, reopen without changing the file; paste styled text and get the clean version; drag a card taller and double-click back; Show Whole Note stays whole through editing, typing at the end and a restart, until Shrink Note; Full Screen shows the picture at its real size (800 points), keeps the window where it was, edits in place with Return, saves, steps back with Esc twice, closes with ⇧⌘F, and goes back to the board for New Note. They use the clipboard. 5 tests.
- `FoldersByDropUITests` seed four known notes in an empty folder, then drag one card onto the middle of another (a folder named "Miso" holds both on disk; one ⌘Z puts them back), type a name over "New Folder" and undo it with the folder, drop on a card's top strip (reorders, no folder), drop on New Folder, ⌘V on the board, ← / → and the arrow buttons in Full Screen, rename then undo twice, and Clean Up Pictures (only the unlinked file goes). 8 tests; 30 UI tests in all.
- An XCUITest target drives the main flows in demo mode (`-demo` opens a temporary copy of the sample notes): writing a note, accepting suggestions, making and renaming a folder, search, keyboard move, quitting mid-typing (the text survives), undoing and redoing a move, a Move to Trash and a starter folder, ⌘Z while typing or searching leaving the board alone, Settings and the feedback sheet, making a starter folder from an unsorted Inbox, an old Inbox note offering Archive, and the Inbox's import offer (copying from a pretend Stickies folder, no thanks lasting across launches, a refusal offering Ask Again). 17 tests.
- A manual review checklist covers feel, smoothness and real data: see `docs/INSTRUCTIONS.md`.
- Launch options for testing and screenshots: `-demo` (temporary sample library), `-demo -unsorted` (every sample note in Inbox, no folders, like a first import), `-root <path>`, `-stickiesDir <path>` (a pretend Apple Stickies folder), `-folder <name>`, `-search <text>`, `-appearance light|dark`. Any setting can be given the same way, like `-staleDays 14`.
- UI-test lessons: XCUITest on this setup stalls on `NSPredicate` queries over element labels and titles, so the tests check for elements that appear or disappear (`waitForExistence`) instead. It also reads the Edit menu's Undo item as plain "Undo" even when the item's title says "Undo Move", so that wording is on the manual checklist. After a test that relaunches the app, the runner restarts and loses the next test, so a full run ends in `TEST FAILED` and whichever test it lost has to be run alone. Waiting for the app to exit between tests didn't help.
- More UI-test lessons (2026-12-07): XCUITest reports buttons over the full-screen page as "not hittable" even though a click there works, so the test clicks at the button's spot. A confirmation dialog's button also exists on the Touch Bar, so tests click the one in the sheet. Once, after a failure, XCUITest spent 10 minutes on an accessibility snapshot before quitting the app; quitting is quick when nothing fails.
- Reload lesson: answering a macOS prompt makes the app active, which reloads from disk. A reload that reads before queued writes finish drops those notes from the board until the next reload, so import reloads again after its writes.
- Layout lesson: `fixedSize` on text outside a scroll view gets measured at the split view's narrowest width, which can demand a board far taller than the window and push the sidebar and board off the top. The first-run screen did this until v1.3.1.

## Known limits

- Notes are plain text plus pictures. Formatting, and pictures inside Apple Stickies notes, are dropped on import.
- Deleting a note, or a picture from a note, leaves the picture file in `.images` (so undo can bring it back), until Settings › General › Pictures no note uses › Move to Trash. That keeps pictures of notes trashed since launch; a note trashed in an earlier session whose picture was cleaned up comes back from the Trash as text with "Picture not found".
- Pasting with no note open makes a new note, but not over a full-screen note or while a name is being typed. Dropping a picture on a card (not the board) doesn't make a note; drop it on the board's empty space.
- Resizing a card's height isn't on the undo list. Double-click its edge, or Shrink Note, to go back to the usual size.
- Rich text that holds pictures inside it (copied from Notes or Pages) pastes its words only.
- The editor's first line is in the body font, not the card's serif title, as before.
- Keyboard: picking a folder moves the keyboard to its notes. Tab reaches the grid only when Keyboard navigation is on in System Settings.
- Meaning-based matching is English only. Other languages rely on word overlap.
- Short notes often get "No clear match". That's by design.
- Undo covers moves, Archive, Move to Trash, Move All Suggested, making a folder (by dropping, from a starter group or New Folder), renaming, recoloring and deleting a folder. It doesn't cover text after its editor closes, new notes, card size, or import, and its history ends when the app quits. If a note or folder has gone in Finder since, the step says it couldn't undo.
- New folders (fewer than 7 notes you filed yourself) get few suggestions, by design. A folder made from a starter group gets few until you've filed 7 notes into it.
- A note marked as having come with a starter folder is remembered by file name. If you rename its file in Finder while the app is closed, it counts as filed by hand.
- Making a folder by dragging needs a pointer. With the keyboard or VoiceOver, use Move To › New Folder (one note at a time).
- Only one dragged note at a time can make a folder; the draft name compares just the two notes.
- VoiceOver reads cards in the notes' order across columns, using sort priorities. That's checked in code, not yet by ear.
- The fly-to-folder animation is checked through logs (each accepted card's ghost starts at the card and aims at the right folder row), not by screen capture: captures of the window took about 5 s each on the busy Mac, and the flight lasts 0.3 s.
- External edits made while the app is in front show up only after you switch away and back.
- The app is signed ad hoc, so macOS treats each new build as a new app: expect its permission question again after a reinstall.
- Ask Again and the refusal message have only run against a locked test folder. In the one real test (2026-10-31, v1.3.1), choosing Don't Allow on macOS's question didn't stop the copy: all 24 notes came across, and did again on a second try with no new answer. Why isn't known, so don't rely on Don't Allow to keep the app out of Apple Stickies. The Full Disk Access advice shown if Ask Again can't reset the answer hasn't been tried.
- Importing doesn't follow later edits: a note copied once isn't updated when you change it in Apple Stickies.
