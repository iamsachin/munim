import XCTest

/// The app against a real Munim: the disposable test server (`pnpm test-stack:server`), seeded
/// with apps/ios/seed.py. Everything that crosses to the server is tried here: the sign-in
/// cookie, the token Django asks for, and what each screen reads and changes.
///
/// It is in parts, each a test of its own, so that a change to one screen is tried in two
/// minutes and not in six (owner's request, 2026-12-06): `apps/ios/build.sh test Stream` seeds
/// the server and runs that part alone. Every part passes on the seed as it is, so none rests
/// on what another did; and the parts are numbered in an order in which each also passes
/// after the ones before it, which is how they all run in one go (XCTest runs them by name).
/// A new part goes where what it changes cannot upset a later one: Settings, which deletes
/// everything, is last.
@MainActor final class ReaderFlow: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        let server = ProcessInfo.processInfo.environment["MUNIM_SERVER"] ?? "http://localhost:8001"
        // An iPad's part turns the screen, and with nothing allowed to move iOS leaves part of a
        // turned screen undrawn. The sitting is made afresh, whatever time the last run was left at.
        app.launchArguments = ["-munim.server", server, "-munim.sitting", ""] + (UIDevice.current.userInterfaceIdiom == .pad ? ["-munim.pencil.finger", "NO"] : ["-munim.still"])
        app.launch()
    }

    /// Whether the app has come up signed in. The part before may have left it so; after the
    /// seed, which signs every device out, it has not.
    private func signedIn() -> Bool {
        let field = app.secureTextFields["Passphrase"], today = app.staticTexts["Today"]
        for _ in 0..<60 where !field.exists && !today.exists { usleep(250_000) }
        return today.exists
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

    /// Signs out by the button in Settings, which asks first.
    private func signOut() {
        app.buttons["Sign out"].tap()
        XCTAssert(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Sign out of this")).firstMatch.waitForExistence(timeout: 5))
        shot("01-signing-out")
        // The question's own button, which comes after the one that asked it.
        let both = app.buttons.matching(identifier: "Sign out")
        both.element(boundBy: both.count - 1).tap()
    }

    /// Signs in if the app is not, as every part but the first begins.
    private func open() {
        if !signedIn() { signIn("four unrelated words") }
        XCTAssert(app.staticTexts["Today"].waitForExistence(timeout: 10))
    }

    /// Opens Settings, which is a sheet from the top of Today.
    private func settings() {
        if app.tabBars.buttons["Today"].exists { app.tabBars.buttons["Today"].tap() }
        app.buttons["Settings"].firstMatch.tap()
        XCTAssert(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
    }

    /// Puts Settings away, to go to a tab.
    private func settled() {
        app.buttons["Done"].firstMatch.tap()
        XCTAssert(app.tabBars.buttons["Today"].waitForExistence(timeout: 5))
    }

    /// Opens the Library, whose lists are chips in a row.
    private func library() {
        app.tabBars.buttons["Library"].tap()
        XCTAssert(app.staticTexts["Library"].waitForExistence(timeout: 5))
    }

    /// A chip of the Library's row, brought into sight: the row runs off both edges of the
    /// screen, and which chips are past an edge depends on the one pressed before.
    private func shelf(_ name: String) -> XCUIElement {
        let chip = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssert(chip.waitForExistence(timeout: 10))
        for _ in 0..<4 {
            let past = chip.frame.maxX > app.frame.maxX - 8 ? -1.0 : chip.frame.minX < 8 ? 1.0 : 0
            if past == 0 { break }
            // The row is moved by a drag along it, at the height the chips are.
            let at = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: chip.frame.midY))
            at.press(forDuration: 0.05, thenDragTo: at.withOffset(CGVector(dx: past * 180, dy: 0)))
        }
        return chip
    }

    /// Signing in, and the day's first screen.
    func test1SignIn() {
        if signedIn() {
            settings()
            for _ in 0..<4 where !app.buttons["Sign out"].exists || !app.buttons["Sign out"].isHittable { app.swipeUp() }
            signOut()
        }
        XCTAssert(app.secureTextFields["Passphrase"].waitForExistence(timeout: 10))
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
        // What is begun and not finished leads the sitting.
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "How to do great work", "min left")).firstMatch.exists)
        shot("02b-today")

        // The sign-in outlives the app, even one closed a moment after signing in: iOS has not
        // written the cookie to disk by then, and the app takes it back from the keychain.
        app.terminate()
        app.launch()
        XCTAssert(app.staticTexts["Today"].waitForExistence(timeout: 20), "the sign-in outlives the app")
    }

    /// Today's sitting: pulled longer and shorter, swapped, shuffled, and as it was after reading.
    func test1Today() {
        open()
        let handle = app.descendants(matching: .any)["Minutes you have"].firstMatch
        XCTAssert(handle.waitForExistence(timeout: 10))
        XCTAssertEqual(handle.value as? String, "40 minutes")
        shot("today-01")
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        func pull(_ by: CGFloat) {
            let at = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            at.press(forDuration: 0.1, thenDragTo: at.withOffset(pad ? CGVector(dx: by, dy: 0) : CGVector(dx: 0, dy: by)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        // To where not everything there is fits.
        pull(pad ? -230 : -150)
        let shorter = minutes(handle)
        XCTAssertLessThan(shorter, 26)
        shot("today-02-shorter")
        // What is in the strip, each by its title and its minutes.
        let slabs = app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".* min( left)?, .*"))
        let before = slabs.allElementsBoundByIndex.map(\.label)
        app.buttons["Shuffle"].tap()
        sleep(1)
        XCTAssertNotEqual(slabs.allElementsBoundByIndex.map(\.label), before)
        shot("today-03-shuffled")
        pull(100)
        XCTAssertGreaterThan(minutes(handle), shorter)
        XCTAssertEqual(minutes(handle) % 5, 0)

        // Opened, and come back to: it is where it was, and said to be opened.
        app.buttons["Start reading"].tap()
        XCTAssert(app.buttons["Read later"].firstMatch.waitForExistence(timeout: 10) || app.buttons["Back"].exists)
        (app.buttons["Back"].exists ? app.buttons["Back"] : app.navigationBars.buttons.firstMatch).tap()
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", ", Opened")).firstMatch.waitForExistence(timeout: 10))
        shot("today-04-opened")
        app.swipeUp()
        shot("today-05-under")
        app.swipeUp()
        shot("today-06-foot")
    }

    private func minutes(_ handle: XCUIElement) -> Int { Int((handle.value as? String ?? "").prefix { $0.isNumber }) ?? 0 }

    /// The Stream: its filters, a discussion and its folds, saving, and search.
    func test2Stream() {
        open()
        // The Stream, newest first.
        app.tabBars.buttons["Stream"].tap()
        XCTAssert(app.staticTexts["Stream"].waitForExistence(timeout: 10))
        // It begins with what is unread, which leaves out the one item the seed marked read. Today's
        // part has read one more, whichever its sitting began with: of these two one is always left.
        XCTAssert(row("A year o").waitForExistence(timeout: 10))
        XCTAssertFalse(row("Show HN").exists)
        app.buttons["All"].tap()
        XCTAssert(row("Show HN").waitForExistence(timeout: 10))
        XCTAssert(row("What finally got you").exists)
        XCTAssert(row("How to do great work").exists)
        shot("03-stream")
        app.buttons["Video"].tap()
        XCTAssert(row("Building a home server").waitForExistence(timeout: 5))
        XCTAssertFalse(row("A year of running").exists)
        app.buttons["All"].tap()

        // A story says where else it is: the newsletter that links to it. (Not opened: the
        // Library's part reads it for the first time.)
        app.buttons["Also in 1 other place"].tap()
        let place = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mentioned in Low Tech Weekly")).firstMatch
        XCTAssert(place.waitForExistence(timeout: 5))
        shot("03d-also-in")
        row("A year of running").tap()
        XCTAssert(app.staticTexts["Also in"].waitForExistence(timeout: 10))
        shot("03e-item-also-in")
        app.navigationBars.buttons.firstMatch.tap()

        // A long press mutes who posted a video; Undo brings it back.
        row("Building a home server").press(forDuration: 1)
        let mute = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Mute ")).firstMatch
        XCTAssert(mute.waitForExistence(timeout: 5))
        shot("03c-mute-menu")
        mute.tap()
        XCTAssert(row("Building a home server").waitForNonExistence(timeout: 10))
        app.buttons["Undo"].tap()
        XCTAssert(row("Building a home server").waitForExistence(timeout: 10))

        // A post whose linked page has not been fetched yet says that it is coming.
        row("Show HN").tap()
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Fetching the linked page")).firstMatch.waitForExistence(timeout: 10))
        shot("03b-fetching")
        app.navigationBars.buttons.firstMatch.tap()

        // A discussion: its replies, and folding one with those under it.
        row("What finally got you").tap()
        let fold = app.buttons["Fold reply by tin_orchard"]
        XCTAssert(fold.waitForExistence(timeout: 10))
        XCTAssert(words("Until sync breaks and everything is unread again.").exists)
        // The page the post links to is under it, folded: its name leads to it, its first
        // words are there, and a line unfolds the rest.
        XCTAssert(app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Linked page: Why feeds outlast")).firstMatch.exists)
        XCTAssert(words("Feeds outlast the apps").exists)
        XCTAssert(app.buttons["Show more"].exists)
        shot("04-thread")
        // The linked page stands above the replies: they are brought clear of the bar of buttons.
        app.swipeUp()
        fold.tap()
        XCTAssert(app.buttons["Unfold reply by tin_orchard"].waitForExistence(timeout: 5))
        XCTAssertFalse(words("Until sync breaks and everything is unread again.").exists)
        shot("05-folded")

        // Saving it, which the Library then shows.
        app.buttons["Save"].tap()
        XCTAssert(app.buttons["Saved"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        // Search finds a word that only a reply has, and nothing that lacks it.
        app.tabBars.buttons["Stream"].tap()
        app.buttons["Search"].tap()
        XCTAssert(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("optional")
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        XCTAssertFalse(row("A year on paper").exists)
        // The row says where the word is, since its title does not have it.
        XCTAssert(row("What finally got you").label.contains("In a reply:"))
        XCTAssert(row("What finally got you").label.contains("optional"))
        shot("09b-search")
        // Back from what was found, the list is seen whole: no keyboard comes over it.
        row("What finally got you").tap()
        XCTAssert(app.buttons["Unfold reply by tin_orchard"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()

        // What was saved is in the Library, with what the seed saved.
        library()
        shelf("Saved").tap()
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        XCTAssert(row("Show HN").exists)
        shot("08-saved")

        // The sign-in outlives the app, and the fold was kept by the server: it is still there
        // when the discussion is read again.
        app.terminate()
        app.launch()
        XCTAssert(app.staticTexts["Today"].waitForExistence(timeout: 20), "the sign-in outlives the app")
        app.tabBars.buttons["Stream"].tap()
        // The Stream begins with the unread, and what was opened before is not.
        app.buttons["All"].firstMatch.tap()
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        row("What finally got you").tap()
        XCTAssert(app.buttons["Unfold reply by tin_orchard"].waitForExistence(timeout: 10))
        shot("09c-thread-again")
        // It ends with the next of the list it was opened from.
        for _ in 0..<6 where !app.buttons["onward"].exists || !app.buttons["onward"].isHittable { app.swipeUp() }
        shot("06d-onward")
        app.buttons["onward"].tap()
        XCTAssert(words("What broke").waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
    }

    /// An article: how its text is set, its links, a table and its end.
    func test3Article() {
        open()
        app.tabBars.buttons["Stream"].tap()
        app.buttons["All"].firstMatch.tap()
        XCTAssert(row("A year of running").waitForExistence(timeout: 10))
        row("A year of running").tap()
        XCTAssert(words("What broke").waitForExistence(timeout: 10))
        // The highlight the seed made is there to tap: its note opens, and can be changed.
        XCTAssert(words("fails quietly").exists)
        shot("06-article")
        // On to the next item of the list and back, with no trip to the list between.
        app.buttons["Next item"].tap()
        XCTAssert(words("What broke").waitForNonExistence(timeout: 10))
        shot("06-next")
        app.buttons["Previous item"].tap()
        XCTAssert(words("What broke").waitForExistence(timeout: 10))
        // A flick that begins on the bar under the article is not a press of what it began on.
        let later = app.buttons["Read later"]
        let foot = later.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        foot.press(forDuration: 0.01, thenDragTo: foot.withOffset(CGVector(dx: 0, dy: -60)), withVelocity: 900, thenHoldForDuration: 0)
        XCTAssertFalse(app.buttons["In Read later"].waitForExistence(timeout: 2))
        // A tap is.
        later.tap()
        XCTAssert(app.buttons["In Read later"].waitForExistence(timeout: 5))
        app.buttons["In Read later"].tap()
        XCTAssert(later.waitForExistence(timeout: 5))
        // How the text is set: a font and a size are chosen, seen in the article, and put back.
        app.buttons["Text"].tap()
        XCTAssert(app.buttons["Serif"].waitForExistence(timeout: 5))
        app.buttons["Serif"].tap()
        app.buttons["Larger"].tap()
        XCTAssert(app.buttons["Serif"].isSelected && app.buttons["Larger"].isSelected)
        shot("06-text")
        app.buttons["Sans"].tap()
        app.buttons["Normal"].firstMatch.tap()
        app.buttons["Done"].tap()
        XCTAssertFalse(app.buttons["Serif"].waitForExistence(timeout: 2))
        // A tag: the pill with a plus becomes an empty tag to type in, and Return makes it one,
        // kept in lower case. The tags already in use are offered under it while it is open.
        app.buttons["Add tag"].tap()
        let pill = app.textFields["New tag"]
        XCTAssert(pill.waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Use tag worth keeping"].waitForExistence(timeout: 5))
        pill.typeText("Slow Web\n")
        XCTAssert(app.buttons["Tag: slow web"].waitForExistence(timeout: 10))
        shot("06-tagged")
        // Leaving the pill empty puts the plus back; the mark on a tag takes it off.
        app.buttons["Use tag worth keeping"].tap()
        XCTAssert(app.buttons["Tag: worth keeping"].waitForExistence(timeout: 10))
        app.buttons["Remove tag worth keeping"].tap()
        XCTAssert(app.buttons["Tag: worth keeping"].waitForNonExistence(timeout: 10))
        // The tag leads to everything under it.
        words("Twelve months ago").tap()
        app.buttons["Tag: slow web"].tap()
        XCTAssert(row("A year of running").waitForExistence(timeout: 10))
        shot("06-tag")
        app.navigationBars.buttons.firstMatch.tap()
        // A link that leaves Munim asks first: open it, save it or read it later. This page is
        // nowhere to be fetched, and the sheet says so in the server's words.
        // The link runs over two lines: the end of its first line is pressed.
        let inText = app.links.matching(NSPredicate(format: "label CONTAINS %@", "guessed last spring")).firstMatch
        inText.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.25)).tap()
        XCTAssert(app.buttons["Open"].waitForExistence(timeout: 5))
        shot("06a-link")
        app.buttons["link-later"].tap()
        XCTAssert(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "could not be reached")).firstMatch.waitForExistence(timeout: 30))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertFalse(app.buttons["Open"].waitForExistence(timeout: 2))
        // A link to another place in the same text asks nothing: the screen moves there.
        app.swipeUp()
        let within = app.links["the breakages"].firstMatch
        XCTAssert(within.waitForExistence(timeout: 5))
        within.tap()
        XCTAssertFalse(app.buttons["Open"].waitForExistence(timeout: 2))
        XCTAssert(words("What broke").isHittable)
        shot("06a-within")
        // A table is drawn as one: its cells are there, each a piece of text of its own.
        app.swipeUp()
        app.swipeUp()
        XCTAssert(words("34 min").waitForExistence(timeout: 5))
        XCTAssert(words("Time lost").exists)
        shot("06a-table")
        // Code says the language the server took it for, and is coloured by its parts.
        app.swipeUp()
        XCTAssert(app.staticTexts["Language: Python"].waitForExistence(timeout: 5))
        shot("06a-code")
        // Preview shows a link's page before it is kept or opened, in the same sheet grown tall.
        // This page is kept already, so it is shown from what is kept and nothing is fetched.
        let essay = app.links["a longer essay"].firstMatch
        XCTAssert(essay.waitForExistence(timeout: 5))
        essay.tap()
        XCTAssert(app.buttons["Preview"].waitForExistence(timeout: 5))
        shot("06a-link-choices")
        app.buttons["Preview"].tap()
        XCTAssert(app.staticTexts["How to do great work"].waitForExistence(timeout: 10))
        XCTAssert(words("The first step is to decide").waitForExistence(timeout: 5))
        shot("06a-preview")
        // It is on Read later already, so asking for that changes nothing and the bar says so.
        app.buttons["preview-later"].tap()
        XCTAssert(app.buttons["In Read later"].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        XCTAssert(app.buttons["Done"].waitForNonExistence(timeout: 5))
        // The article ends with that it is finished and what is next in Read later.
        app.swipeUp()
        XCTAssert(app.staticTexts["Finished"].waitForExistence(timeout: 5))
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "How to do great work")).firstMatch.exists)
        shot("06a-ending")
        app.navigationBars.buttons.firstMatch.tap()
    }

    /// Whether something is worth reading: asked only by its button, and what a model said.
    func test3Worth() {
        open()
        app.tabBars.buttons["Stream"].tap()
        app.buttons["All"].firstMatch.tap()
        // Something this short is sooner read than asked about.
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        row("What finally got you").tap()
        XCTAssert(words("I kept five readers").waitForExistence(timeout: 10))
        let ask = app.buttons["Is it worth reading?"].firstMatch
        XCTAssertFalse(ask.waitForExistence(timeout: 2))
        app.navigationBars.buttons.firstMatch.tap()
        // Asked with no model chosen, it says so, and how to choose one.
        row("A year of running").tap()
        XCTAssert(ask.waitForExistence(timeout: 10))
        shot("06c-ask")
        ask.tap()
        XCTAssert(app.staticTexts["No model is chosen for this"].waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Open AI settings"].exists)
        shot("06c-no-model")
        app.navigationBars.buttons.firstMatch.tap()

        let judged = row("Postgres 19")
        for _ in 0..<4 where !judged.exists { app.swipeUp() }
        judged.tap()
        XCTAssert(app.staticTexts["Read the replies"].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["1 of 2 is worth opening"].exists)
        shot("06c-worth")
        // A tap on a passage's line says why it was marked, under its words.
        let claim = app.buttons["Low quality: A sweeping claim with no example."]
        for _ in 0..<3 where !claim.exists || !claim.isHittable { app.swipeUp() }
        claim.tap()
        XCTAssert(app.staticTexts["A sweeping claim with no example."].waitForExistence(timeout: 5))
        shot("06c-reason")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssert(app.staticTexts["A sweeping claim with no example."].waitForNonExistence(timeout: 5))
        // A longer reason is shown whole.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Worth it: First-hand")).firstMatch.tap()
        let long = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "First-hand, over four years")).firstMatch
        XCTAssert(long.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(app.popovers.firstMatch.frame.maxY - long.frame.maxY, 12, "the popup has room under its words")
        shot("06c-reason-long")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        // What was checked is kept, and its sign opens it.
        app.buttons["Fact check: Contradicted"].tap()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Measurements by several people")).firstMatch.waitForExistence(timeout: 5))
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "A year of benchmarks")).firstMatch.exists)
        shot("06d-fact")
        // A page it rests on is asked about, as any link that leaves Munim is.
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "A year of benchmarks")).firstMatch.tap()
        XCTAssert(app.buttons["Preview"].waitForExistence(timeout: 5))
        shot("06d-link")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        // Words chosen to be checked, with no model for it: it says so, and nothing is sent.
        let text = words("Postgres has always been slow")
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 1.2)
        let check = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Fact check")).firstMatch
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Highlight'")).firstMatch.waitForExistence(timeout: 5))
        shot("06d-menu-first")
        // On an iPhone the menu goes on behind its arrow.
        if !check.exists {
            let last = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Explain'")).firstMatch.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: last.maxX + 28, dy: last.midY)).tap()
        }
        XCTAssert(check.waitForExistence(timeout: 5))
        shot("06d-menu")
        check.tap()
        XCTAssert(app.staticTexts["No model is chosen for this"].waitForExistence(timeout: 10))
        shot("06d-no-model")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        // The same words said simply, which has a model of its own to choose.
        XCTAssert(text.waitForExistence(timeout: 5))
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 1.2)
        let explain = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Explain'")).firstMatch
        XCTAssert(explain.waitForExistence(timeout: 5))
        explain.tap()
        XCTAssert(app.staticTexts["Choose one for Explain under AI."].waitForExistence(timeout: 10))
        shot("06e-no-model")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        // What was explained is kept, and more can be asked of it.
        let sign = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Explanation: ")).firstMatch
        for _ in 0..<3 where !sign.exists || !sign.isHittable { app.swipeDown(velocity: .slow) }
        sign.tap()
        XCTAssert(app.staticTexts["In simple words"].waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Simpler"].exists)
        shot("06e-explained")
        app.buttons["Ask more"].tap()
        XCTAssert(app.buttons["send-question"].waitForExistence(timeout: 10))
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "value BEGINSWITH %@", "What does “")).firstMatch.waitForExistence(timeout: 5))
        shot("06e-ask-more")
        app.navigationBars.buttons.firstMatch.tap()
        // The lines can be put away.
        for _ in 0..<3 where !app.switches["Marks"].exists || !app.switches["Marks"].isHittable { app.swipeDown() }
        app.switches["Marks"].switches.firstMatch.tap()
        XCTAssert(claim.waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
    }

    /// A video: its folded description, its transcript, and playing it.
    func test4Video() {
        open()
        app.tabBars.buttons["Stream"].tap()
        app.buttons["All"].firstMatch.tap()
        XCTAssert(row("Building a home server").waitForExistence(timeout: 10))
        row("Building a home server").tap()
        XCTAssert(words("Twelve units").waitForExistence(timeout: 10))
        // A long description is folded to its first lines, with what was said in the video under it.
        XCTAssert(app.buttons["Show more"].exists)
        XCTAssert(words("Transcript (automatic captions)").exists)
        XCTAssert(words("measure the doorway").exists)
        shot("06b-video")
        app.buttons["Show more"].tap()
        XCTAssert(app.buttons["Show less"].waitForExistence(timeout: 5))
        XCTAssert(words("Chapters, sponsors and the music").isHittable)
        shot("06b-described")
        // The line stands at the foot of the screen, where a touch is not taken (since tags came
        // to stand under the title it is a row lower): the text is brought up a little first.
        // It may then lie under the bar of buttons: its left end is clear of it.
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        middle.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        app.buttons["Show less"].coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
        XCTAssert(app.buttons["Show more"].waitForExistence(timeout: 5))
        // Play puts the source's own player where the still was; nothing is loaded from it before.
        XCTAssertFalse(app.webViews.firstMatch.exists)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Play ")).firstMatch.tap()
        XCTAssert(app.webViews.firstMatch.waitForExistence(timeout: 10))
        sleep(8)
        shot("06c-playing")
        app.navigationBars.buttons.firstMatch.tap()

        // One whose transcript a model found not to be needed says why, above its button.
        app.buttons["Video"].tap()
        XCTAssert(row("Introducing a small camera").waitForExistence(timeout: 10))
        row("Introducing a small camera").tap()
        let why = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Transcript not fetched. The description already lists")).firstMatch
        XCTAssert(why.waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Get transcript"].exists)
        shot("06d-not-fetched")
        app.navigationBars.buttons.firstMatch.tap()
    }

    /// Words chosen over several paragraphs are one highlight.
    func test5Across() {
        open()
        app.tabBars.buttons["Stream"].tap()
        app.buttons["All"].firstMatch.tap()
        XCTAssert(row("A year of running").waitForExistence(timeout: 10))
        row("A year of running").tap()
        let first = words("Twelve months ago"), later = words("Instead, the thing I maintain")
        XCTAssert(first.waitForExistence(timeout: 10))
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).press(forDuration: 1, thenDragTo: later.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        shot("08g-across")
        let highlight = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Highlight'")).firstMatch
        XCTAssert(highlight.waitForExistence(timeout: 5))
        highlight.tap()
        sleep(1)
        shot("08g-across-kept")
        app.navigationBars.buttons.firstMatch.tap()
        library()
        shelf("Highlights").tap()
        let kept = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "one small server at home", "Instead, the thing")).firstMatch
        XCTAssert(kept.waitForExistence(timeout: 10))
        shot("08g-across-list")
        // Taken away again, it goes from every paragraph at once.
        kept.press(forDuration: 1)
        app.buttons["Note, or remove"].tap()
        app.buttons["Remove highlight"].tap()
        app.buttons["Remove it"].firstMatch.tap()
        XCTAssert(kept.waitForNonExistence(timeout: 10))
    }

    /// Highlights: the one the seed made, its note, and one made by selecting words.
    func test5Highlights() {
        open()
        library()
        // Highlights: the one the seed made, its note changed, and the item opened at it.
        shelf("Highlights").tap()
        let seeded = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "fails quietly")).firstMatch
        XCTAssert(seeded.waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["The whole case for self-hosting."].exists)
        // It has a tag of its own, which a swipe changes: every tag in use is there to tick.
        XCTAssert(seeded.label.contains("worth keeping"))
        // It is found by a word of its note, copied and shared from a long press, and what
        // is found becomes one file.
        let search = app.textFields["Search highlights"]
        search.tap()
        search.typeText("cheese")
        XCTAssert(app.staticTexts["No highlight has those words."].waitForExistence(timeout: 5))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "whole case\n")
        XCTAssert(seeded.waitForExistence(timeout: 5))
        seeded.press(forDuration: 1)
        XCTAssert(app.buttons["Copy"].waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Share"].exists)
        shot("08b-long-press")
        app.buttons["Copy"].tap()
        app.buttons["Share 1 as Markdown"].tap()
        // iOS's own sheet, with the file named in it; a touch above it puts it away.
        let sheet = app.otherElements["ActivityListView"]
        XCTAssert(sheet.waitForExistence(timeout: 10))
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "munim-highlights")).firstMatch.waitForExistence(timeout: 10))
        shot("08b-share")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssert(sheet.waitForNonExistence(timeout: 10))
        search.tap()
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10) + "\n")
        shot("08b-highlights")
        seeded.swipeLeft()
        app.buttons["Tags"].tap()
        XCTAssert(app.buttons["worth keeping"].waitForExistence(timeout: 5))
        XCTAssert(app.buttons["worth keeping"].isSelected)
        shot("08b-tags")
        app.buttons["Done"].tap()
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
        // A note made on an iPad has a sign after its words here, which opens it.
        let circled = words("Two feeds changed their address")
        let said = app.textViews.containing(NSPredicate(format: "value CONTAINS %@", "Two feeds changed")).allElementsBoundByIndex.map(\.frame)
        XCTAssertEqual(said.count, 1, "it is read out once: \(said)")
        XCTAssert(circled.waitForExistence(timeout: 5))
        shot("08d-circled")

        // A highlight is made by selecting words and choosing Highlight.
        let paragraph = words("Two feeds changed their address")
        // Its first words: the middle is circled already.
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.15)).press(forDuration: 1.2)
        let highlight = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Highlight'")).firstMatch
        XCTAssert(highlight.waitForExistence(timeout: 5))
        shot("08e-select")
        highlight.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "A year of running")).element(boundBy: 2).waitForExistence(timeout: 10), "the new highlight is listed with the first")
        shot("08f-two-highlights")
    }

    /// The Library's other lists: Read later, Saved, feeds, watches and the digest.
    func test6Library() {
        open()
        library()
        // The Library opens on a list (the one last looked at; Read later at first), with the
        // others one touch away.
        shelf("Read later").tap()
        XCTAssert(row("How to do great work").waitForExistence(timeout: 10))
        shot("07-library")
        // Swiped off the list, a row says so and can be put back.
        let queued = row("How to do great work")
        queued.swipeLeft(velocity: .slow)
        app.buttons["Remove from Read later"].tap()
        XCTAssert(app.staticTexts["Removed from Read later"].waitForExistence(timeout: 10))
        XCTAssertFalse(queued.exists)
        shot("07-taken-off")
        app.buttons["Undo"].tap()
        XCTAssert(queued.waitForExistence(timeout: 10))
        // What is begun, articles and books, each to go on with or be done with.
        shelf("Continue").tap()
        let begun = app.buttons["Finished: How to do great work"]
        XCTAssert(begun.waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Finished: The Slow Clock"].exists)
        shot("07-continue")
        begun.tap()
        XCTAssert(begun.waitForNonExistence(timeout: 5))
        app.buttons["Undo"].tap()
        XCTAssert(begun.waitForExistence(timeout: 5))
        shelf("Saved").tap()
        XCTAssert(row("Show HN").waitForExistence(timeout: 10))
        // Newsletters are a list of their own, since an email has arrived.
        shelf("Newsletters").tap()
        XCTAssert(row("A year on paper").waitForExistence(timeout: 10))
        shot("07a-newsletters")
        // Several are marked read at once. One is selected and marked, and that is taken back.
        let email = row("A year on paper")
        app.buttons["Select"].tap()
        email.tap()
        XCTAssert(app.staticTexts["1 selected"].waitForExistence(timeout: 5))
        shot("07b-selecting")
        app.buttons["Mark as read"].tap()
        XCTAssert(app.staticTexts["Marked 1 item as read."].waitForExistence(timeout: 10))
        // The list is of what is unread, so it goes, and Undo brings it back.
        XCTAssert(email.waitForNonExistence(timeout: 5))
        app.buttons["Undo"].tap()
        XCTAssert(app.staticTexts["Marked 1 item as read."].waitForNonExistence(timeout: 5))
        XCTAssert(email.waitForExistence(timeout: 10))
        // The whole list at once, which leaves nothing unread; without the filter it is there.
        app.buttons["Mark all as read"].tap()
        XCTAssert(app.staticTexts["Marked 1 item as read."].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["Nothing matches this filter."].waitForExistence(timeout: 5))
        shot("07c-marked")
        app.buttons["Undo"].tap()
        XCTAssert(email.waitForExistence(timeout: 10))
        XCTAssert((email.value as? String ?? "").contains("Unread"))

        // Tags: each in use, with how much is under it, and what that is.
        shelf("Tags").tap()
        let tag = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "worth keeping")).firstMatch
        XCTAssert(tag.waitForExistence(timeout: 10))
        shot("08f-tags")
        tag.tap()
        XCTAssert(app.staticTexts["Highlights"].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["No item has this tag."].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()

        // RSS feeds: one that fetches and one that cannot; a feed's articles; a feed removed.
        // The chips run off the edge of the screen: the row is moved along to reach the later ones.
        shelf("Feeds").tap()
        let feed = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Low Tech Notes")).firstMatch
        XCTAssert(feed.waitForExistence(timeout: 10))
        let broken = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "The Slow Server")).firstMatch
        XCTAssert(broken.label.contains("Could not refresh this feed. The address answers 404."))
        shot("08g-feeds")
        // Finding feeds is in Discover, which is a touch away.
        app.buttons["Find feeds in Discover"].tap()
        XCTAssert(app.textFields["Find feeds by topic"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        feed.tap()
        // It begins with the unread too: all of it is shown, whether that one was read or not.
        app.buttons["Unread"].firstMatch.tap()
        XCTAssert(row("A year of running").waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        broken.swipeLeft()
        app.buttons["Remove"].tap()
        XCTAssert(app.staticTexts["It has no articles."].waitForExistence(timeout: 5))
        app.buttons["Remove feed"].tap()
        XCTAssert(broken.waitForNonExistence(timeout: 10))

        // Watches: what is watched, what matched, and one added.
        shelf("Watches").tap()
        XCTAssert(app.staticTexts["self-hosting"].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["pgvector"].exists)
        app.textFields["Keyword, person or topic"].tap()
        app.textFields["Keyword, person or topic"].typeText("sqlite")
        app.buttons["Add watch"].tap()
        XCTAssert(app.staticTexts["sqlite"].waitForExistence(timeout: 10))
        shot("08h-watches")

        // The digest: its sections, and what each drew on. Its chip is off the edge: the row moves.
        shelf("Digest").tap()
        XCTAssert(words("Threads worth opening").waitForExistence(timeout: 10))
        shot("08i-digest")

        // Read later, and a saved page removed from it after a confirmation.
        shelf("Read later").tap()
        XCTAssert(row("How to do great work").waitForExistence(timeout: 10))
        shot("09-later")
        // It is long and half read: its row says how much is left, and it opens where it was left.
        XCTAssert(row("How to do great work").label.contains("min left"))
        row("How to do great work").tap()
        let progress = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Read so far")).firstMatch
        XCTAssert(progress.waitForExistence(timeout: 10))
        sleep(2)
        XCTAssertFalse(app.staticTexts["How to do great work"].isHittable, "its title is above, out of sight")
        shot("09d-progress")
        // Its headings are a list to move by: pressing one puts the list away and leads there.
        app.buttons["Contents"].tap()
        let chapter = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Finishing")).firstMatch
        XCTAssert(chapter.waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["3 headings"].exists)
        shot("09d2-contents")
        chapter.tap()
        XCTAssert(chapter.waitForNonExistence(timeout: 5))
        XCTAssert(words("Part 31.").waitForExistence(timeout: 10))
        // Removed at once, with nothing asked; Undo brings it back, and left alone it is gone for good.
        app.buttons["Remove from Munim"].tap()
        XCTAssert(app.staticTexts["Page removed"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["Nothing to read later."].waitForExistence(timeout: 5))
        shot("09e-undo")
        app.buttons["Undo"].tap()
        XCTAssert(row("How to do great work").waitForExistence(timeout: 10))
        row("How to do great work").tap()
        app.buttons["Remove from Munim"].tap()
        XCTAssert(app.staticTexts["Nothing to read later."].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["Page removed"].waitForNonExistence(timeout: 15))
    }

    /// Offline: what this iPhone keeps is read with no connection, and what was read then is
    /// sent once there is one. The app is started again as if with none (`-munim.offline`).
    /// The page's text that begins with, or holds, some words, in an open book.
    private func page(_ some: String) -> XCUIElement { words(some) }

    /// The shelf, and a book read: turned, left and come back to, marked, searched and set.
    func test6Books() {
        open()
        app.tabBars.buttons["Books"].tap()
        let go = app.buttons["Continue reading The Slow Clock"]
        XCTAssert(go.waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["Your reading"].exists && app.staticTexts["Want to read"].exists)
        shot("books-01-shelf")
        go.tap()
        XCTAssert(page("Chapter 1, paragraph 1.").waitForExistence(timeout: 10))
        shot("books-02-open")

        // A flick and a tap at the edge turn the page, and the bars go.
        app.swipeLeft()
        let foot = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Page ")).firstMatch
        XCTAssert(foot.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertFalse(page("Chapter 1, paragraph 1.").isHittable)
        let third = app.textViews.containing(NSPredicate(format: "value CONTAINS %@", "Chapter 1, paragraph 8.")).firstMatch
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        sleep(1)
        XCTAssert(third.isHittable, "a tap in the margin turns the page")
        // Words can be chosen on any page, not only on the first of a chapter.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.35)).press(forDuration: 1.2)
        XCTAssert(app.menuItems["Highlight"].waitForExistence(timeout: 5))
        shot("books-03b-chosen")
        // A tap in the text lets go of what was chosen.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).tap()
        shot("books-03-turned")

        // Its bookmark, from the bars that a tap in the middle brings.
        bars()
        XCTAssert(app.buttons["Bookmark"].waitForExistence(timeout: 5))
        app.buttons["Bookmark"].tap()
        XCTAssert(app.buttons["Bookmarked"].waitForExistence(timeout: 10))

        // The contents lead to a chapter, with a way back.
        app.buttons["Contents"].tap()
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Eleven minutes")).firstMatch.waitForExistence(timeout: 5))
        shot("books-04-contents")
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Eleven minutes")).firstMatch.tap()
        XCTAssert(page("Chapter 3, paragraph 1.").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Contents"].exists, "the page is seen whole")
        let back = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Back to page")).firstMatch
        XCTAssert(back.waitForExistence(timeout: 5))
        shot("books-05-chapter")
        back.tap()
        XCTAssert(back.waitForNonExistence(timeout: 5))
        bars()
        XCTAssert(app.buttons["Bookmarked"].waitForExistence(timeout: 10))

        // Words found lead to their page.
        app.buttons["Search"].firstMatch.tap()
        app.textFields["Words in the book"].typeText("Chapter 2, paragraph 9")
        let hit = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "What the paper said")).firstMatch
        XCTAssert(hit.waitForExistence(timeout: 10))
        // The panel grows with the keyboard, and a touch while it does is lost.
        sleep(1)
        hit.tap()
        XCTAssert(page("Chapter 2, paragraph 9.").waitForExistence(timeout: 10))
        shot("books-06-found")
        bars()

        // Set larger, on paper: the same words are still there.
        app.buttons["Text"].tap()
        app.buttons["Largest"].firstMatch.tap()
        app.swipeUp()
        app.buttons["Paper"].firstMatch.tap()
        sleep(1)
        shot("books-07-text")
        app.buttons["Done"].firstMatch.tap()
        XCTAssert(page("Chapter 2, paragraph 9.").waitForExistence(timeout: 10))
        shot("books-08-paper")

        // Scrolled, and as it was again.
        app.buttons["Text"].tap()
        app.buttons["Scrolling"].tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssert(page("Chapter 2, paragraph 9.").waitForExistence(timeout: 10))
        // The same place as before, by what the foot of the page says, and further on from there.
        func number() -> Int { Int(foot.label.split(separator: " ")[1]) ?? 0 }
        bars()
        let before = number()
        XCTAssertGreaterThanOrEqual(before, 7)
        app.swipeUp()
        sleep(1)
        bars()
        XCTAssertGreaterThanOrEqual(number(), before)
        shot("books-09-scrolled")
        bars()
        app.buttons["Text"].tap()
        app.buttons["Pages"].tap()
        app.buttons["Normal"].firstMatch.tap()
        app.swipeUp()
        app.buttons["As the app"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()

        // Closed, the shelf says how far it is read, and it opens there again.
        app.buttons["Close the book"].tap()
        XCTAssert(go.waitForExistence(timeout: 10))
        shot("books-10-read")
        app.buttons["Details"].firstMatch.tap()
        XCTAssert(app.staticTexts["Mystery, Clocks"].waitForExistence(timeout: 10))
        shot("books-11-details")
        app.buttons["Done"].firstMatch.tap()
        go.tap()
        XCTAssert(app.textViews.containing(NSPredicate(format: "value CONTAINS %@", "Chapter 2")).firstMatch.waitForExistence(timeout: 10))
        bars()
        app.buttons["Close the book"].tap()
    }

    /// Words of a book are marked, noted and coloured, asked about, and part of a day's sitting.
    func test6Marks() {
        open()
        // The book's part is last in the sitting, and opens at its place.
        let slab = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "The Slow Clock, ", "To ")).firstMatch
        XCTAssert(slab.waitForExistence(timeout: 15))
        shot("marks-01-today")
        for _ in 0..<4 where !slab.isHittable { app.swipeUp(velocity: .slow) }
        slab.tap()
        XCTAssert(app.textViews.firstMatch.waitForExistence(timeout: 10))
        // From its beginning, wherever the part before this one left it.
        bars()
        app.buttons["Contents"].tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "The hall")).firstMatch.tap()
        XCTAssert(page("Chapter 1, paragraph 1.").waitForExistence(timeout: 10))
        // The same page was there under the panel, which is still going away.
        sleep(2)

        // Words are said simply beside them, once a model is chosen for it.
        let text = page("Chapter 1, paragraph 1.")
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).press(forDuration: 1.2)
        XCTAssert(app.menuItems["Explain"].waitForExistence(timeout: 5))
        app.menuItems["Explain"].tap()
        XCTAssert(app.staticTexts["Choose one for Explain under AI."].waitForExistence(timeout: 10))
        shot("marks-02-explain")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssert(app.staticTexts["Choose one for Explain under AI."].waitForNonExistence(timeout: 5))

        // A word is chosen, noted, and given a colour.
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).press(forDuration: 1.2)
        XCTAssert(app.menuItems["Highlight"].waitForExistence(timeout: 5))
        XCTAssert(app.menuItems["Note"].exists && app.menuItems["Explain"].exists)
        XCTAssertFalse(app.menuItems["Fact check"].exists, "not in a book")
        shot("marks-02-menu")
        app.menuItems["Note"].tap()
        let note = app.textViews["Note"].exists ? app.textViews["Note"] : app.textFields["Note"]
        XCTAssert(app.buttons["Violet"].waitForExistence(timeout: 10))
        app.buttons["Violet"].tap()
        (note.exists ? note : app.descendants(matching: .any)["Note"].firstMatch).tap()
        app.typeText("Whose clock?")
        shot("marks-03-note")
        app.buttons["Save"].tap()
        sleep(1)
        shot("marks-04-marked")

        // The panel lists it, and the questions asked are there with what they rest on.
        bars()
        app.buttons["Highlights"].firstMatch.tap()
        XCTAssert(app.staticTexts["Whose clock?"].waitForExistence(timeout: 5))
        shot("marks-05-list")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Ask"].firstMatch.tap()
        let cite = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "The eddying clock was slow.")).firstMatch
        XCTAssert(cite.waitForExistence(timeout: 10))
        XCTAssert(app.switches.firstMatch.value as? String == "1")
        shot("marks-06-ask")
        cite.tap()
        XCTAssert(page("Chapter 1, paragraph 5.").waitForExistence(timeout: 10))
        shot("marks-07-cited")

        // Read on to where the sitting ends, which is said there.
        let end = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "That was your sitting")).firstMatch
        bars()
        app.buttons["Contents"].tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Eleven minutes")).firstMatch.tap()
        XCTAssert(page("Chapter 3, paragraph 1.").waitForExistence(timeout: 10))
        for _ in 0..<40 where !end.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
            usleep(400_000)
        }
        shot("marks-08-ends")
        XCTAssert(end.exists)
        end.tap()
        XCTAssert(app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "The Slow Clock, ", "Read")).firstMatch.waitForExistence(timeout: 10))
        shot("marks-09-read")

        // It is among all the highlights, and no model's.
        library()
        shelf("Highlights").tap()
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "The Slow Clock, page 1")).firstMatch.waitForExistence(timeout: 10))
        shot("marks-10-highlights")
        app.tabBars.buttons["Books"].tap()
        XCTAssert(app.staticTexts["Your reading"].waitForExistence(timeout: 10))
        app.staticTexts["Your reading"].swipeUp()
        shot("marks-11-reading")
    }

    /// Brings the bars of an open book, if they are away.
    private func bars() {
        if !app.buttons["Contents"].exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        if !app.buttons["Contents"].waitForExistence(timeout: 5) { shot("no-bars") }
        XCTAssert(app.buttons["Contents"].exists)
    }

    func test7Offline() {
        open()
        library()
        shelf("Saved").tap()
        let post = row("Show HN")
        XCTAssert(post.waitForExistence(timeout: 10))
        // Kept whole a moment after the app opens: its row says so.
        let kept = expectation(for: NSPredicate(format: "label CONTAINS %@", "On this iPhone"), evaluatedWith: post)
        wait(for: [kept], timeout: 30)
        shot("12-kept")
        // Settings says what is kept, and how much room it takes.
        settings()
        app.buttons["Offline reading"].tap()
        XCTAssert(app.staticTexts["Items kept"].waitForExistence(timeout: 10))
        XCTAssert(app.switches.firstMatch.value as? String == "1")
        shot("12a-offline-settings")

        // With no connection the app still opens, says so, and lists what it keeps.
        app.terminate()
        app.launchArguments.append("-munim.offline")
        app.launch()
        // It opens on what is kept, at the list last looked at of the two.
        XCTAssert(app.staticTexts["Library"].waitForExistence(timeout: 20))
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "No connection. Showing what is kept on this iPhone.")).firstMatch
        XCTAssert(line.waitForExistence(timeout: 10))
        XCTAssert(post.waitForExistence(timeout: 10))
        shot("12b-no-connection")
        // A kept item opens, text and discussion.
        post.tap()
        XCTAssert(words("I built this over two years.").waitForExistence(timeout: 10))
        shot("12c-read-offline")
        app.navigationBars.buttons.firstMatch.tap()
        // Marked unread with no connection: done here at once, and told to the server later.
        XCTAssertFalse((post.value as? String ?? "").contains("Unread"))
        post.swipeRight()
        app.buttons["Unread"].tap()
        let unread = expectation(for: NSPredicate(format: "value CONTAINS %@", "Unread"), evaluatedWith: post)
        wait(for: [unread], timeout: 10)
        // What cannot wait says that it needs a connection.
        post.swipeLeft()
        app.buttons["Unsave"].tap()
        XCTAssert(app.staticTexts["This needs a connection."].waitForExistence(timeout: 5))
        XCTAssert(post.exists)

        // Back with a connection: the line goes, and the server has what was done meanwhile.
        app.terminate()
        app.launchArguments.removeAll { $0 == "-munim.offline" }
        app.launch()
        XCTAssert(app.staticTexts["Today"].waitForExistence(timeout: 20))
        XCTAssertFalse(line.exists)
        app.tabBars.buttons["Stream"].tap()
        let streamed = row("Show HN")
        XCTAssert(streamed.waitForExistence(timeout: 10))
        let told = expectation(for: NSPredicate(format: "value CONTAINS %@", "Unread"), evaluatedWith: streamed)
        wait(for: [told], timeout: 15)
        // Left as the seed has it, for the parts after this one: read, it leaves the unread.
        streamed.swipeRight()
        app.buttons["Read"].tap()
        XCTAssert(streamed.waitForNonExistence(timeout: 10))
    }

    /// Discover: what was found, in both ways of laying it out, and the sites to follow. The test
    /// stack has no model, so nothing is looked for.
    func test5Discover() {
        open()
        app.tabBars.buttons["Ask"].tap()
        app.buttons["To read"].tap()
        XCTAssert(app.buttons["Discover"].waitForExistence(timeout: 10))
        app.buttons["Discover"].tap()
        XCTAssert(app.staticTexts["Say what you want to read about"].waitForExistence(timeout: 5))
        shot("discover-01-start")
        let field = app.textFields["What do you want to read about?"].exists ? app.textFields["What do you want to read about?"] : app.textViews["What do you want to read about?"]
        field.tap()
        app.typeText("Sundials\n")
        XCTAssert(app.staticTexts["Choose one for Discover under AI."].waitForExistence(timeout: 10))

        let earlier = row("How did people keep time")
        for _ in 0..<4 where !earlier.exists || !earlier.isHittable { app.swipeUp() }
        earlier.tap()
        XCTAssert(app.staticTexts["Start here"].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["What was found"].exists)
        shot("discover-02-found")
        // Not for the owner: gone, with a way back.
        app.buttons["Not for me: The hour that changed length"].tap()
        XCTAssert(row("The hour that changed length").waitForNonExistence(timeout: 10))
        app.buttons["Undo"].tap()
        XCTAssert(row("The hour that changed length").waitForExistence(timeout: 10))
        app.buttons["List"].tap()
        XCTAssert(app.staticTexts["Start here"].waitForNonExistence(timeout: 5))
        shot("discover-03-list")
        app.buttons["Reading path"].tap()
        for _ in 0..<5 where !app.switches["Keep looking"].firstMatch.exists { app.swipeUp() }
        app.swipeUp()
        shot("discover-04-more")
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["Sites"].firstMatch.tap()
        // A site a page was saved from is suggested for following. Passed over, it goes, and
        // Undo brings it back.
        XCTAssert(app.staticTexts["Suggested"].waitForExistence(timeout: 10))
        let follow = app.buttons["Follow essays.example"]
        XCTAssert(follow.waitForExistence(timeout: 10))
        XCTAssert(app.textFields["Find feeds by topic"].exists)
        XCTAssert(app.buttons["Find feeds"].exists)
        // Its name says why it is listed, and what led to it.
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "essays.example")).firstMatch.tap()
        XCTAssert(app.staticTexts["What led here"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["How to do great work"].exists)
        XCTAssert(app.buttons["Follow feed"].exists)
        shot("08g1-site")
        app.swipeDown(velocity: .fast)
        XCTAssert(app.staticTexts["What led here"].waitForNonExistence(timeout: 5))
        app.buttons["Not interested in essays.example"].tap()
        XCTAssert(app.staticTexts["essays.example will not be suggested again."].waitForExistence(timeout: 10))
        XCTAssert(follow.waitForNonExistence(timeout: 10))
        app.buttons["Undo"].tap()
        XCTAssert(follow.waitForExistence(timeout: 10))
        shot("08g2-suggested")
    }

    /// Ask: conversations, an answer's citations, a follow-up, and a conversation removed.
    func test8Ask() {
        open()
        // A reply is folded first: a citation that points into it must show it all the same.
        app.tabBars.buttons["Stream"].tap()
        app.buttons["All"].firstMatch.tap()
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        row("What finally got you").tap()
        XCTAssert(words("I moved when the fifth app").waitForExistence(timeout: 10))
        // The Stream's part folds it too, when that has run before this one.
        if app.buttons["Fold reply by tin_orchard"].exists { app.buttons["Fold reply by tin_orchard"].tap() }
        XCTAssert(app.buttons["Unfold reply by tin_orchard"].waitForExistence(timeout: 5))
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
        // The conversation is removed at once with all its questions, and Undo is offered.
        app.buttons["Remove conversation"].tap()
        XCTAssert(app.staticTexts["Conversation removed"].waitForExistence(timeout: 5))
        XCTAssert(app.tabBars.buttons["Ask"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Summarize this thread"].exists)
        shot("09a-remove")
    }

    /// Settings: devices, connections, AI, the activity log, security and data, the look, and
    /// everything deleted at the end.
    func test9Settings() {
        open()
        // The look, and the way out.
        settings()
        XCTAssert(app.buttons["Connections"].waitForExistence(timeout: 10))
        shot("10-settings")
        // The devices are further down. The server lists this app by name, not as an unknown browser.
        app.swipeUp()
        XCTAssert(app.staticTexts["Munim app on iPhone"].waitForExistence(timeout: 10))

        // Revoking asks first: backing out leaves the device signed in, saying yes signs it out.
        let revoke = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND NOT label CONTAINS %@", "Sign out ", "other"))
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
        // Muted: a word is tried, hides what it matches, and Undo and Unmute bring it back.
        let says = { (some: String) in self.app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", some)).firstMatch }
        app.swipeDown()
        app.buttons["Muted"].tap()
        XCTAssert(app.staticTexts["Nothing is muted."].waitForExistence(timeout: 10))
        app.buttons["Mute something"].tap()
        let word = app.textFields["Hide titles with"]
        XCTAssert(word.waitForExistence(timeout: 5))
        app.buttons["Mute"].tap()
        XCTAssert(says("Type what to hide first.").waitForExistence(timeout: 5))
        word.tap()
        word.typeText("home server")
        XCTAssert(says("This would have hidden 1 item last week.").waitForExistence(timeout: 10))
        shot("11a-mute")
        app.buttons["Mute"].tap()
        let unmute = app.buttons["Unmute home server"]
        XCTAssert(unmute.waitForExistence(timeout: 10))
        XCTAssert(says("Hidden by home server").waitForExistence(timeout: 5))
        shot("11b-muted")
        // The one over Settings, not the one on the screen under it.
        let undo = app.buttons.matching(identifier: "Undo").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(undo)
        undo?.tap()
        XCTAssert(unmute.waitForNonExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()

        // Notifications: a group told at once, one feed set apart from it, and what that would
        // have sent. The test server has no Apple key, and the screen says that nothing is sent.
        app.buttons["Notifications"].tap()
        XCTAssert(says("this Munim has no Apple key").waitForExistence(timeout: 10))
        XCTAssert(says("Nothing at once").exists)
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "RSS feeds")).firstMatch.tap()
        app.buttons["RSS feeds: At once"].tap()
        XCTAssert(says("same as the group").waitForExistence(timeout: 10))
        let feedOff = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@ AND NOT label BEGINSWITH %@", ": Off", "RSS feeds")).firstMatch
        feedOff.tap()
        let same = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Same as the group: ")).firstMatch
        XCTAssert(same.waitForExistence(timeout: 10))
        shot("11d-notify-group")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(says("1 set apart").waitForExistence(timeout: 10))
        shot("11c-notifications")
        app.swipeUp()
        app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Quiet from")).firstMatch.switches.firstMatch.tap()
        shot("11e-notify-limits")
        app.navigationBars.buttons.firstMatch.tap()

        // Connections: a source switched on, a token kept and forgotten, and how newsletters are set up.
        app.swipeDown()
        app.buttons["Connections"].tap()
        let hackerNews = app.switches["Hacker News"]
        XCTAssert(hackerNews.waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["Disconnected"].firstMatch.exists)
        hackerNews.switches.firstMatch.tap()
        XCTAssert(app.staticTexts["Connected"].waitForExistence(timeout: 10))
        let token = app.secureTextFields["Bearer Token of your X app"]
        app.swipeUp()
        token.tap()
        token.typeText("made-up-token-of-an-x-app-9f3a")
        shot("10c-typed")
        app.buttons["Save token"].tap()
        shot("10c-saved")
        XCTAssert(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Token ending 9f3a")).firstMatch.waitForExistence(timeout: 10))
        shot("10c-connections")
        app.buttons["Disconnect X"].tap()
        app.buttons["Disconnect"].tap()
        XCTAssert(token.waitForExistence(timeout: 10))
        app.swipeDown()
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Newsletters")).firstMatch.tap()
        XCTAssert(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "MUNIM_NEWSLETTER_ADDRESS")).firstMatch.waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        shot("10c-books-row")
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Books by mail")).firstMatch.tap()
        XCTAssert(app.navigationBars["Books by mail"].waitForExistence(timeout: 10))
        shot("10c-books")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        // The AI screen: no key yet, and a monthly limit changed.
        app.buttons["AI"].tap()
        XCTAssert(app.staticTexts["OpenAI"].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["no key"].firstMatch.exists)
        shot("10d-ai")
        app.navigationBars.buttons.firstMatch.tap()

        // The activity log: a line for each run, and the ones that went wrong shown alone.
        app.buttons["Activity"].tap()
        XCTAssert(app.staticTexts["Front page"].firstMatch.waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["3 posts returned"].exists)
        shot("10f-activity")
        app.buttons["Problems"].tap()
        XCTAssert(app.staticTexts["This page has too little text to keep."].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Subscriptions"].exists)
        app.navigationBars.buttons.firstMatch.tap()

        // Security and data: what is sealed, said in the approved words, and an archive made.
        app.buttons["Security and data"].tap()
        XCTAssert(app.staticTexts["Secrets are sealed"].waitForExistence(timeout: 10))
        // A labelled line is read as one element: its label, then its value.
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Nothing yet", "Nothing yet")).firstMatch.waitForExistence(timeout: 10))
        shot("10e-security")
        app.swipeUp()
        app.buttons["Export everything"].tap()
        XCTAssert(app.buttons["Save or share the archive"].waitForExistence(timeout: 20))
        app.navigationBars.buttons.firstMatch.tap()
        app.swipeDown()

        app.buttons["Light"].tap()
        app.buttons["Blue"].tap()
        shot("11-light")
        settled()
        app.tabBars.buttons["Stream"].tap()
        shot("12-stream-light")
        settings()
        app.buttons["Dark"].tap()
        app.buttons["Amber"].tap()

        // Everything deleted, confirmed with the passphrase: a wrong one is refused, the right one empties Munim.
        app.buttons["Security and data"].tap()
        app.swipeUp()
        app.buttons["Delete all data"].tap()
        let confirm = app.secureTextFields["Passphrase"]
        XCTAssert(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        confirm.typeText("not the passphrase")
        app.buttons["Delete everything"].tap()
        XCTAssert(app.staticTexts["That passphrase is not right."].waitForExistence(timeout: 10))
        confirm.tap()
        confirm.typeText("four unrelated words")
        app.buttons["Delete everything"].tap()
        XCTAssert(app.staticTexts["Everything was deleted."].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        settled()
        app.tabBars.buttons["Library"].tap()
        XCTAssert(app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Saved", "0")).firstMatch.waitForExistence(timeout: 10))
        settings()
        app.swipeUp()
        signOut()
        XCTAssert(app.secureTextFields["Passphrase"].waitForExistence(timeout: 10))
    }

    /// Starts the app anew with a finger drawing, as Settings allows: a test has no Pencil.
    private func pencil() {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.terminate()
        app.launchArguments = app.launchArguments.dropLast() + ["YES"]
        app.launch()
        open()
    }

    private func draw(_ from: XCUICoordinate, _ dx: Double, _ dy: Double, hold: Double = 0) {
        from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: dx, dy: dy)), withVelocity: 400, thenHoldForDuration: hold)
    }

    /// Marks and notes on an iPad.
    /// The Pencil's tools are a thin line until it is pressed, and for a while after.
    private func tool(_ name: String) {
        let line = app.buttons["Pencil tools"].firstMatch
        if !app.buttons[name].firstMatch.exists, line.waitForExistence(timeout: 6) { line.tap() }
        app.buttons[name].firstMatch.tap()
    }

    func testPencil() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "an iPad's part")
        pencil()
        side("Stream").tap()
        // What a part before this one read is listed too.
        app.buttons["All"].firstMatch.tap()
        XCTAssert(row("A year of running").waitForExistence(timeout: 10))
        row("A year of running").tap()
        let first = words("Twelve months ago")
        XCTAssert(first.waitForExistence(timeout: 10))
        if app.buttons["Fill the window"].exists { app.buttons["Fill the window"].tap() }
        sleep(1)
        shot("pencil-01-page")

        // A line under words underlines them, and opens a note beside them.
        let top = first.coordinate(withNormalizedOffset: .zero)
        draw(top.withOffset(CGVector(dx: 4, dy: 24)), 170, 1, hold: 2)
        XCTAssert(app.buttons["Speak"].waitForExistence(timeout: 5))
        shot("pencil-02-underlined")
        app.buttons["Type"].tap()
        app.textViews["Note"].exists ? app.textViews["Note"].typeText("Since when?") : app.textFields["Note"].typeText("Since when?")
        app.buttons["Save note"].tap()
        // Written on as well.
        let done = app.buttons["Done"].firstMatch
        shot("pencil-03-typed")
        done.tap()
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Since when?")).firstMatch.waitForExistence(timeout: 5))

        // The highlighter, and Undo and Redo.
        let second = words("Instead, the thing I maintain")
        tool("Highlighter")
        draw(second.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 4, dy: 12)), 200, 0)
        XCTAssert(app.buttons["Speak"].waitForExistence(timeout: 5))
        shot("pencil-04-highlighted")
        tool("Undo")
        XCTAssert(app.buttons["Speak"].waitForNonExistence(timeout: 5))
        tool("Redo")

        // The margin takes no lines: notes are for what was marked. The empty place is found from the
        // note above it, not from the screen: the keyboard may have moved the page.
        tool("Pen")
        let above = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Ask them for the whole text")).firstMatch
        draw(above.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 1)).withOffset(CGVector(dx: 0, dy: 45)), 60, 12)
        XCTAssertFalse(app.buttons["Speak"].waitForExistence(timeout: 2))

        // An open note is pulled larger by its corner, written in, and tidied by itself.
        let third = words("Instead, the thing I maintain")
        draw(third.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 4, dy: 24)), 120, 1)
        XCTAssert(app.buttons["Speak"].waitForExistence(timeout: 5))
        let paper = app.descendants(matching: .any)["Write here with the Pencil"].firstMatch
        let small = paper.frame
        let corner = app.descendants(matching: .any)["Size of the note"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6))
        corner.press(forDuration: 0.1, thenDragTo: corner.withOffset(CGVector(dx: -220, dy: 160)))
        XCTAssertGreaterThan(paper.frame.width, small.width + 150)
        XCTAssertGreaterThan(paper.frame.height, small.height + 100)
        let ink = paper.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2))
        draw(ink, 260, 14)
        shot("pencil-05-larger")
        app.buttons["Tidy"].tap()
        app.buttons["Strong"].firstMatch.tap()
        XCTAssert(app.buttons["Speak"].waitForNonExistence(timeout: 5))
        shot("pencil-05b-tidied")

        // The eraser takes the underline away, with its note.
        tool("Eraser")
        draw(top.withOffset(CGVector(dx: 30, dy: 2)), 12, 24)
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Since when?")).firstMatch.waitForNonExistence(timeout: 5))
        shot("pencil-06-erased")
        tool("Undo")
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Since when?")).firstMatch.waitForExistence(timeout: 5))
        sleep(3)

        // All of it is on the server: another start of the app has it, and Highlights lists it.
        app.terminate()
        app.launch()
        side("Highlights").tap()
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Since when?")).firstMatch.waitForExistence(timeout: 10))
        shot("pencil-07-highlights")
        app.buttons["Handwritten"].tap()
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Since when?")).firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["All"].tap()

    }

    /// The same everywhere else words are read: on a picture, in a digest and in an answer.
    func testPencilElsewhere() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "an iPad's part")
        pencil()

        // Two lines on a picture are one drawing, with one note.
        side("Stream").tap()
        // What a part before this one read is listed too.
        app.buttons["All"].firstMatch.tap()
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        // The oldest: on a small iPad it is under the edge of the screen, and not there until scrolled to.
        let oldest = row("Postgres 19")
        for _ in 0..<4 where !oldest.exists {
            let list = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.85))
            list.press(forDuration: 0.05, thenDragTo: list.withOffset(CGVector(dx: 0, dy: -300)))
        }
        oldest.tap()
        // The part before this one read with the lists put away, which is remembered.
        if app.buttons["Show the lists again"].waitForExistence(timeout: 3) { app.buttons["Show the lists again"].tap() }
        let picture = app.descendants(matching: .any)["Time by version"].firstMatch
        XCTAssert(picture.waitForExistence(timeout: 10))
        draw(picture.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3)), 90, 30)
        XCTAssert(app.buttons["Speak"].waitForExistence(timeout: 5))
        draw(picture.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.7)), 120, -10)
        app.buttons["Type"].tap()
        app.textViews["Note"].exists ? app.textViews["Note"].typeText("Slower here") : app.textFields["Note"].typeText("Slower here")
        app.buttons["Save note"].tap()
        shot("pencil-10-picture")
        app.buttons["Done"].firstMatch.tap()

        // A digest is marked in the same way.
        side("Digest").tap()
        let lead = words("Six new items")
        XCTAssert(lead.waitForExistence(timeout: 10))
        tool("Pen")
        draw(lead.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 4, dy: 24)), 110, 1)
        XCTAssert(app.buttons["Speak"].waitForExistence(timeout: 5))
        shot("pencil-08-digest")

        // An answer too, in its conversation.
        side("Ask").tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "What did I save about archives")).firstMatch.tap()
        XCTAssert(app.buttons["Pencil tools"].waitForExistence(timeout: 10))
        shot("pencil-08b-answer")

        // Over a list the Pencil scrolls and presses as a finger does.
        side("Stream").tap()
        // What a part before this one read is listed too.
        app.buttons["All"].firstMatch.tap()
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        draw(row("What finally got you").coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)), -160, 0)
        XCTAssert(app.buttons["Save"].firstMatch.waitForExistence(timeout: 5))
        shot("pencil-13-list")
        row("What finally got you").tap()
        side("Highlights").tap()
        XCTAssert(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Slower here")).firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        shot("pencil-11-highlights")
        side("Settings").tap()
        app.buttons["Pencil and notes"].tap()
        XCTAssert(app.switches["Draw with a finger"].waitForExistence(timeout: 5))
        // How much is tidied, for marks and for writing, which can be rewritten in a neat hand.
        app.buttons["Strong"].firstMatch.tap()
        app.buttons["Neat hand"].tap()
        XCTAssert(app.buttons["Neat hand"].isSelected)
        shot("pencil-09-settings")
        side("Highlights").tap()
        app.buttons["Handwritten"].firstMatch.tap()
        sleep(1)
        shot("pencil-12-neat")
        side("Settings").tap()
        app.buttons["Pencil and notes"].tap()
        app.buttons["Off"].firstMatch.tap()
        app.buttons.matching(identifier: "Off").element(boundBy: 1).tap()
    }

    /// A book read aloud: begun, slowed and hurried, followed, left for another page and found again.
    /// The voice is silent (`-munim.hum`): the real one is too big to fetch for a test.
    func test6Listen() {
        app.launchArguments.append("-munim.hum")
        app.launch()
        open()
        app.tabBars.buttons["Books"].tap()
        let go = app.buttons["Continue reading The Slow Clock"]
        XCTAssert(go.waitForExistence(timeout: 10))
        go.tap()
        XCTAssert(app.textViews.firstMatch.waitForExistence(timeout: 10))
        bars()
        app.buttons["Contents"].tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "The hall")).firstMatch.tap()
        XCTAssert(page("Chapter 1, paragraph 1.").waitForExistence(timeout: 10))
        sleep(2)
        bars()
        app.buttons["Read aloud"].tap()
        let pause = app.buttons["Pause"]
        XCTAssert(pause.waitForExistence(timeout: 10))
        let left = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "left in chapter")).firstMatch
        XCTAssert(left.waitForExistence(timeout: 10))
        sleep(4)
        shot("aloud-01-reading")

        // The player: faster, in another voice, and a sentence on.
        left.tap()
        XCTAssert(app.buttons["2×"].waitForExistence(timeout: 5))
        app.buttons["2×"].tap()
        app.buttons["George"].tap()
        app.buttons["On a sentence"].tap()
        XCTAssert(app.buttons["George"].isSelected)
        app.buttons["15 min"].tap()
        XCTAssert(app.staticTexts["15 min left"].waitForExistence(timeout: 5))
        shot("aloud-02-player")
        app.buttons["Done"].tap()
        XCTAssert(left.waitForExistence(timeout: 5))
        XCTAssertEqual(left.value as? String, "Speed, 2×")
        // A sentence is said again from the strip; with the bars up, Pause is still there.
        app.buttons["Back a sentence"].tap()
        bars()
        XCTAssert(pause.isHittable)
        shot("aloud-02b-bars")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssert(app.buttons["Contents"].waitForNonExistence(timeout: 5))

        // Another page is looked at; the voice goes on, and is found again.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.4)).tap()
        sleep(1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.4)).tap()
        let back = app.buttons["Back to the voice"]
        XCTAssert(back.waitForExistence(timeout: 5))
        shot("aloud-03-elsewhere")
        back.tap()
        XCTAssert(back.waitForNonExistence(timeout: 5))
        XCTAssert(page("Chapter 1, paragraph").waitForExistence(timeout: 5))

        // Or the voice is brought to the page looked at, wherever that is.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.4)).tap()
        sleep(1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.4)).tap()
        XCTAssert(app.buttons["Read from here"].waitForExistence(timeout: 5))
        shot("aloud-03b-from-here")
        app.buttons["Read from here"].tap()
        XCTAssert(back.waitForNonExistence(timeout: 5))
        XCTAssert(left.waitForExistence(timeout: 10))
        sleep(2)
        let there = page("Chapter 1, paragraph 1.")
        XCTAssertFalse(there.exists && there.isHittable, "it goes on from there, and does not turn back")
        // Back to the beginning, to be left alone.
        bars()
        app.buttons["Contents"].tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "The hall")).firstMatch.tap()
        sleep(2)
        app.buttons["Read from here"].tap()
        XCTAssert(left.waitForExistence(timeout: 10))

        // Left alone, the page turns by itself.
        let second = app.textViews.containing(NSPredicate(format: "value CONTAINS %@", "Chapter 1, paragraph 8.")).firstMatch
        for _ in 0..<60 where !(second.exists && second.isHittable) { sleep(1) }
        XCTAssert(second.isHittable, "the page turns with the voice")
        shot("aloud-04-turned")

        // Asked to, it stops at the end of the chapter, and goes on with the next when told.
        left.tap()
        app.buttons["End of chapter"].tap()
        let on = app.buttons["On a sentence"]
        for _ in 0..<150 where !app.buttons["Play"].exists { on.tap() }
        XCTAssert(app.buttons["Play"].waitForExistence(timeout: 30), "it stops by itself")
        XCTAssert(app.buttons["Off"].isSelected)
        shot("aloud-04b-asleep")
        app.buttons["Done"].tap()
        app.buttons["Play"].tap()
        XCTAssert(page("Chapter 2, paragraph 1.").waitForExistence(timeout: 20))
        XCTAssert(pause.waitForExistence(timeout: 5))
        pause.tap()
        XCTAssert(app.buttons["Play"].waitForExistence(timeout: 5))
        app.buttons["Play"].tap()
        XCTAssert(pause.waitForExistence(timeout: 5))
        left.tap()
        app.buttons["Stop reading aloud"].tap()
        XCTAssert(pause.waitForNonExistence(timeout: 5))
        shot("aloud-05-stopped")

        // Without the voices, what fetching them means is said first.
        app.terminate()
        app.launchArguments.removeAll { $0 == "-munim.hum" }
        app.launchArguments += ["-munim.novoice"]
        app.launch()
        app.tabBars.buttons["Books"].tap()
        XCTAssert(go.waitForExistence(timeout: 15))
        go.tap()
        bars()
        app.buttons["Read aloud"].tap()
        XCTAssert(app.buttons["Download the voices"].waitForExistence(timeout: 5))
        shot("aloud-06-offer")
        app.launchArguments.removeAll { $0 == "-munim.novoice" }
    }

    /// Read aloud on an iPad: both pages stay while the voice is on either, and turn after the second.
    func testPadListen() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "An iPad's.")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments.append("-munim.hum")
        app.launch()
        open()
        side("Books").tap()
        let go = app.buttons["Continue reading The Slow Clock"]
        XCTAssert(go.waitForExistence(timeout: 10))
        go.tap()
        bars()
        app.buttons["Contents"].tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "The hall")).firstMatch.tap()
        let first = page("Chapter 1, paragraph 1.")
        XCTAssert(first.waitForExistence(timeout: 10))
        sleep(2)
        bars()
        app.buttons["Read aloud"].tap()
        let left = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "left in chapter")).firstMatch
        XCTAssert(left.waitForExistence(timeout: 10))
        left.tap()
        XCTAssert(app.buttons["2×"].waitForExistence(timeout: 5))
        shot("pad-aloud-01-player")
        app.buttons["2×"].tap()
        app.buttons["Done"].tap()
        sleep(3)
        shot("pad-aloud-02-left")
        // On to near the end of the second page, a sentence at a time.
        left.tap()
        let on = app.buttons["On a sentence"]
        XCTAssert(on.waitForExistence(timeout: 5))
        for _ in 0..<34 { on.tap() }
        app.buttons["Done"].tap()
        sleep(2)
        XCTAssert(first.isHittable, "the first page stays while the second is read")
        shot("pad-aloud-03-right")
        for _ in 0..<90 where first.exists && first.isHittable { sleep(1) }
        XCTAssertFalse(first.exists && first.isHittable, "both turn after the second")
        shot("pad-aloud-04-turned")
        // Turned upright, the voice's page is still the one shown.
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        XCTAssertFalse(app.buttons["Back to the voice"].exists)
        shot("pad-aloud-05-upright")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments.removeAll { $0 == "-munim.hum" }
    }

    /// An article read aloud, and what goes on being read while the owner is elsewhere: the small
    /// player over the tabs, back to where the voice is, and what was heard in Your reading.
    func test6ListenOn() {
        app.launchArguments.append("-munim.hum")
        app.launch()
        open()
        app.tabBars.buttons["Stream"].tap()
        app.buttons["All"].tap()
        XCTAssert(row("How to do great work").waitForExistence(timeout: 10))
        row("How to do great work").tap()
        let read = app.buttons["Read aloud"]
        XCTAssert(read.waitForExistence(timeout: 10))
        shot("on-01-article")
        read.tap()
        let left = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "left in article")).firstMatch
        XCTAssert(left.waitForExistence(timeout: 10))
        sleep(5)
        // It was left half way down, and is read from there, not from its title.
        XCTAssert(words("Part 25. ").isHittable && !words("The first step is to decide").isHittable)
        shot("on-02-reading")
        left.tap()
        XCTAssert(app.buttons["End of article"].waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()

        // Elsewhere, the small player is over the tabs, and leads back.
        app.navigationBars.buttons.firstMatch.tap()
        let small = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Read aloud: How to do great work")).firstMatch
        XCTAssert(small.waitForExistence(timeout: 5))
        shot("on-03-small")
        app.tabBars.buttons["Library"].tap()
        XCTAssert(small.waitForExistence(timeout: 5))
        app.buttons["Pause"].firstMatch.tap()
        XCTAssert(app.buttons["Play"].firstMatch.waitForExistence(timeout: 5))
        small.tap()
        XCTAssert(left.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "No connection")).firstMatch.exists)
        shot("on-04-back")
        app.navigationBars.buttons.firstMatch.tap()

        // Another thing read aloud takes its place.
        app.tabBars.buttons["Books"].tap()
        let go = app.buttons["Continue reading The Slow Clock"]
        XCTAssert(go.waitForExistence(timeout: 10))
        go.tap()
        XCTAssert(app.textViews.firstMatch.waitForExistence(timeout: 10))
        bars()
        app.buttons["Read aloud"].tap()
        let chapter = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "left in chapter")).firstMatch
        XCTAssert(chapter.waitForExistence(timeout: 10))
        chapter.tap()
        app.buttons["1.5×"].tap()
        app.buttons["Done"].firstMatch.tap()
        sleep(20)
        bars()
        app.buttons["Close the book"].tap()
        let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Read aloud: The Slow Clock")).firstMatch
        XCTAssert(book.waitForExistence(timeout: 5))
        XCTAssertFalse(small.exists)
        shot("on-05-book-closed")
        sleep(6)
        book.tap()
        XCTAssert(chapter.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Back to the voice"].exists)
        shot("on-06-book-again")
        bars()
        app.buttons["Close the book"].tap()
        XCTAssert(book.waitForExistence(timeout: 5))
        // Stop is there only once it is paused, away from the thumb that pauses.
        XCTAssertFalse(app.buttons["Stop reading aloud"].exists)
        app.buttons["Pause"].firstMatch.tap()
        XCTAssert(app.buttons["Stop reading aloud"].waitForExistence(timeout: 5))
        shot("on-06b-paused")
        app.buttons["Stop reading aloud"].tap()
        XCTAssert(book.waitForNonExistence(timeout: 5))
        sleep(1)
        app.tabBars.buttons["Today"].tap()
        app.tabBars.buttons["Books"].tap()
        for _ in 0..<3 where !app.staticTexts["Time listened"].isHittable { app.swipeUp(velocity: .slow) }
        XCTAssert(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Time listened")).firstMatch.waitForExistence(timeout: 10))
        shot("on-07-figures")
        // From its figures the book is one tap away, open where it was left.
        let its = app.buttons["Open The Slow Clock"]
        for _ in 0..<3 where !its.isHittable { app.swipeDown(velocity: .slow) }
        its.tap()
        XCTAssert(app.textViews.firstMatch.waitForExistence(timeout: 10))
        bars()
        app.buttons["Close the book"].tap()
        XCTAssert(its.waitForExistence(timeout: 10))
    }

    /// A book on an iPad: the shelf from the sidebar, two pages side by side, and one upright.
    func testPadBooks() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "An iPad's.")
        XCUIDevice.shared.orientation = .landscapeLeft
        open()
        shot("pad-books-01-today")
        side("Books").tap()
        let go = app.buttons["Continue reading The Slow Clock"]
        XCTAssert(go.waitForExistence(timeout: 10))
        shot("pad-books-02-shelf")
        go.tap()
        XCTAssert(page("Chapter 1, paragraph 1.").waitForExistence(timeout: 10))
        // Two pages, of which each says only what is on it.
        let pages = app.textViews.containing(NSPredicate(format: "value CONTAINS %@", "Chapter 1, paragraph"))
        XCTAssertEqual(pages.allElementsBoundByIndex.filter { $0.isHittable }.count, 2)
        shot("pad-books-03-spread")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        sleep(1)
        XCTAssert(app.textViews.containing(NSPredicate(format: "value CONTAINS %@ AND NOT value CONTAINS %@", "Chapter 1, paragraph 1", "Chapter 1, paragraph 1.")).firstMatch.isHittable, "turned")
        XCTAssertGreaterThan(pages.firstMatch.frame.height, app.frame.height * 0.75, "the page has the whole height")
        shot("pad-books-04-turned")
        for across in [0.2, 0.75] {
            app.coordinate(withNormalizedOffset: CGVector(dx: across, dy: 0.35)).press(forDuration: 1.2)
            XCTAssert(app.menuItems["Highlight"].waitForExistence(timeout: 5), "words can be chosen on both pages")
            app.coordinate(withNormalizedOffset: CGVector(dx: across, dy: 0.7)).tap()
            sleep(1)
        }
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        XCTAssertEqual(pages.allElementsBoundByIndex.filter { $0.isHittable }.count, 1)
        shot("pad-books-05-upright")
        bars()
        app.buttons["Highlights"].firstMatch.tap()
        sleep(1)
        shot("pad-books-06-panel")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Close the book"].tap()
        XCTAssert(go.waitForExistence(timeout: 10))
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    /// The iPad's own shell: the sidebar, a list with the item beside it, and both ways up. Run
    /// on an iPad simulator (`MUNIM_SIMULATOR`); on an iPhone there is nothing of it to try.
    func testPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "an iPad's part")
        XCUIDevice.shared.orientation = .landscapeLeft
        if !signedIn() { shot("pad-00-sign-in") }
        open()
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssert(app.staticTexts["This morning's digest"].waitForExistence(timeout: 10))
        shot("pad-01-today")

        // The Stream, and an item beside it: the list stays, with its other rows to press.
        side("Stream").tap()
        XCTAssert(app.staticTexts["Choose something to read."].waitForExistence(timeout: 5))
        XCTAssert(row("A year of running").waitForExistence(timeout: 10))
        row("A year of running").tap()
        // How it was read last is remembered, also from a run before this one.
        if app.buttons["Show the lists again"].waitForExistence(timeout: 3) { app.buttons["Show the lists again"].tap() }
        XCTAssert(app.buttons["Fill the window"].waitForExistence(timeout: 10))
        XCTAssert(row("What finally got you").isHittable)
        XCTAssertFalse(app.buttons["Back"].exists)
        shot("pad-02-stream")
        XCTAssertGreaterThan(app.buttons["Pencil tools"].frame.maxY, app.frame.maxY - 90, "no place is kept for a keyboard that is gone")
        app.buttons["Next"].tap()
        XCTAssert(app.buttons["Previous"].isEnabled)
        app.buttons["Previous"].tap()

        // Filling the window, and the lists again.
        app.buttons["Fill the window"].tap()
        XCTAssertFalse(side("Stream").exists)
        shot("pad-03-filled")
        app.buttons["Text"].tap()
        XCTAssert(app.buttons["Serif"].waitForExistence(timeout: 5))
        shot("pad-04-text")
        app.buttons["Done"].tap()
        app.buttons["Show the lists again"].tap()
        XCTAssert(side("Stream").waitForExistence(timeout: 5))

        // What is asked about an item opens over it, and leads back to it.
        app.buttons["Ask about this"].tap()
        XCTAssert(app.buttons["send-question"].waitForExistence(timeout: 5))
        shot("pad-05-ask-about")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.buttons["Fill the window"].waitForExistence(timeout: 5))

        // A model's reason for a mark, over the text it is about.
        row("Postgres 19").tap()
        let claim = app.buttons["Low quality: A sweeping claim with no example."]
        XCTAssert(app.staticTexts["Read the replies"].waitForExistence(timeout: 10))
        if !claim.exists || !claim.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.8)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.4))) }
        XCTAssert(claim.waitForExistence(timeout: 10))
        claim.tap()
        XCTAssert(app.staticTexts["A sweeping claim with no example."].waitForExistence(timeout: 5))
        shot("pad-05b-reason")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.12)).tap()
        app.buttons["Fact check: Contradicted"].tap()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Measurements by several people")).firstMatch.waitForExistence(timeout: 5))
        shot("pad-05c-fact")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.12)).tap()
        row("A year of running").tap()
        XCTAssert(words("Twelve months ago").waitForExistence(timeout: 10))

        // Upright: the open item keeps the window, Back leads to its list, and the sidebar is on a button.
        XCUIDevice.shared.orientation = .portrait
        XCTAssert(app.buttons["Back"].waitForExistence(timeout: 5))
        XCTAssertFalse(side("Stream").exists)
        shot("pad-06-upright-item")
        app.buttons["Back"].tap()
        XCTAssert(app.buttons["Menu"].waitForExistence(timeout: 5))
        shot("pad-07-upright-list")
        app.buttons["Menu"].tap()
        XCTAssert(side("Read later").waitForExistence(timeout: 5))
        shot("pad-08-upright-menu")
        side("Today").tap()
        XCTAssert(app.staticTexts["This morning's digest"].waitForExistence(timeout: 10))
        XCTAssertFalse(side("Read later").exists)
        shot("pad-09-upright-today")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssert(side("Stream").waitForExistence(timeout: 5))

        // Searching from the sidebar, and back to where the owner was once it is cleared.
        app.textFields["Search"].tap()
        app.textFields["Search"].typeText("optional")
        XCTAssert(row("What finally got you").waitForExistence(timeout: 10))
        shot("pad-10-search")
        app.buttons["Clear"].tap()
        XCTAssert(app.staticTexts["This morning's digest"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.exists && app.keyboards.firstMatch.isHittable)

        // An item opened from a screen that is not a list has the room, and a Back.
        // It is too thin in the sitting for its title: the first tap opens it up, the second opens it.
        let thin = app.buttons.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "How to do great work", "min left")).firstMatch
        let narrow = thin.frame.width
        thin.tap()
        sleep(1)
        XCTAssertFalse(app.buttons["Back"].exists)
        XCTAssertGreaterThan(thin.frame.width, narrow * 2)
        shot("pad-10b-widened")
        thin.tap()
        XCTAssert(app.buttons["Back"].waitForExistence(timeout: 10))
        shot("pad-11-from-today")
        app.buttons["Back"].tap()

        for (n, name) in ["Read later", "Saved", "Highlights", "Digest", "Watches", "Ask", "Settings"].enumerated() {
            side(name).tap()
            XCTAssert(app.staticTexts[name].waitForExistence(timeout: 5))
            sleep(1)
            shot("pad-\(12 + n)-\(name.lowercased().replacingOccurrences(of: " ", with: "-"))")
        }
        // Settings lists its pages beside the one that is open.
        app.buttons["Signed in on"].tap()
        XCTAssert(app.staticTexts["Munim app on iPad"].waitForExistence(timeout: 10))
        app.buttons["Appearance"].tap()
        shot("pad-18b-appearance")
        side("Discover").tap()
        XCTAssert(row("How did people keep time").waitForExistence(timeout: 10))
        shot("pad-18c-discover")
        row("How did people keep time").tap()
        XCTAssert(app.staticTexts["Start here"].waitForExistence(timeout: 10))
        shot("pad-18d-found")
        side("Settings").tap()
        app.buttons["Appearance"].tap()
        app.buttons["Light"].tap()
        // It stays as it was left, by a run before this one too.
        if !side("RSS feeds").exists { side("Sources").tap() }
        side("RSS feeds").tap()
        XCTAssert(app.staticTexts["RSS feeds"].waitForExistence(timeout: 5))
        shot("pad-19-feeds")
        side("Stream").tap()
        row("What finally got you").tap()
        XCTAssert(app.buttons["Fold reply by tin_orchard"].waitForExistence(timeout: 10))
        shot("pad-20-light")
        XCTAssertGreaterThan(app.buttons["Pencil tools"].frame.maxY, app.frame.maxY - 90, "no place is kept for a keyboard that is gone")
        side("Settings").tap()
        app.buttons["Appearance"].tap()
        app.buttons["Dark"].tap()
    }

    /// A row of the iPad's sidebar, which may end in a count.
    private func side(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", "\(name)(, [0-9]+)?")).firstMatch
    }

    /// A Munim nobody has set up: the first person to open it chooses its passphrase. It needs a
    /// test server that was started and not seeded, so it runs only when asked for: set
    /// `TEST_RUNNER_MUNIM_FRESH=1` and run this test alone.
    func testSettingUpAFreshMunim() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MUNIM_FRESH"] == "1", "needs a server with no owner")
        XCTAssert(app.staticTexts["Set up Munim"].waitForExistence(timeout: 10))
        shot("00-set-up")
        app.secureTextFields["Passphrase"].tap()
        app.secureTextFields["Passphrase"].typeText("short")
        app.secureTextFields["Repeat passphrase"].tap()
        app.secureTextFields["Repeat passphrase"].typeText("short")
        app.buttons["Set up Munim"].tap()
        // The server says why a passphrase will not do, and nothing is set up.
        XCTAssert(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "12 characters")).element(boundBy: 1).waitForExistence(timeout: 10))
        for field in ["Passphrase", "Repeat passphrase"] {
            app.secureTextFields[field].tap()
            app.secureTextFields[field].typeText("four unrelated words")
        }
        app.buttons["Set up Munim"].tap()
        XCTAssert(app.staticTexts["Today"].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Nothing here yet")).firstMatch.waitForExistence(timeout: 10))
        shot("00-fresh-today")
    }
}
