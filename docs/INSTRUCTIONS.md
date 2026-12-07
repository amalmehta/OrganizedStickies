# Organized Stickies: Instructions

## Install

Needs macOS 26 or later and Xcode 26 (with [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`).

```bash
./scripts/install.sh
```

This builds a Release copy, quits any running copy, replaces `/Applications/Organized Stickies.app` and opens it. The build is signed for this Mac only, so on another Mac Gatekeeper warns the first time (right-click › Open).

Try it without touching your notes:

```bash
open "/Applications/Organized Stickies.app" --args -demo
```

Demo mode opens a fresh temporary copy of the sample notes on every launch. Add `-unsorted` to start with every sample note in the Inbox and no folders, as after a first import:

```bash
open "/Applications/Organized Stickies.app" --args -demo -unsorted
```

## Use

| To… | Do this |
|---|---|
| Write a note | **⌘N**, or the pencil button. New notes go to the folder you're looking at (Inbox from Archive). The first line is the title. |
| Paste with no note open | **⌘V** on the board, or drop picture files or text from another app onto it, makes a new note with them in this folder, open so you can add a title. |
| Paste a picture | With a note open, **⌘V** a screenshot or a copied picture, or drag picture files in from Finder. It goes on its own line where the cursor is, as wide as the card (or its real size, if smaller). |
| Resize a picture | Hover it and drag the dot at its bottom-right corner; near the card's edge it snaps to full width. Or right-click it: **Small**, **Medium**, **Full Width**, **Copy Picture**, **Show in Finder**, **Remove Picture**. **⌘Z** undoes a resize. |
| Paste text | **⌘V** pastes words only: fonts, colors and sizes are dropped, bullets become "- ", and runs of blank lines shrink to one. |
| Card size | Drag a card's bottom edge to show more or less of the note, from about three lines to all of it; double-click the edge to go back. Right-click › **Show Whole Note** (or drag past the end) keeps the whole note showing, while you edit it and after a restart, until you right-click › **Shrink Note**. The open note grows with its text and pictures; a whole note never scrolls inside its card, and the board follows as you type. |
| Full Screen | Right-click a card › **Full Screen**, or select it and press **Space** (as in Finder), or **⇧⌘F** (Note › Full Screen). The note fills the app's window on its folder's paper: big text, and every picture at its real size, as big as the window allows. **←** and **→** (or the arrows beside "3 of 12") go to the previous or next note in the folder, in board order. **Return** or **Edit** writes in it there; **Esc** stops editing, and **Esc** again (or **Exit Full Screen**, or **⇧⌘F**) goes back to the board. It stays inside the window; the Mac's own full screen is View › Enter Full Screen (**⌃⌘F**). New Note or a search from the toolbar goes back to the board first. |
| Text size | **⌘+** (**⌘=**) bigger, **⌘−** smaller, **⌘0** back to the default. The same setting as Settings › Text size. |
| Stop editing | **Esc**, or click empty board space. A blank note disappears by itself. |
| Edit a note | Click it, or select it with the arrow keys and press **Return**. |
| Undo | **⌘Z** takes back the last move, Archive, Move to Trash, Move All Suggested, new folder (from notes, a starter group or ⇧⌘N), rename, color change or deleted folder, and **⌘⇧Z** does it again. While you're typing, **⌘Z** is about your text. Undo history ends when the app quits. |
| Switch folders | Click in the sidebar, or **⌘1**…**⌘9**. **Tab** moves from the sidebar into the board. |
| File a note | Drag it onto a folder in the sidebar, or **⌥⌘1**…**⌥⌘9** (Note › Move To). |
| Make a folder from notes | Drag a card onto the **middle** of another: it says **Make Folder**, and letting go makes a folder with both notes, named from a word they share ("Miso" for two miso recipes; "New Folder" if they share none). The name field opens, so type over it or press Return. Drag a note onto **New Folder** at the bottom of the sidebar, or right-click › Move To › **New Folder**, to give one note a folder of its own. **⌘Z** puts the notes back and removes the folder, name and all. |
| Reorder | Drag a card onto the **top edge** of another: a line shows in the gap, and it goes there. Or drop it on empty board space to put it last. |
| Start folders | With no folders of your own, the Inbox shows **Folders to start with**: groups of notes that share words and meaning. Rename one, then **Make Folder with N Notes** creates it and moves its notes in. **×** skips a group; **Not Now** hides them until you next open the app. |
| Sort the Inbox | Suggestions appear by themselves on Inbox cards. **Move to …** accepts one (**⌘Y** for the selected note); **Move N Suggested** accepts all (**⇧⌘Y**); **×** dismisses. Nothing moves until you click. |
| Archive | **Archive** on a stale note, **⇧⌘E**, or Note › Archive. |
| Delete | **⌘⌫** or right-click › Move to Trash. The file goes to the Finder Trash, so you can get it back. |
| Search | **⌘F**, or the search field. Searches every folder, Archive included. |
| Folders | **⇧⌘N** for a new one. Right-click to rename, recolor, show in Finder or delete (its notes move to Inbox first). |
| Settings | **⌘,**: text size, how many days before "untouched", pictures no note uses, suggestion strictness, import, sample notes. |
| Clean up pictures | Settings › General › **Pictures no note uses** shows how many and how much space. **Move to Trash…** sends them to the Finder Trash. Pictures of notes you've trashed since opening the app are kept, so undo still works. |
| Import Apple Stickies | **Import** on the Inbox until you've imported or said no thanks, then **File › Import from Apple Stickies** or Settings › Import. Copies only; Apple Stickies isn't changed. Running it twice doesn't duplicate. macOS asks once whether the app may read the notes, so choose **Allow**. If you chose Don't Allow, **Ask Again** makes it ask once more. |
| Feedback | The speech-bubble button at the bottom of the sidebar opens a pre-filled GitHub issue in your browser. |

Your notes live in `~/Documents/Organized Stickies/`, one Markdown file per note and one Finder folder per folder. Edit them in any app; changes appear when you switch back.

## Develop

```bash
cd Core && swift test                       # unit tests (logic, disk, importer, sorter done-criterion)
cd Core && swift run -c release sorter-eval --details --write ../docs/SORTER-EVAL.md   # re-fit and report the sorter
xcodegen generate && xcodebuild -project OrganizedStickies.xcodeproj -scheme OrganizedStickies -derivedDataPath build test   # UI tests
swift scripts/make_icon.swift               # redraw the icon
```

UI tests drive the real app in demo mode. macOS asks once for permission to let them control the app ("automation mode").

## Manual review checklist

Things tests can't judge. Check these after any visible change:

- [ ] **Feel**: typing in a card keeps up with fast typing, with no lag or dropped characters (try a 400-word note).
- [ ] **Smoothness**: scrolling Inbox with 40+ cards holds the frame rate. Moving a card animates without a jump. Switching folders has no flicker.
- [ ] **First open**: the welcome screen says what to do, the sidebar shows Inbox and Archive, and Import shows a clear result line.
- [ ] **Import**: after a reinstall, Import makes macOS ask again. Allow copies the notes and says how many. The board shows the notes straight away, not the welcome screen. If macOS really refuses, the panel says so and offers **Ask Again** (so far only seen with a locked test folder).
- [ ] **Real notes**: after importing your Apple Stickies, are the suggestions you see right? Count wrong ones. If more than about 1 in 10 are wrong, switch Settings › Sorting to Careful and tell me which ones.
- [ ] **Undo**: the Edit menu names what it will undo ("Undo Move", "Undo Move All Suggested"). Undoing a Move to Trash brings the note back and leaves no copy in the Trash.
- [ ] **Stale**: does 60 days flag notes you'd actually archive? Old Inbox notes without a folder suggestion show **Archive** too.
- [ ] **Starter folders**: right after importing (no folders yet), do the groups make sense, and do their draft names need much renaming? Count groups with a note that doesn't belong. After making them, expect few suggestions until you've filed 7 notes into a folder yourself (it says "needs a closer match"); are the ones you do get right?
- [ ] **Dark mode**: cards, chips and the sidebar stay quiet and readable.
- [ ] **Glass**: drag a colorful window behind the app: its colors show softly through the board, the toolbar strip and the sidebar, and cards still read easily. With System Settings › Accessibility › Display › Reduce transparency on, the board is solid paper.
- [ ] **Columns**: short notes get short cards. Accepting one card doesn't send the others hopping between columns. Arrow keys move up and down a column, and left and right to the card beside.
- [ ] **Flying notes**: **Move to …** sends the card into its sidebar folder, and the count ticks up as it lands. It never blocks the next click. With Reduce motion on, notes just move.
- [ ] **Streaming**: on a big Inbox the top cards get their suggestions first, and the header says "sorting…" until all are done.
- [ ] **Text size**: Extra large still fits titles and buttons on cards.
- [ ] **VoiceOver** (⌘F5): cards read as title, body and age, and **Move to …** is reachable.
- [ ] **Finder**: rename a note's first line, and its file name follows. Edit a file in TextEdit, switch back, and the card updates.
- [ ] **Pictures**: ⌘⇧⌃4 a screenshot, then ⌘V into an open note: it appears at once, on its own line. Drag the corner: it follows the hand with no lag and snaps to full width near the edge. A pasted photo from Photos, a picture copied in Safari, and a PNG dragged from Finder all work. Scrolling a folder with a dozen picture notes stays smooth.
- [ ] **Pasted text**: copy a styled paragraph from a web page and a bulleted list from Pages or Word: they arrive plain, with "- " bullets and no stray blank lines. A table copied from Numbers or Excel arrives as text, not a picture of the table.
- [ ] **Other Markdown apps**: open a note with a picture in Obsidian or VS Code's preview: the picture shows, at its set width.
- [ ] **Card size**: dragging a card's bottom edge feels direct, and the cards below move smoothly. A whole note stays whole until Shrink Note, and typing at its end keeps the line on screen. In light and dark mode, the fade at a cut card's bottom matches the card.
- [ ] **Full Screen**: right-click › Full Screen on a note with a big screenshot: it opens at once, with no jump, and the screenshot is sharp (not the card's soft copy) and whole on screen. Text reads comfortably at every text size. Return, type, Esc, Esc lands back on the board with the same note selected. In dark mode the page is the folder's dark paper, and the Edit and Exit buttons are easy to find. With Reduce motion on, it fades instead of growing.
- [ ] **Folders from notes**: drag a card slowly over another: the top strip shows a line, the middle shows **Make Folder**, and the card you're dragging never offers to join itself. Is the top strip easy enough to hit when you mean to reorder? Is the draft name one you'd keep? Both cards fly to the new row, and one ⌘Z takes it all back.
- [ ] **Paste on the board**: with no note open, ⌘V a screenshot: a new note opens with it. Drag a PNG from Finder and a picture from Safari onto the board: each makes a note.
- [ ] **Full Screen paging**: ← and → move through the folder with no flicker, and stop at the ends. They do nothing while editing.
- [ ] **Clean up pictures**: the count in Settings matches pictures you removed from notes; after Move to Trash they're in the Finder Trash, and every note's pictures still show.
- [ ] **Quit mid-typing** (⌘Q right after typing): reopen, and the text is there.
