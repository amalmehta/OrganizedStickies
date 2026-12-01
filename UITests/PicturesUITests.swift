import AppKit
import XCTest

/// Pasting pictures and text into a note, resizing a picture and a card. Runs
/// on a fresh empty notes folder (-root), so it can read what reached the disk.
/// These tests use the clipboard.
final class PicturesUITests: XCTestCase {
    var app: XCUIApplication!
    var root: URL!
    /// Screenshots for a person to look at, next to the notes folder.
    var shots: URL { root.deletingLastPathComponent() }

    override func setUpWithError() throws {
        continueAfterFailure = false
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OSPictures-\(UUID().uuidString.prefix(8))/Organized Stickies")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchArguments = ["-root", root.path]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        print("PICTURE TEST FILES: \(shots.path)")
    }

    override func tearDown() { app.terminate() }

    private func note(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "note-\(title)").firstMatch
    }

    /// An item of the open right-click menu (the Note menu has one of the same name).
    private func contextItem(_ title: String) -> XCUIElement {
        // By identifier, not a title predicate: those stall XCUITest here.
        let all = app.menuItems.matching(identifier: title).allElementsBoundByIndex
        return all.first(where: { $0.isHittable }) ?? all[0]
    }

    private func shot(_ name: String) {
        try? app.windows.firstMatch.screenshot().pngRepresentation.write(to: shots.appendingPathComponent("\(name).png"))
    }

    /// A wide test picture, like a screenshot: 1600×800 pixels at 144 dpi (800×400 points).
    private func putPictureOnClipboard() {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 800, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 800, height: 400)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(srgbRed: 0.27, green: 0.40, blue: 0.60, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 800, height: 400).fill()
        NSColor(srgbRed: 0.66, green: 0.35, blue: 0.23, alpha: 1).setFill()
        for i in 0..<8 { NSRect(x: 40 + i * 90, y: 40, width: 60, height: 40 + i * 35).fill() }
        NSGraphicsContext.restoreGraphicsState()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(rep.representation(using: .png, properties: [:])!, forType: .png)
    }

    private func waitForFile(_ name: String, containing needle: String, timeout: TimeInterval = 5) -> String? {
        let url = root.appendingPathComponent("Inbox").appendingPathComponent(name)
        let end = Date.now.addingTimeInterval(timeout)
        while Date.now < end {
            if let s = try? String(contentsOf: url, encoding: .utf8), s.contains(needle) { return s }
            RunLoop.current.run(until: .now.addingTimeInterval(0.2))
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    private func images() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(".images").path)) ?? []
    }

    func testPasteAPictureThenResizeIt() throws {
        app.buttons["newNoteButton"].click()
        let editor = app.textViews["noteEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.typeText("Build error\n")
        putPictureOnClipboard()
        editor.typeKey("v", modifierFlags: .command)
        editor.typeText("fixed by cleaning DerivedData")
        RunLoop.current.run(until: .now.addingTimeInterval(1))
        shot("1-pasted-in-editor")

        // The picture is a link in the file, and its bytes are in .images.
        let text = try XCTUnwrap(waitForFile("Build error.md", containing: "fixed by"))
        XCTAssertTrue(text.hasPrefix("Build error\n![](../.images/"), text)
        XCTAssertTrue(text.hasSuffix(".png)\nfixed by cleaning DerivedData"), text)
        XCTAssertEqual(images().count, 1)

        // Drag the picture's bottom-right corner left: it gets narrower.
        let f = editor.frame
        let lineHeight: CGFloat = 19
        let pictureWidth = min(f.width - 2, 800)
        let corner = CGPoint(x: f.minX + pictureWidth - 4, y: f.minY + 2 + lineHeight + pictureWidth / 2 - 4)
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let win = app.windows.firstMatch.frame
        let start = origin.withOffset(CGVector(dx: corner.x - win.minX, dy: corner.y - win.minY))
        start.hover()
        RunLoop.current.run(until: .now.addingTimeInterval(0.3))
        shot("2-hover-handle")
        start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: -110, dy: 0)))
        RunLoop.current.run(until: .now.addingTimeInterval(0.6))
        shot("3-resized-in-editor")
        let resized = try XCTUnwrap(waitForFile("Build error.md", containing: "width="))
        XCTAssertTrue(resized.contains("<img src=\"../.images/"), resized)

        // Undo puts it back to full width.
        editor.typeKey("z", modifierFlags: .command)
        XCTAssertNotNil(waitForFile("Build error.md", containing: "![](../.images/"))
        editor.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertNotNil(waitForFile("Build error.md", containing: "width="))

        // On the card: title, picture, then the text.
        editor.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(note("Build error").waitForExistence(timeout: 5))
        RunLoop.current.run(until: .now.addingTimeInterval(0.6))
        shot("4-card")
        XCTAssertTrue((note("Build error").label).contains("1 picture"), note("Build error").label)

        // Opening it again shows the same picture, and leaving it changes nothing.
        let before = try XCTUnwrap(waitForFile("Build error.md", containing: "width="))
        note("Build error").click()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        RunLoop.current.run(until: .now.addingTimeInterval(0.6))
        shot("5-reopened")
        editor.typeKey(.escape, modifierFlags: [])
        RunLoop.current.run(until: .now.addingTimeInterval(1))
        XCTAssertEqual(waitForFile("Build error.md", containing: "width="), before)
    }

    func testPastedTextArrivesClean() throws {
        app.buttons["newNoteButton"].click()
        let editor = app.textViews["noteEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let pb = NSPasteboard.general
        pb.clearContents()
        // Rich text as a web page would put it, with its plain copy.
        let rich = NSAttributedString(string: "Packing list\r\n\u{2022}\tSkins\u{00A0}and crampons\r\n\r\n\r\n\u{2022}\tSun cream",
                                      attributes: [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.systemRed])
        pb.setData(try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]), forType: .rtf)
        pb.setString(rich.string, forType: .string)
        editor.typeKey("v", modifierFlags: .command)
        RunLoop.current.run(until: .now.addingTimeInterval(0.4))
        shot("6-pasted-text")
        editor.typeKey(.escape, modifierFlags: [])
        let text = waitForFile("Packing list.md", containing: "Sun")
        XCTAssertEqual(text, "Packing list\n- Skins and crampons\n\n- Sun cream")
    }

    func testDragACardTallerAndBack() throws {
        app.buttons["newNoteButton"].click()
        let editor = app.textViews["noteEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.typeText((["Long note"] + (1...20).map { "line \($0)" }).joined(separator: "\n"))
        editor.typeKey(.escape, modifierFlags: [])
        let card = note("Long note")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let shortHeight = card.frame.height
        RunLoop.current.run(until: .now.addingTimeInterval(0.5))
        shot("7-card-usual")
        func edge() -> XCUICoordinate {
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: -3))
        }

        // A little taller: part of the note, saved in the index, not the note.
        edge().press(forDuration: 0.2, thenDragTo: edge().withOffset(CGVector(dx: 0, dy: 80)))
        RunLoop.current.run(until: .now.addingTimeInterval(0.8))
        let partHeight = card.frame.height
        XCTAssertGreaterThan(partHeight, shortHeight + 50)
        let index = try String(contentsOf: root.appendingPathComponent(".organizedstickies.json"), encoding: .utf8)
        XCTAssertTrue(index.contains("\"heights\""), index)
        XCTAssertNotNil(waitForFile("Long note.md", containing: "line 20"))
        XCTAssertFalse(try String(contentsOf: root.appendingPathComponent("Inbox/Long note.md"), encoding: .utf8).contains("height"))

        // Double-click the edge: back to the usual size.
        edge().doubleClick()
        RunLoop.current.run(until: .now.addingTimeInterval(0.8))
        XCTAssertEqual(card.frame.height, shortHeight, accuracy: 4)

        // Dragged past the end: the whole note, which stays whole.
        edge().press(forDuration: 0.2, thenDragTo: edge().withOffset(CGVector(dx: 0, dy: 600)))
        RunLoop.current.run(until: .now.addingTimeInterval(0.8))
        shot("8-card-dragged")
        let wholeHeight = card.frame.height
        XCTAssertGreaterThan(wholeHeight, partHeight + 50)
        card.rightClick()
        XCTAssertTrue(app.menuItems["Shrink Note"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.menuItems["Show Whole Note"].exists)
        app.typeKey(.escape, modifierFlags: [])
        // Shrink Note brings it back.
        card.rightClick()
        app.menuItems["Shrink Note"].click()
        RunLoop.current.run(until: .now.addingTimeInterval(0.8))
        XCTAssertEqual(card.frame.height, shortHeight, accuracy: 4)
    }

    func testShowWholeNoteStaysOpenUntilShrink() throws {
        app.buttons["newNoteButton"].click()
        let editor = app.textViews["noteEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.typeText((["Trip plan"] + (1...40).map { "step \($0)" }).joined(separator: "\n"))
        editor.typeKey(.escape, modifierFlags: [])
        let card = note("Trip plan")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let shortHeight = card.frame.height

        card.rightClick()
        app.menuItems["Show Whole Note"].click()
        RunLoop.current.run(until: .now.addingTimeInterval(0.8))
        let wholeHeight = card.frame.height
        XCTAssertGreaterThan(wholeHeight, shortHeight + 300)

        // Opening it keeps it whole. (It's taller than the window now, so click near its top.)
        card.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 40, dy: 30)).click()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        RunLoop.current.run(until: .now.addingTimeInterval(0.6))
        shot("9-whole-note-open")
        // Open, it's still the whole note: taller than the 560-point cap, no scrolling.
        XCTAssertGreaterThan(editor.frame.height, 600)
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("\nstep 41")
        RunLoop.current.run(until: .now.addingTimeInterval(0.5))
        shot("9b-typed-at-the-end")
        editor.typeKey(.escape, modifierFlags: [])
        RunLoop.current.run(until: .now.addingTimeInterval(0.8))
        XCTAssertGreaterThanOrEqual(card.frame.height, wholeHeight)

        // Still whole after a fresh start.
        app.terminate()
        app.launch()
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        RunLoop.current.run(until: .now.addingTimeInterval(0.8))
        XCTAssertGreaterThanOrEqual(card.frame.height, wholeHeight)

        card.rightClick()
        XCTAssertFalse(app.menuItems["Show Whole Note"].exists)
        app.menuItems["Shrink Note"].click()
        RunLoop.current.run(until: .now.addingTimeInterval(0.8))
        shot("10-shrunk")
        // The usual preview again (it may have gained a footer row since the restart).
        XCTAssertLessThan(card.frame.height, shortHeight + 60)
    }

    func testFullScreenShowsTheWholeNoteThenGoesBack() throws {
        app.buttons["newNoteButton"].click()
        let editor = app.textViews["noteEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.typeText("Ski trip\nThe route, with a screenshot:\n")
        putPictureOnClipboard()
        editor.typeKey("v", modifierFlags: .command)
        editor.typeText("Last line after the picture.")
        editor.typeKey(.escape, modifierFlags: [])
        let card = note("Ski trip")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch
        let windowed = window.frame

        // Right-click › Full Screen: the note fills the window, which stays where it was.
        card.rightClick()
        contextItem("Full Screen").click()
        let page = app.descendants(matching: .any).matching(identifier: "fullScreenNote").firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        RunLoop.current.run(until: .now.addingTimeInterval(0.5))
        shot("11-full-screen")
        XCTAssertEqual(window.frame, windowed)
        XCTAssertTrue(page.staticTexts["Last line after the picture."].exists)
        // The picture at its real size (800 points), not the card's width.
        let picture = page.images.firstMatch
        XCTAssertTrue(picture.exists)
        XCTAssertEqual(picture.frame.width, min(800, window.frame.width - 128), accuracy: 4)
        XCTAssertFalse(app.textViews["noteEditor"].exists)

        // Return edits in place; Esc goes back to reading, then back to the board.
        page.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText(" Edited full screen.")
        shot("12-full-screen-editing")
        editor.typeKey(.escape, modifierFlags: [])
        RunLoop.current.run(until: .now.addingTimeInterval(0.5))
        shot("12b-full-screen-done-editing")
        XCTAssertFalse(app.textViews["noteEditor"].exists)
        XCTAssertTrue(page.staticTexts["Last line after the picture. Edited full screen."].waitForExistence(timeout: 5))
        XCTAssertNotNil(waitForFile("Ski trip.md", containing: "Edited full screen."))
        page.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))
        RunLoop.current.run(until: .now.addingTimeInterval(0.4))
        shot("13-back-to-board")
        XCTAssertEqual(window.frame, windowed)
        XCTAssertTrue(card.exists)

        // ⌘⇧F (Note › Full Screen) closes it too.
        card.rightClick()
        contextItem("Full Screen").click()
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        app.typeKey("f", modifierFlags: [.command, .shift])
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))

        // New Note from the toolbar over a full-screen note goes back to the board to write it.
        card.rightClick()
        contextItem("Full Screen").click()
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        app.buttons["newNoteButton"].click()
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
    }
}
