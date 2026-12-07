# Prompt Log

## 2026-10-26 — Build Organized Stickies from the spec

1. "OrganizedStickies: build this project. Read OrganizedStickies.md in this folder and build what it describes, following its META-INSTRUCTIONS exactly."
   → Read the spec. Ran four question rounds (real need, why not Apple Notes, sorting engine, shape, storage, delivery, look). Measured word counts of the user's Apple Stickies (25 notes, median 14 words), recorded the decisions in the spec, wrote the design doc, then built the app. Testing found and fixed: board window not opening under some launch conditions (moved to an AppKit window), suggestion buttons and the rename field hidden from VoiceOver, arrow keys not reaching the board, first sort taking 9 s for 200 notes (now 4.4 s, parallel), and loud terracotta markers in the sidebar.
2. (Answers in the question widget, summarised: pains are clutter, can't find, stale notes; build a new app that imports Stickies; on-device suggestions; one board window ("it should be within a container / backboard"), notes in a neat grid; one folder at a time; stale = 14 days, suggest only; plain files in real folders; "Muted paper" look; local build for macOS 26; public GitHub repo; import copies only; approved the macOS automation prompt for UI tests; declined screen control for hands-on testing.)
   → Each answer is recorded under DESIGN DECISIONS in the spec.

## 2026-10-27 — Checking the import, then making it smoother

1. "I'm importing my Apple Stickies now. I'll report how many suggestions were right and wrong."
   → Corrected an earlier claim: the 7 UI tests had last passed just before three small changes. Explained what to count and why folders need a few notes first.
2. "make sure data is stored correctly"
   → Ran the importer on the real Apple Stickies into a throwaway folder, printing counts only: 24 of 24 notes copied exactly, edit dates kept, no duplicates on a second run, Apple Stickies unchanged. Found the real library had no imported notes yet.
3. "I've imported. Check my library and rerun the UI tests."
   → The library still had only one typed note, and macOS logged no attempt to read Stickies. All 7 UI tests passed on the shipped build.
4. "After clicking Import it said:" (the message ended there)
   → Asked for the app's exact wording. Still open.
5. "find 10 more things to make this sexy smooth / make the background translucent so it feels "one" with the computer"
   → Pushed back on what glass costs (the board's color follows what's behind it). Built a frosted-glass board, proposed ten changes, and asked which to build. Answers: glass "More see-through"; build cards that fit their text, notes that fly to their folder, and suggestions that appear note by note. While measuring, found word analysis made a new tagger per note: reusing them is about 13× faster.

## 2026-10-28 — Making the glass real

1. "it should feel translucent in the backend ... i.e. "one with the computer""
   → Built a capture made of only the app window and a striped stand-in wallpaper, and found the board let nothing through: every older frosted material draws as flat grey on macOS 26, and earlier window-only captures couldn't have shown it. Moved the whole window to Liquid Glass over a see-through window, and checked light and dark over the stripes.
2. "yeah its better" / "but the sticky should be a bit more oqaue"
   → Cards were already solid, so took it to mean the glass: doubled the paper wash over it (15% → 30%) and rechecked light and dark.
3. "Review the uncommitted changes, commit them in sensible commits with clear messages, and push. Don't commit secrets or build output."
   → The changes had already been committed as one commit; checked it for secrets and build output, ran the attribution checks, and pushed.
4. "commit and push"
   → Committed the new ProjectForge shortcut files and pushed.
5. "the create new sticky button should be bigger"
   → The toolbar sets the button's height, so it got wider instead: "New Note" now shows beside the icon. A larger control size changed nothing, so it was left out.

## 2026-10-29 — Starter folders, and Archive for old Inbox notes

1. "0,5,5"
   → Looked at the app, the code and the real library (counts and dates only): 2 notes, no folders, nothing imported, while Apple Stickies had 8 notes edited this month. Listed 5 things to add and 5 to improve, ranked.
2. "Build add #1 (suggested starter folders) and improve #1 (old Inbox notes get the Archive offer)."
   → Built the Archive fix (suggestion first, then the stale offer, then "No clear match"). For starter folders, the first version grouped notes badly; measuring showed why: comparing two notes with the sentence model was barely better than a coin flip (AUC 0.55–0.60). Tried the contextual model (0.65), the on-device Apple Intelligence model (not available on this Mac) and summed word vectors (0.74), and built on word vectors. Fitted on 70 sample notes, checked on 22 held out: 5 of 6 grouped notes right there. Also measured, and reported, that the sorter's later suggestions into these young folders were right only about half the time.
3. "Commit and push v1.2."
   → Committed v1.2 as one commit and pushed.
4. "Make the sorter stricter with young, small folders so suggestions after starter folders meet the 90% bar, measured the same way as before."
   → The fixed piles gave too few suggestions to fit anything (2 on the tuning pile), and right and wrong suggestions overlapped on every feature. Simulated many 25-note imports instead: v1.2 was right 20–40% of the time after starter folders, and only 53–77% even after perfect hand-made folders, mostly because notes whose topic has no folder drift to the nearest one. Fitted a closer-match threshold for folders under 7 notes (0.33) on tuning-note imports (90% right) and checked it on held-out-note imports (105 wrong suggestions before, none now). A first try at "under 8 notes" lowered the sorter's own tuning numbers (a leave-one-out folder holds 7), so the line moved to 7. Big imports can still make 7+-note mixed starter folders that draw wrong suggestions.
5. "Commit and push v1.2.1."
   → Committed v1.2.1 as one commit and pushed.
6. "Treat folders made from starter groups as young until I've filed notes into them by hand, so big imports are covered too. Measure it the same way."
   → Each folder now remembers which notes came with its starter group (saved by file name in the index, so renames and reloads keep it); only the others count toward the 7. Added simulated 60-note imports and a v1.2.1 column to the evaluation. Big imports went from 10 of 54 suggestions right to 4 of 5; refitting moved the young threshold to 0.32 (91% right on tuning imports); held-out imports still show nothing, where v1.2 showed 105 wrong.
7. "Commit and push v1.2.2."
   → Committed v1.2.2 as one commit and pushed. Noticed the app itself still reported version 1.0.

## 2026-10-30 — The app's version number

1. "Update the app's version number to 1.2.2, reinstall, and commit and push it."
   → Set MARKETING_VERSION to 1.2.2 in project.yml and pointed Info.plist's version keys at the build settings, because XcodeGen had been writing its default 1.0 there. Reinstalled and committed.
2. "2,2,2"
   → Listed 2 cuts, 2 adds and 2 improvements from the app, code and spec, and built nothing. Cuts: the Careful / Eager picker, and the "No clear match" text on cards. Adds: undo, and quick capture. Improvements: a later stale default, and search by words in any order.
3. "Build add #1 (undo) and improve #1 (a later stale default)."
   → Built undo as changes that return their own reverse, tested on a real temp folder. The first try used the window delegate, which Edit › Undo never reached, so undo now lives on a small window subclass, with typing undo kept separate. Deleting a folder undoes too, so earlier steps never lose a folder they need. Raised the stale default to 60 days after recounting: 14 days flags 22 of the 25 Apple Stickies and 60 flags 12, not the 21 and about 10 said in the list. The full UI run then caught ⌘Z doing nothing while typing, with typing steps landing on the board's history: SwiftUI's editor keeps the undo manager it was given first. Fixed that and added a test for the search field.
4. "Commit and push v1.3."
   → Committed and pushed.

## 2026-10-31 — Getting Apple Stickies in

1. "0,1,1"
   → Looked at the app, the code and the real library (counts and dates only): still 2 notes and nothing imported, with an import attempt from 2026-10-27 never explained ("After clicking Import it said:"). Listed 1 add (an import offer on the board) and 1 improvement (make import work in the installed app), and built nothing.
2. "Build add #1 (import offer on the board) and improve #1 (make import work in the installed app)."
   → Tried the installed app on a temporary library: macOS asks whether the app may read another app's data, and once allowed, 24 of 25 notes copied (one blank) with their dates. So the importer worked; what failed was everything around the prompt: silence while it waited, a raw error if refused, no way to be asked again, and a button that vanishes once you've typed a note. Built the Inbox offer, a File menu item, clear messages and Ask Again. The offer names no count, because reading Apple Stickies is what makes macOS ask. Trying the panel found the first-run screen pushing the sidebar and board off the top of the window, from `fixedSize` text outside a scroll view; two wrong guesses first (saved split-view frames, then the window sizing itself to its content), found by logging real view sizes. The real refusal test showed two more things: answering macOS's question could leave the board empty beside "Copied 24 notes", because the reload it triggers read the folder before the writes finished (fixed), and choosing Don't Allow didn't stop the copy, for a reason not yet known (reported, and recorded as a known limit). Didn't import into the real library: that stays one click for me.
3. "Commit and push v1.3.1."
   → Committed and pushed.

## 2026-11-30 — Pasting and resizing pictures and text

1. "OrganizedStickies: update this existing project. It's already built, so change what's here rather than starting it again. What I want changed, in my words: allow for easy pasting / resizing images + text into the stickies. How to go about it: Read OrganizedStickies.md and follow its META-INSTRUCTIONS, then the README and docs, and work the way the project already does. Edit what's here in place. Before rewriting a file wholesale or deleting anything, show me what would change and wait for my yes. Keep the README and docs in step with what changes, and add a CHANGELOG line if the project keeps one."
   → Asked first, since pictures were on the deferred list. Picked: screenshots, pictures from files and the web, and text from elsewhere; pictures shown inline while editing ("screenshots go mid-note"), resized by dragging a corner; files in a hidden `.images` folder linked with plain Markdown; cards resized by dragging their bottom edge (height only); the editor growing with its text; ⌘+ / ⌘− for the one text size; pasted text cleaned to plain. Built v1.4 with an AppKit editor, unit tests, and three UI tests that paste, resize and read the files on disk. All 20 UI tests pass. One unit test (`readsRtfdNotesAsPlainText`) fails in fresh checkouts, because git gives the fixtures today's date; that happened before this change too.
2. "Commit the working tree changes with a sensible message." / "Push it" / "ye" (to opening a pull request)
   → Committed v1.4, pushed the branch and opened a pull request into main.
3. "in \"show whole note\" it should open and stay persistently open until you click \"shrink note\""
   → v1.4.1: a whole note keeps no drag edge, so a stray click can't shrink it; opening it shows all of it instead of a 560-point scrolling box, and the board follows the caret as it grows; the menu offers Shrink Note (renamed from Usual Card Size). A UI test opens, types at the end, restarts and shrinks it.

## 2026-12-01 — Full Screen for one note

1. "OrganizedStickies: update this existing project. It's already built, so change what's here rather than starting it again. What I want changed, in my words: there should be a “full screen” option for each sticky note. like right click, full screen and it covers the whole screen and shows all the multi-modal data How to go about it: Read OrganizedStickies.md and follow its META-INSTRUCTIONS, then the README and docs, and work the way the project already does. Edit what's here in place. Before rewriting a file wholesale or deleting anything, show me what would change and wait for my yes. Keep the README and docs in step with what changes, and add a CHANGELOG line if the project keeps one."
   → Asked first. Picked: the whole screen, reading first with Edit a click away, nothing but the note; skipped the question on what Full Screen does that Show Whole Note doesn't. Built it as the Mac's full screen with the note on top, and a UI test.
2. "where is the show whole note?"
   → Right-click a card › Show Whole Note (Shrink Note once it's whole), or drag the bottom edge past the end.
3. "*by full-screen it should be full screen in the app, not the mac"
   → Took out the Mac full screen: the note now fills the app's window, which stays where it is. Hiding the toolbar over it didn't hold (SwiftUI puts it back), so New Note and search there close the note first. The Mac full-screen test runs had left a broken saved window (89,944 points wide) that macOS restored at each launch, shared with the installed app; later runs replaced it with a normal one. Briefly blamed the app's own sizing, until a trace showed macOS's window restoration doing it, and took that change back out. The UI test covers opening, the picture's real size, editing in place, Esc twice, ⇧⌘F and New Note.
4. "ok, let me know when it's installed"
   → Ran every test: 22 of 22 UI tests pass (three needed a second run alone, as the docs warn), and 91 of 92 unit tests (the known `readsRtfdNotesAsPlainText` date failure). Installed 1.5 and opened it.

## 2026-12-07 — Folders by dropping notes together, and five more

1. "OrganizedStickies: update this existing project. It's already built, so change what's here rather than starting it again. What I want changed, in my words: can drag and drop stickies together to auto-create folders. find 5 more things to improve and do that How to go about it: Read OrganizedStickies.md and follow its META-INSTRUCTIONS, then the README and docs, and work the way the project already does. Edit what's here in place. Before rewriting a file wholesale or deleting anything, show me what would change and wait for my yes. Keep the README and docs in step with what changes, and add a CHANGELOG line if the project keeps one."
   → Asked first: how to tell reorder from "make a folder" (picked: the middle makes a folder, the top strip reorders), the name (a draft from shared words), where (every folder), and whether to build five picks taken from the deferred list and known limits (yes). Built v1.6 with unit tests and a new UI test file on seeded notes.
2. (The app was quit mid-run.) "Please continue from where you left off."
   → Picked up from the unit tests, which a killed run had cut short.

