import XCTest

/// Walks the core loop against a local `wrangler dev` (Debug builds talk to localhost:8787):
/// sign in → write → address → post → Posted! → shoebox → open a link → mailbox.
/// Set TEST_RUNNER_SCREENSHOTS=/some/dir to keep a screenshot of every step.
final class PostcardFlowTests: XCTestCase {
    let app = XCUIApplication()

    func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    func testWriteAndPostACard() throws {
        app.launch()
        if app.buttons["Sign in for development"].waitForExistence(timeout: 5) {
            let name = app.textFields["Your first name"]
            name.tap(); name.typeText("Sara")
            shot("01-sign-in")
            app.buttons["Sign in for development"].tap()
        }
        XCTAssertTrue(app.buttons["Write a postcard"].waitForExistence(timeout: 10))
        shot("02-home")
        app.buttons["Write a postcard"].tap()

        // System photo picker (out of process).
        app.buttons["Add photos"].firstMatch.tap()
        let picker = app.otherElements.images.firstMatch.exists ? app : XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let photos = picker.images.matching(identifier: "PXGGridLayout-Info")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10), "photo picker")
        for i in 0..<min(4, photos.count) { photos.element(boundBy: i).tap() }
        print("PICKED", photos.count)
        picker.buttons["Add"].tap()
        XCTAssertTrue(app.images["Cover photo"].waitForExistence(timeout: 15))
        shot("03-front")

        app.buttons["Turn over to write on the back"].tap()
        let note = app.textViews.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.tap(); note.typeText("Greetings from the coast! The water is freezing but we swim every morning anyway.")
        app.buttons["mountain stamp"].tap()
        let city = app.textFields["City (optional)"]
        if (city.value as? String)?.isEmpty ?? true || city.value as? String == "City (optional)" { city.tap(); city.typeText("Lisbon\n") }
        shot("04-back")

        app.buttons["Address it"].tap()
        XCTAssertTrue(app.buttons["Hand-deliver a link"].waitForExistence(timeout: 5))
        app.buttons["Hand-deliver a link"].tap()
        app.buttons["Hand-deliver a link"].tap()
        shot("05-address")
        app.buttons["Post it"].tap()

        // Two hand-delivered links: share sheet → Copy, twice.
        for _ in 0..<2 {
            let post = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Post to'")).firstMatch
            XCTAssertTrue(post.waitForExistence(timeout: 30), "upload finished and queue shown")
            shot("06-queue")
            post.tap()
            let copy = app.descendants(matching: .any).matching(identifier: "Copy").firstMatch
            if !copy.waitForExistence(timeout: 10) { print(app.debugDescription) }
            copy.tap()
        }
        XCTAssertTrue(app.staticTexts["Posted!"].waitForExistence(timeout: 10))
        sleep(2)
        shot("07-posted")
        app.buttons["Done"].tap()

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Your shoebox'")).firstMatch.tap()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'To A friend'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        shot("08-shoebox")
        card.tap()
        sleep(1)
        shot("09-detail")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Postcard from'")).firstMatch.tap()
        sleep(1)
        shot("10-detail-back")

        // Open a postcard link (seeded by the test script) like a recipient with the app.
        if let token = ProcessInfo.processInfo.environment["CARD_TOKEN"] {
            app.open(URL(string: "postcard://c/\(token)")!)
            sleep(4)
            shot("11-viewer")
        }
    }
}
