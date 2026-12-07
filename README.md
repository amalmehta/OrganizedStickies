<img src="docs/images/icon.png" width="96" alt="Organized Stickies icon: a sticky note tucked into a folder">

# Organized Stickies

Sticky notes for the Mac that live in folders on one board instead of scattered across your screen. New notes land in an Inbox, and an on-device sorter suggests where each one belongs. It shows why, and it only suggests when it's confident.

![The board: folders in the sidebar, notes as cards, folder suggestions on Inbox notes](docs/images/board.png)

<p>
<img src="docs/images/board-dark.png" width="49%" alt="The board in dark mode">
<img src="docs/images/folder.png" width="49%" alt="A folder with an untouched note offering Archive">
</p>

- **One board, one folder at a time.** Inbox, your folders, Archive, on glass that lets your desktop show through. Each card is as tall as its note. Each note is a plain Markdown file in `~/Documents/Organized Stickies/`.
- **Suggestions, never auto-moves.** On held-out sample notes, all 10 suggestions shown were right, and 9 of 12 longer notes got one ([evaluation](docs/SORTER-EVAL.md)). Short notes usually get "No clear match", by design. With no folders yet, it offers groups of notes as folders to start with.
- **Stale notes surface.** Anything untouched for 60 days or more offers **Archive**.
- **Paste pictures and text.** ⌘V a screenshot into an open note and it sits where you put it; drag its corner to resize it. Pasted text arrives as clean plain text. With no note open, ⌘V or dropping a picture on the board makes a new note. Drag a card's bottom edge to show more or less of it, or right-click › Show Whole Note to keep all of it showing until you choose Shrink Note, and ⌘+ / ⌘− change the text size. Pictures are saved beside your notes, and each note links to them with plain Markdown.
- **Full Screen for one note.** Right-click a card › Full Screen (or select it and press Space) and the note fills the window, with every picture at its real size. ← and → page through the folder; Return edits; Esc goes back.
- **Drop a note on a note to make a folder.** Drag one card onto the middle of another: a new folder holds both, named from a word they share, with its name ready to change. Drop on a card's top edge to reorder instead, or on **New Folder** to give one note a folder of its own.
- **⌘Z takes it back.** Moves, Archive, Move to Trash, Move All Suggested, and making, renaming, recoloring or deleting a folder all undo.
- **Private and free.** Sorting runs on your Mac with Apple's NaturalLanguage framework. No account, no network.
- **Imports Apple Stickies** as copies, offered right on the Inbox. The originals aren't changed. macOS asks once whether the app may read them: choose Allow.

```bash
./scripts/install.sh
```

Requires macOS 26 and Xcode 26.

**Docs:** [Instructions](docs/INSTRUCTIONS.md) · [System design](docs/SYSTEM-DESIGN.md) · [Sorter evaluation](docs/SORTER-EVAL.md) · [File structure](docs/FILE-STRUCTURE.md) · [Prompt log](docs/PROMPTS.md)
