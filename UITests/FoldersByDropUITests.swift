import AppKit
import XCTest

/// v1.6: dropping notes on each other makes folders, plus pasting onto the
/// board, paging in Full Screen, undoing folder names, and cleaning up
/// pictures. Runs on a fresh folder (-root) seeded with known notes, so it can
/// read what reached the disk. Uses the clipboard.
final class FoldersByDropUITests: XCTestCase {
    var app: XCUIApplication!
    var root: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OSFolders-\(UUID().uuidString.prefix(8))/Organized Stickies")
        let inbox = root.appendingPathComponent("Inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        // Newest first on the board: Miso cod, Miso soup, Passport, Dentist.
        let notes = [("Dentist", "Dentist\ncall about the crown"), ("Passport", "Passport\nrenew before June"),
                     ("Miso soup", "Miso soup\ndashi, miso, tofu, scallion"), ("Miso cod", "Miso cod\nmiso, mirin, sake marinade overnight")]
        for (i, (name, text)) in notes.enumerated() {
            let url = inbox.appendingPathComponent("\(name).md")
            try text.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(Double(i - 10) * 60)], ofItemAtPath: url.path)
        }
        app = XCUIApplication()
        app.launchArguments = ["-root", root.path]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        // The import offer would push cards down; say no thanks once.
        if app.buttons["No Thanks"].waitForExistence(timeout: 2) { app.buttons["No Thanks"].click() }
    }

    override func tearDown() { app.terminate() }

    private func note(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "note-\(title)").firstMatch
    }

    private func folder(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "folder-\(name)").firstMatch
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func exists(_ folder: String, _ file: String, timeout: TimeInterval = 5) -> Bool {
        let path = root.appendingPathComponent(folder).appendingPathComponent(file).path
        let end = Date.now.addingTimeInterval(timeout)
        while Date.now < end {
            if FileManager.default.fileExists(atPath: path) { return true }
            RunLoop.current.run(until: .now.addingTimeInterval(0.2))
        }
        return false
    }

    /// Drags one card and lets go at a point on another, `y` points down from its top.
    private func drag(_ from: XCUIElement, onto to: XCUIElement, y: CGFloat? = nil) {
        let start = from.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = y.map { to.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: $0)) }
            ?? to.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        start.press(forDuration: 0.4, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
    }

    func testDroppingANoteOnAnotherMakesAFolderNamedFromWhatTheyShare() {
        XCTAssertTrue(note("Miso cod").waitForExistence(timeout: 10))
        drag(note("Miso soup"), onto: note("Miso cod"))
        // Named from the word both notes use, with its name field open.
        let field = app.textFields["folderNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Miso")
        field.typeText("\n")
        XCTAssertTrue(folder("Miso").waitForExistence(timeout: 5))
        XCTAssertTrue(exists("Miso", "Miso cod.md"))
        XCTAssertTrue(exists("Miso", "Miso soup.md"))
        XCTAssertTrue(note("Miso cod").waitForNonExistence(timeout: 5))
        XCTAssertTrue(note("Passport").exists, "other notes stay put")

        // One ⌘Z puts both notes back and takes the folder away.
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(folder("Miso").waitForNonExistence(timeout: 5))
        XCTAssertTrue(exists("Inbox", "Miso cod.md"))
        XCTAssertTrue(exists("Inbox", "Miso soup.md"))
        XCTAssertTrue(note("Miso soup").waitForExistence(timeout: 5))
    }

    func testANameTypedOverTheDraftIsUndoneWithTheFolder() {
        XCTAssertTrue(note("Miso cod").waitForExistence(timeout: 10))
        drag(note("Passport"), onto: note("Dentist"))
        let field = app.textFields["folderNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        // Nothing shared: a plain name to type over.
        XCTAssertEqual(field.value as? String, "New Folder")
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Errands\n")
        XCTAssertTrue(exists("Errands", "Passport.md"))
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(folder("Errands").waitForNonExistence(timeout: 5))
        XCTAssertTrue(exists("Inbox", "Passport.md"))
    }

    func testDroppingOnTheTopStripStillReorders() throws {
        XCTAssertTrue(note("Miso cod").waitForExistence(timeout: 10))
        drag(note("Dentist"), onto: note("Miso cod"), y: 6)
        RunLoop.current.run(until: .now.addingTimeInterval(1.0))
        XCTAssertFalse(app.textFields["folderNameField"].exists, "no folder from the top strip")
        let index = try String(contentsOf: root.appendingPathComponent(".organizedstickies.json"), encoding: .utf8)
        let dentist = try XCTUnwrap(index.range(of: "Dentist.md")), cod = try XCTUnwrap(index.range(of: "Miso cod.md"))
        XCTAssertLessThan(dentist.lowerBound, cod.lowerBound, "Dentist now sits before Miso cod")
    }

    func testDroppingANoteOnNewFolderMakesAFolderWithIt() {
        XCTAssertTrue(note("Dentist").waitForExistence(timeout: 10))
        let start = note("Dentist").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.4, thenDragTo: app.buttons["newFolderButton"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                    withVelocity: .slow, thenHoldForDuration: 0.4)
        let field = app.textFields["folderNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Health\n")
        XCTAssertTrue(exists("Health", "Dentist.md"))
    }

    func testPastingOnTheBoardMakesANote() {
        XCTAssertTrue(note("Dentist").waitForExistence(timeout: 10))
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("Bike\nfix the brakes", forType: .string)
        folder("Inbox").click()
        app.typeKey("v", modifierFlags: .command)
        let editor = app.textViews["noteEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(note("Bike").waitForExistence(timeout: 5))
        XCTAssertTrue(exists("Inbox", "Bike.md"))
    }

    func testArrowsPageThroughFullScreen() {
        XCTAssertTrue(note("Miso cod").waitForExistence(timeout: 10))
        note("Miso cod").rightClick()
        let item = app.menuItems.matching(identifier: "Full Screen").allElementsBoundByIndex.first { $0.isHittable }
        try? XCTUnwrap(item).click()
        let page = element("fullScreenNote")
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertTrue(page.staticTexts["1 of 4"].waitForExistence(timeout: 5))
        XCTAssertFalse(element("fullScreenPrevious").isEnabled, "nothing before the first note")
        page.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(page.staticTexts["2 of 4"].waitForExistence(timeout: 5))
        XCTAssertTrue(page.staticTexts["Miso soup"].exists)
        // XCUITest calls buttons over this page "not hittable"; a click at the spot shows a person's click works.
        element("fullScreenNext").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(page.staticTexts["Passport"].waitForExistence(timeout: 5))
        page.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(page.staticTexts["Miso soup"].waitForExistence(timeout: 5))
        page.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))
    }

    func testRenamingAFolderUndoes() {
        XCTAssertTrue(note("Dentist").waitForExistence(timeout: 10))
        app.buttons["newFolderButton"].click()
        let field = app.textFields["folderNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Tennis\n")
        XCTAssertTrue(folder("Tennis").waitForExistence(timeout: 5))
        folder("Tennis").rightClick()
        app.menuItems["Rename"].click()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Squash\n")
        XCTAssertTrue(folder("Squash").waitForExistence(timeout: 5))
        // First ⌘Z: the rename. Second: the new folder itself.
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(folder("Tennis").waitForExistence(timeout: 5))
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(folder("Tennis").waitForNonExistence(timeout: 5))
    }

    func testCleanUpPicturesTrashesOnlyUnusedOnes() throws {
        let images = root.appendingPathComponent(".images")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let used = "2026-12-07-100000-aaaaaa.png", spare = "2026-12-07-100001-bbbbbb.png"
        let png = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            .representation(using: .png, properties: [:])!
        try png.write(to: images.appendingPathComponent(used))
        try png.write(to: images.appendingPathComponent(spare))
        try "Diagram\n![](../.images/\(used))".write(to: root.appendingPathComponent("Inbox/Diagram.md"), atomically: true, encoding: .utf8)
        app.terminate()
        app.launch()
        XCTAssertTrue(note("Diagram").waitForExistence(timeout: 10))

        app.typeKey(",", modifierFlags: .command)
        let count = element("unusedPictures")
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        element("cleanUpPictures").click()
        // The dialog's button, not the Touch Bar's copy of it.
        XCTAssertTrue(app.buttons["Move to Trash"].waitForExistence(timeout: 5))
        let inSheet = app.sheets.buttons["Move to Trash"]
        (inSheet.exists ? inSheet : app.dialogs.buttons["Move to Trash"]).click()
        let end = Date.now.addingTimeInterval(5)
        while Date.now < end, FileManager.default.fileExists(atPath: images.appendingPathComponent(spare).path) {
            RunLoop.current.run(until: .now.addingTimeInterval(0.2))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: images.appendingPathComponent(spare).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: images.appendingPathComponent(used).path), "a linked picture stays")
    }
}
