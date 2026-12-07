import Foundation
import Testing
@testable import StickiesCore

/// v1.6: folders made by dropping notes on each other, undo for folder names
/// and colors, and cleaning up pictures no note uses.
@Suite struct FolderFromNotesTests {
    let others = ["Renew passport before June", "Call the dentist re crown", "Groceries\nmilk, eggs, bread",
                  "Fix bike brakes", "Birthday card for Sam"]

    @Test func draftNameIsAWordBothNotesUse() {
        let name = FolderFinder.draftName(for: ["Miso cod\nmiso, mirin, sake marinade overnight",
                                                "Miso soup\ndashi, miso, tofu, scallion"], among: others)
        #expect(name == "Miso")
    }

    @Test func draftNameKeepsTheNotesCapitals() {
        let name = FolderFinder.draftName(for: ["PPO run 3\nPPO lr 3e-4, clip 0.2", "PPO entropy\nentropy collapsed early with PPO"],
                                          among: others)
        #expect(name == "PPO" || name == "Entropy")
    }

    @Test func nothingSharedGivesNoDraft() {
        #expect(FolderFinder.draftName(for: ["Renew passport", "Call the dentist"], among: others) == nil)
        #expect(FolderFinder.draftName(for: ["Only one note about miso"], among: others) == nil)
        #expect(FolderFinder.draftName(for: ["", "miso"], among: others) == nil)
    }

    @Test func unitsAndTakenNamesAreSkipped() {
        let pair = ["Bread\n2 cup flour, miso butter", "Pancakes\n1 cup milk, miso caramel"]
        #expect(FolderFinder.draftName(for: pair, among: others) == "Miso")
        let second = FolderFinder.draftName(for: pair, among: others, avoiding: ["MISO"])
        #expect(second != "Miso" && second != "Cup")
        #expect(FolderFinder.draftName(for: ["Inbox zero\ninbox", "Inbox rules\ninbox filters"], among: others) != "Inbox")
    }

    @Test func renameAndRecolorUndoAndRedo() throws {
        var lib = Library.empty()
        let (id, _) = lib.createFolder(named: "Cooking")
        let color = lib.folder(id)!.color
        _ = lib.renameFolder(id, to: "Recipes")
        let r1 = lib.apply(.renameFolder(id, to: "Cooking"))
        let (redo, ops) = try #require(r1)
        #expect(lib.folder(id)?.name == "Cooking")
        #expect(ops.contains(.renameFolder(from: "Recipes", to: "Cooking")))
        #expect(redo == .renameFolder(id, to: "Recipes"))
        let r2 = lib.apply(redo)
        _ = try #require(r2)
        #expect(lib.folder(id)?.name == "Recipes")

        _ = lib.setColor(id, .lilac)
        let r3 = lib.apply(.recolorFolder(id, color))
        let (back, _) = try #require(r3)
        #expect(lib.folder(id)?.color == color)
        #expect(back == .recolorFolder(id, .lilac))
    }

    @Test func renameUndoAvoidsANameTakenSince() throws {
        var lib = Library.empty()
        let (a, _) = lib.createFolder(named: "Cooking")
        _ = lib.renameFolder(a, to: "Recipes")
        _ = lib.createFolder(named: "Cooking")
        let r4 = lib.apply(.renameFolder(a, to: "Cooking"))
        _ = try #require(r4)
        #expect(lib.folder(a)?.name == "Cooking 2")
    }

    @Test func folderChangesOnAGoneFolderDoNothing() {
        var lib = Library.empty()
        #expect(lib.apply(.renameFolder(UUID(), to: "X")) == nil)
        #expect(lib.apply(.recolorFolder(UUID(), .sage)) == nil)
        // Inbox can't be renamed, so there's nothing to undo.
        #expect(lib.apply(.renameFolder(lib.inbox.id, to: "X")) == nil)
    }

    @Test func unusedPicturesAreTheOnesNoNoteLinks() {
        let a = "2026-12-07-100000-aaaaaa.png", b = "2026-12-07-100001-bbbbbb.png", c = "2026-12-07-100002-cccccc.png"
        let texts = ["Shot\n![](../.images/\(a))", "Sized\n<img src=\"../.images/\(b.uppercased())\" width=\"200\">", "No pictures"]
        #expect(NoteImages.unused(files: [c, b, a], linkedFrom: texts) == [c])
        #expect(NoteImages.unused(files: [c, b, a], linkedFrom: texts, keep: [c]).isEmpty)
        #expect(NoteImages.unused(files: [], linkedFrom: texts).isEmpty)
    }

    @Test func cleaningUpSendsOnlyThoseToTheTrash() async throws {
        let t = try TempRoot()
        let used = "2026-12-07-100000-aaaaaa.png", spare = "2026-12-07-100001-bbbbbb.png"
        await t.disk.run([.writeImage(file: used, data: Data([1, 2, 3])), .writeImage(file: spare, data: Data([4, 5]))])
        let files = NoteDisk.imageFiles(root: t.root)
        #expect(Set(files.map(\.name)) == [used, spare])
        #expect(files.first { $0.name == spare }?.bytes == 2)
        let unused = NoteImages.unused(files: files.map(\.name), linkedFrom: ["![](../.images/\(used))"])
        let failures = await t.disk.run([.trashImages(unused)])
        #expect(failures.isEmpty)
        #expect(t.exists(".images", used))
        #expect(!t.exists(".images", spare))
        // A name that could leave .images is refused, not trashed.
        let bad = await t.disk.run([.trashImages(["../Inbox"])])
        #expect(bad.count == 1)
    }
}
