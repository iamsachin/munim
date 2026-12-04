import XCTest

/// The app against a real Munim: the disposable test server (`pnpm test-stack:server`), seeded
/// with apps/ios/seed.py. Everything that crosses to the server is tried here: the sign-in
/// cookie, the token Django asks for, and what each screen reads and changes.
@MainActor final class ReaderFlow: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-munim.server", "http://localhost:8001"]
        app.launch()
        // A run before this one may have left the app signed in.
        if app.tabBars.buttons["Settings"].waitForExistence(timeout: 5) {
            app.tabBars.buttons["Settings"].tap()
            app.buttons["Sign out"].tap()
        }
        XCTAssert(app.secureTextFields["Passphrase"].waitForExistence(timeout: 10))
    }

    /// Keeps a picture of the screen where `MUNIM_SHOTS` says, for looking at after the run.
    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["MUNIM_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }

    private func row(_ title: String) -> XCUIElement {
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    /// A piece of an item's text. It is drawn in a text view, so that words in it can be selected.
    private func words(_ some: String) -> XCUIElement {
        app.textViews.containing(NSPredicate(format: "value CONTAINS %@", some)).firstMatch
    }

    private func signIn(_ passphrase: String) {
        app.secureTextFields["Passphrase"].tap()
        app.secureTextFields["Passphrase"].typeText(passphrase)
        app.buttons["Sign in"].tap()
    }

    func testSigningInReadingAndKeeping() {
        shot("01-sign-in")
        signIn("not the passphrase")
        XCTAssert(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "passphrase")).element(boundBy: 1).waitForExistence(timeout: 10))
        shot("02-refused")
        signIn("four unrelated words")

        // Today: the morning's digest, what is new by source, and the watches that matched.
        XCTAssert(app.staticTexts["Today"].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["This morning's digest"].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Six new items since yesterday")).firstMatch.exists)
        XCTAssert(app.staticTexts["read state"].waitForExistence(timeout: 10))
        shot("02b-today")

        // The Stream, newest first.
        app.tabBars.buttons["Stream"].tap()
        XCTAssert(app.staticTexts["Stream"].waitForExistence(timeout: 10))
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        XCTAssert(row("How to do great work").exists)
        shot("03-stream")

        // Unread leaves out the one item the seed marked read.
        app.buttons["Unread"].tap()
        XCTAssert(row("A year of running").waitForExistence(timeout: 5))
        XCTAssertFalse(row("Show HN").exists)
        app.buttons["Video"].tap()
        XCTAssert(row("Building a home server").waitForExistence(timeout: 5))
        XCTAssertFalse(row("A year of running").exists)
        app.buttons["All"].tap()

        // A discussion: its replies, and folding one with those under it.
        row("What finally got you").tap()
        let fold = app.buttons["Fold reply by tin_orchard"]
        XCTAssert(fold.waitForExistence(timeout: 10))
        XCTAssert(words("Until sync breaks and everything is unread again.").exists)
        shot("04-thread")
        fold.tap()
        XCTAssert(app.buttons["Unfold reply by tin_orchard"].waitForExistence(timeout: 5))
        XCTAssertFalse(words("Until sync breaks and everything is unread again.").exists)
        shot("05-folded")

        // Saving it, which the Library then shows.
        app.buttons["Save"].tap()
        XCTAssert(app.buttons["Saved"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        row("A year of running").tap()
        XCTAssert(words("What broke").waitForExistence(timeout: 10))
        // The highlight the seed made is there to tap: its note opens, and can be changed.
        XCTAssert(words("fails quietly").exists)
        shot("06-article")
        app.navigationBars.buttons.firstMatch.tap()

        row("Building a home server").tap()
        XCTAssert(words("Twelve units").waitForExistence(timeout: 10))
        shot("06b-video")
        app.navigationBars.buttons.firstMatch.tap()

        app.tabBars.buttons["Library"].tap()
        XCTAssert(app.staticTexts["Library"].waitForExistence(timeout: 5))
        shot("07-library")
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Saved")).firstMatch.tap()
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        XCTAssert(row("Show HN").exists)
        shot("08-saved")
        app.navigationBars.buttons.firstMatch.tap()

        // Highlights: the one the seed made, its note changed, and the item opened at it.
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Highlights")).firstMatch.tap()
        let seeded = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "fails quietly")).firstMatch
        XCTAssert(seeded.waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["The whole case for self-hosting."].exists)
        shot("08b-highlights")
        seeded.swipeLeft()
        app.buttons["Note"].tap()
        let note = app.textViews["Note"].exists ? app.textViews["Note"] : app.textFields["Note"]
        XCTAssert(note.waitForExistence(timeout: 5))
        shot("08c-note")
        note.tap()
        note.typeText(" Still true.")
        app.buttons["Save"].tap()
        // Wherever in the note the typing landed, it was kept.
        XCTAssert(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Still true.")).firstMatch.waitForExistence(timeout: 10))
        seeded.tap()
        XCTAssert(words("fails quietly").waitForExistence(timeout: 10))
        shot("08d-at-highlight")

        // A highlight is made by selecting words and choosing Highlight.
        let paragraph = words("Two feeds changed their address")
        paragraph.press(forDuration: 1.2)
        let highlight = app.menuItems["Highlight"].exists ? app.menuItems["Highlight"] : app.buttons["Highlight"]
        XCTAssert(highlight.waitForExistence(timeout: 5))
        shot("08e-select")
        highlight.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "A year of running")).element(boundBy: 1).waitForExistence(timeout: 10), "the new highlight is listed with the first")
        shot("08f-two-highlights")
        app.navigationBars.buttons.firstMatch.tap()

        // RSS feeds: one that fetches and one that cannot; a feed's articles; a feed removed.
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "RSS feeds")).firstMatch.tap()
        let feed = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Low Tech Notes")).firstMatch
        XCTAssert(feed.waitForExistence(timeout: 10))
        let broken = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "The Slow Server")).firstMatch
        XCTAssert(broken.label.contains("Could not refresh this feed. The address answers 404."))
        shot("08g-feeds")
        feed.tap()
        XCTAssert(row("A year of running").waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        broken.swipeLeft()
        app.buttons["Remove"].tap()
        XCTAssert(app.staticTexts["It has no articles."].waitForExistence(timeout: 5))
        app.buttons["Remove feed"].tap()
        XCTAssert(broken.waitForNonExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()

        // Watches: what is watched, what matched, and one added.
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Watches")).firstMatch.tap()
        XCTAssert(app.staticTexts["self-hosting"].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["pgvector"].exists)
        app.textFields["Keyword, person or topic"].tap()
        app.textFields["Keyword, person or topic"].typeText("sqlite")
        app.buttons["Add watch"].tap()
        XCTAssert(app.staticTexts["sqlite"].waitForExistence(timeout: 10))
        shot("08h-watches")
        app.navigationBars.buttons.firstMatch.tap()

        // The digest: its sections, and what each drew on.
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Digest")).firstMatch.tap()
        XCTAssert(app.staticTexts["THREADS WORTH OPENING"].waitForExistence(timeout: 10))
        shot("08i-digest")
        app.navigationBars.buttons.firstMatch.tap()

        // Read later, and a saved page removed from it after a confirmation.
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Read later")).firstMatch.tap()
        XCTAssert(row("How to do great work").waitForExistence(timeout: 10))
        shot("09-later")
        row("How to do great work").tap()
        app.buttons["Remove from Munim"].tap()
        XCTAssert(app.staticTexts["Remove this page from Munim?"].waitForExistence(timeout: 5))
        app.buttons["Remove it"].tap()
        XCTAssert(app.staticTexts["Nothing to read later."].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()

        // Ask: what was asked, as conversations; an answer with the words it rests on; a follow-up sent.
        app.tabBars.buttons["Ask"].tap()
        let about = app.buttons.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "What finally got you", "2 questions")).firstMatch
        XCTAssert(about.waitForExistence(timeout: 10))
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "What did I save about archives?")).firstMatch.exists)
        shot("09a-ask")
        about.tap()
        XCTAssert(app.staticTexts["Summarize this thread"].waitForExistence(timeout: 10))
        XCTAssert(words("Most replies value one read state").exists)
        XCTAssert(app.staticTexts["\u{201C}The read state is the feature\u{201D}"].exists)
        shot("09a-conversation")
        let followUp = app.textFields["Ask a follow-up"].exists ? app.textFields["Ask a follow-up"] : app.textViews["Ask a follow-up"]
        followUp.tap()
        followUp.typeText("And what was lost?")
        app.buttons["send-question"].firstMatch.tap()
        XCTAssert(app.staticTexts["And what was lost?"].waitForExistence(timeout: 10))
        // The test server has no model chosen for Ask, and the answer's place says so in the server's words.
        XCTAssert(app.staticTexts["No model is chosen for Ask. Choose one under AI."].waitForExistence(timeout: 10))
        // A citation opens its item at the words quoted.
        app.swipeDown()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "The read state is the feature")).firstMatch.tap()
        // The words are in a reply the test folded earlier: it is shown all the same, with the words in view.
        XCTAssert(words("The read state is the feature").waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Fold reply by tin_orchard"].exists)
        shot("09a-cited")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        // Search finds a word that only a reply has, and nothing that lacks it.
        app.tabBars.buttons["Stream"].tap()
        app.buttons["Search"].tap()
        XCTAssert(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("optional")
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        XCTAssertFalse(row("A year on paper").exists)
        shot("09b-search")
        app.navigationBars.buttons.firstMatch.tap()

        // The fold was kept by the server: it is still there when the discussion is read again.
        app.tabBars.buttons["Stream"].tap()
        app.terminate()
        app.launch()
        XCTAssert(app.staticTexts["Today"].waitForExistence(timeout: 10), "the sign-in outlives the app")
        app.tabBars.buttons["Stream"].tap()
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        row("What finally got you").tap()
        XCTAssert(app.buttons["Unfold reply by tin_orchard"].waitForExistence(timeout: 10))
        shot("09c-thread-again")
        app.navigationBars.buttons.firstMatch.tap()

        // The look, and the way out.
        app.tabBars.buttons["Settings"].tap()
        // The server lists this app by name, not as an unknown browser.
        XCTAssert(app.staticTexts["Munim app on iPhone"].waitForExistence(timeout: 10))
        shot("10-settings")

        // Revoking asks first: backing out leaves the device signed in, saying yes signs it out.
        let revoke = app.buttons.matching(identifier: "Revoke")
        let asked = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Sign out ", "?")).firstMatch
        XCTAssert(app.staticTexts["Chrome on macOS"].exists && app.staticTexts["Firefox on Linux"].exists)
        XCTAssertEqual(revoke.count, 2)
        revoke.firstMatch.tap()
        XCTAssert(asked.waitForExistence(timeout: 5))
        shot("10b-revoke")
        // There is no Cancel on a phone's popover: a tap anywhere else backs out.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssert(asked.waitForNonExistence(timeout: 5))
        XCTAssertEqual(revoke.count, 2)
        revoke.firstMatch.tap()
        app.buttons["Sign it out"].tap()
        XCTAssert(app.staticTexts["Munim app on iPhone"].waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "count == 1"), evaluatedWith: revoke)
        waitForExpectations(timeout: 10)

        // The others go together, and this iPhone stays.
        app.buttons["Sign out all other devices"].tap()
        XCTAssert(app.staticTexts["Sign out the other device?"].waitForExistence(timeout: 5))
        app.buttons["Sign them out"].tap()
        expectation(for: NSPredicate(format: "count == 0"), evaluatedWith: revoke)
        waitForExpectations(timeout: 10)
        XCTAssert(app.staticTexts["Munim app on iPhone"].exists)
        XCTAssertFalse(app.buttons["Sign out all other devices"].exists)
        app.buttons["Light"].tap()
        app.buttons["Blue"].tap()
        shot("11-light")
        app.tabBars.buttons["Stream"].tap()
        shot("12-stream-light")
        app.tabBars.buttons["Settings"].tap()
        app.buttons["Dark"].tap()
        app.buttons["Amber"].tap()
        app.buttons["Sign out"].tap()
        XCTAssert(app.secureTextFields["Passphrase"].waitForExistence(timeout: 10))
    }
}
