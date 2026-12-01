import Foundation
import Testing
@testable import StickiesCore

@Suite struct NoteImageTests {
    let name = "2026-11-30-101203-a1b2c3.png"

    @Test func bothLinkFormsRoundTrip() {
        let full = NoteImage(fileName: name)
        let small = NoteImage(fileName: name, width: 180)
        #expect(full.markdown == "![](../.images/\(name))")
        #expect(small.markdown == "<img src=\"../.images/\(name)\" width=\"180\">")
        #expect(NoteImages.images(in: "a\n\(full.markdown)\nb\n\(small.markdown)") == [full, small])
    }

    @Test func linksThatCouldEscapeTheFolderAreText() {
        for text in ["![](../.images/../secret.png)", "![](../.images/a..b.png)", "<img src=\"../.images/../../x.png\">",
                     "![](/etc/passwd)", "![](https://example.com/a.png)", "![](../.images/.hidden.png)"] {
            #expect(NoteImages.images(in: text).isEmpty, "\(text)")
        }
        #expect(!NoteImages.isSafeFileName("../x.png"))
        #expect(!NoteImages.isSafeFileName("a/b.png"))
        #expect(NoteImages.isSafeFileName(name))
    }

    @Test func tinyWidthsAreClampedUp() {
        #expect(NoteImages.images(in: "<img src=\"../.images/\(name)\" width=\"3\">").first?.width == NoteImages.minWidth)
    }

    @Test func segmentsKeepOrder() {
        let text = "Build error\n![](../.images/\(name))\nfixed by cleaning DerivedData"
        #expect(NoteImages.segments(text) == [.text("Build error"), .image(NoteImage(fileName: name)), .text("fixed by cleaning DerivedData")])
    }

    @Test func titleSkipsALeadingPicture() {
        let note = Note(fileName: "", text: "![](../.images/\(name))\n\nBuild error\nmore", modified: .now)
        #expect(note.title == "Build error")
        #expect(note.body == "![](../.images/\(name))\n\nmore")
        #expect(note.plainText == "Build error\nmore")
        #expect(note.wordCount == 3)
    }

    @Test func pictureOnlyNoteIsUntitledButNotBlank() {
        var lib = Library.empty()
        let id = lib.createNote(in: lib.inbox.id, text: "![](../.images/\(name))")!
        #expect(lib.note(id)?.title == "")
        #expect(lib.discardIfBlank(id).isEmpty)
        #expect(lib.persist(id).contains { if case let .write(_, file, _, _) = $0 { file == "Untitled.md" } else { false } })
    }

    @Test func newFileNamesAreSafeAndDistinct() {
        let a = NoteImages.newFileName(ext: "PNG"), b = NoteImages.newFileName(ext: "jp/g")
        #expect(a != b)
        #expect(a.hasSuffix(".png") && b.hasSuffix(".jpg"))
        #expect(NoteImages.isSafeFileName(a) && NoteImages.isSafeFileName(b))
    }
}

@Suite struct PasteTextTests {
    @Test func stylingJunkIsCleaned() {
        let raw = "\r\n\r\n  Title\u{00A0}here  \r\n\u{2022}\tFirst\r\n  \u{25E6} Nested\r\n\r\n\r\n\r\nEnd\u{200B}\t\r\n\r\n"
        #expect(PasteText.clean(raw) == "  Title here\n- First\n  - Nested\n\nEnd")
    }

    @Test func plainTextIsUnchanged() {
        let text = "Racket restring\n58 lbs, poly\n\n- one\n- two"
        #expect(PasteText.clean(text) == text)
    }

    @Test func aLoneBulletIsKept() {
        #expect(PasteText.clean("•") == "•")
    }
}

@Suite struct CardHeightAndImageDiskTests {
    @Test func cardHeightSurvivesReloadMoveAndRename() async throws {
        let t = try TempRoot()
        var lib = try LibraryLoader.load(root: t.root)
        let (folder, mk) = lib.createFolder(named: "Robotics")
        var ops = mk
        let id = lib.createNote(in: lib.inbox.id, text: "Tall note\nwith lines")!
        ops += lib.setCardHeight(id, 240) // not on disk yet: saved with the note
        #expect(ops.count == mk.count)
        ops += lib.persist(id)
        ops += lib.move(id, to: folder)
        lib.setText(id, "Renamed tall note\nwith lines")
        ops += lib.persist(id)
        await t.disk.run(ops)

        let fresh = try LibraryLoader.load(root: t.root)
        #expect(fresh.folder(named: "Robotics")?.notes.first?.cardHeight == 240)
        #expect(lib.merged(withDisk: fresh).note(id)?.cardHeight == 240)

        var again = lib.merged(withDisk: fresh)
        await t.disk.run(again.setCardHeight(id, nil))
        #expect(try LibraryLoader.load(root: t.root).folder(named: "Robotics")?.notes.first?.cardHeight == nil)
    }

    @Test func imagesLandInTheHiddenFolderAndAreNotAFolder() async throws {
        let t = try TempRoot()
        let source = t.root.deletingLastPathComponent().appendingPathComponent("photo.jpg")
        try Data([1, 2, 3]).write(to: source)
        let failures = await t.disk.run([
            .writeImage(file: "a.png", data: Data([9])),
            .copyImage(file: "b.jpg", from: source),
            .writeImage(file: "../escape.png", data: Data([0])),
        ])
        #expect(failures.count == 1)
        let images = t.root.appendingPathComponent(".images")
        #expect(FileManager.default.fileExists(atPath: images.appendingPathComponent("a.png").path))
        #expect(FileManager.default.fileExists(atPath: images.appendingPathComponent("b.jpg").path))
        #expect(!FileManager.default.fileExists(atPath: t.root.appendingPathComponent("escape.png").path))
        let lib = try LibraryLoader.load(root: t.root)
        #expect(!lib.folders.contains { $0.name.hasPrefix(".") })
    }
}
