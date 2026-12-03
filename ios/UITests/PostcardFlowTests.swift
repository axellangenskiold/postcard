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
        app.launchArguments += ["-displayName", "Axel"] // Caveat's l used to get cut off at the end of a name
        app.launch()
        if app.buttons["Sign in for development"].waitForExistence(timeout: 5) {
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

        // Addressing a blank card turns it over and asks for a note first.
        app.buttons["Address it"].tap()
        XCTAssertTrue(app.staticTexts["Don’t you want to write something?"].waitForExistence(timeout: 5))
        shot("04-ask-note")
        app.buttons["Write something"].tap()
        let note = app.textViews.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.tap(); note.typeText("Greetings from the coast! The water is freezing but we swim every morning anyway.")
        app.buttons["Done"].firstMatch.tap()
        let city = app.textFields["Place"]
        if (city.value as? String)?.isEmpty ?? true || city.value as? String == "City or place" { city.tap(); city.typeText("Lisbon\n") }
        app.buttons["A week"].tap()
        app.buttons["mountain stamp"].tap() // turns the card and presses the stamp on
        sleep(1)
        shot("05-back")

        app.buttons["Address it"].tap()
        // The address book (contacts access granted up front: xcrun simctl privacy booted grant contacts <bundle id>).
        app.buttons["Add from your address book"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        if app.buttons["Everyone"].exists { app.buttons["Everyone"].tap() }
        sleep(1)
        shot("06-everyone")
        search.tap(); search.typeText("Kate")
        let kate = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Kate Bell'")).firstMatch
        XCTAssertTrue(kate.waitForExistence(timeout: 5), "search finds Kate")
        kate.tap()
        if app.buttons["Add Kate Bell to favourites"].exists { app.buttons["Add Kate Bell to favourites"].tap() } // starred in an earlier run
        XCTAssertTrue(app.buttons["Remove Kate Bell from favourites"].exists)
        shot("07-address-book")
        app.buttons["Done"].tap()

        let handDeliver = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hand-deliver a link'")).firstMatch
        XCTAssertTrue(handDeliver.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Kate"].exists, "Kate is on the card")
        handDeliver.tap()
        handDeliver.tap()
        shot("08-address")
        app.buttons["Post it"].tap()

        // Kate (Messages, which the simulator can't send, so the share sheet) and two hand-delivered links: Copy, three times.
        for _ in 0..<3 {
            let post = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Post to'")).firstMatch
            XCTAssertTrue(post.waitForExistence(timeout: 30), "upload finished and queue shown")
            if app.buttons["Edit the writing"].exists && !app.staticTexts["Fixed on the way"].exists && post.label.contains("Kate") {
                app.buttons["Edit the writing"].tap()
                let lines = app.textFields["Address line 3"]
                XCTAssertTrue(lines.waitForExistence(timeout: 5))
                lines.tap(); lines.typeText(" & Mars")
                shot("09-edit-writing")
                app.buttons["Save"].tap()
            }
            shot("10-queue")
            post.tap()
            let copy = app.descendants(matching: .any).matching(identifier: "Copy").firstMatch
            if !copy.waitForExistence(timeout: 10) { print(app.debugDescription) }
            copy.tap()
        }
        XCTAssertTrue(app.staticTexts["Posted!"].waitForExistence(timeout: 10))
        sleep(2)
        shot("11-posted")
        app.buttons["Done"].tap()

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Your shoebox'")).firstMatch.tap()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'To Kate'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        shot("12-shoebox")
        card.tap()
        let photo = app.buttons["Photo 2 of 4"]
        XCTAssertTrue(photo.waitForExistence(timeout: 5), "the collage")
        shot("13-detail")
        photo.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5), "photos full screen")
        app.swipeLeft()
        shot("14-photos")
        app.swipeDown(velocity: .slow) // drag down to close
        XCTAssertTrue(app.buttons["Turn it over"].waitForExistence(timeout: 5), "closed by dragging down")
        app.buttons["Turn it over"].tap()
        sleep(1)
        shot("15-detail-back")

        // Open a postcard link (seeded by the test script) like a recipient with the app.
        if let token = ProcessInfo.processInfo.environment["CARD_TOKEN"] {
            app.open(URL(string: "postcard://c/\(token)")!)
            sleep(4)
            shot("16-viewer")
        }
    }
}
