import XCTest

final class ChecklistUITests: XCTestCase {
    private func selectTab(_ name: String, in app: XCUIApplication) {
        let done = app.navigationBars["Settings"].buttons["Done"]
        if done.exists { done.tap() }
        let tab = app.tabBars.buttons[name]
        XCTAssertTrue(tab.waitForExistence(timeout: 15)); tab.tap()
    }

    private func openSettings(_ app: XCUIApplication) {
        if app.navigationBars["Settings"].exists { return }
        selectTab("Today", in: app)
        let gear = app.buttons["Settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5)); gear.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    func testPopulatedTodayRemainsResponsive() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--keep-capture-open", "--today-load-fixture"]
        app.launch()
        let task = app.buttons["Complete Today regression task"]
        XCTAssertTrue(task.waitForExistence(timeout: 30))
        task.tap()
        // Layout must settle and permit navigation even with all three routine groups and history.
        selectTab("Notes", in: app)
        selectTab("Today", in: app)
        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap(); input.typeText("Still responsive\n")
        XCTAssertTrue(app.buttons["Complete Still responsive"].waitForExistence(timeout: 10))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Populated Today remains responsive"; shot.lifetime = .keepAlways; add(shot)
    }

    func testTodaySortMenuGroupsTasks() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--keep-capture-open"]
        app.launch()
        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap()
        for title in ["Gym at 6pm", "Call Mom @phone", "Water plants", "Reply to emails @work", "Christmas shopping"] {
            input.typeText(title + "\n")
        }
        XCTAssertTrue(app.buttons["Complete Christmas shopping"].waitForExistence(timeout: 10))
        input.typeText("\n")
        let sort = app.buttons["today-sort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 5))
        // The choice is kept between launches; start from the default.
        if sort.value as? String != "By time" {
            sort.tap()
            let time = app.buttons["By time"]
            XCTAssertTrue(time.waitForExistence(timeout: 5)); time.tap()
        }
        XCTAssertEqual(sort.value as? String, "By time")
        let byTime = XCTAttachment(screenshot: app.screenshot())
        byTime.name = "Today sorted by time (default)"; byTime.lifetime = .keepAlways; add(byTime)
        sort.tap()
        let rule = app.buttons["By @rule"]
        XCTAssertTrue(rule.waitForExistence(timeout: 5))
        let menu = XCTAttachment(screenshot: app.screenshot())
        menu.name = "Today sort menu"; menu.lifetime = .keepAlways; add(menu)
        rule.tap()
        XCTAssertTrue(app.staticTexts["@phone"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No @tag"].exists)
        let grouped = XCTAttachment(screenshot: app.screenshot())
        grouped.name = "Today sorted by @rule"; grouped.lifetime = .keepAlways; add(grouped)
    }

    /// Touch and hold a task, Move to Category → New Category…, name it; the category is a dropdown whose ring shows progress.
    func testHoldToAddTasksToACategoryDropdown() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--keep-capture-open"]
        app.launch()
        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap()
        for title in ["Wrap gifts", "Write cards", "Water plants"] { input.typeText(title + "\n") }
        XCTAssertTrue(app.buttons["Complete Water plants"].waitForExistence(timeout: 10))
        app.buttons["Dismiss keyboard"].tap()

        app.buttons["Wrap gifts"].press(forDuration: 1.2)
        let addMenu = app.buttons["Move to Category"]
        XCTAssertTrue(addMenu.waitForExistence(timeout: 5)); addMenu.tap()
        let new = app.buttons["New Category…"]
        XCTAssertTrue(new.waitForExistence(timeout: 5)); new.tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.typeText("Christmas")
        let naming = XCTAttachment(screenshot: app.screenshot())
        naming.name = "Naming a new category"; naming.lifetime = .keepAlways; add(naming)
        app.alerts.buttons["Add"].tap()

        // Then it offers the other open tasks: tick Write cards to move it in too.
        XCTAssertTrue(app.navigationBars["Add to Christmas"].waitForExistence(timeout: 5))
        let cards = app.cells.containing(NSPredicate(format: "label BEGINSWITH 'Write cards'")).firstMatch
        XCTAssertTrue(cards.waitForExistence(timeout: 5))
        let addChosen = app.buttons["category-fill-add"]
        // The sheet may still be sliding up; a tap then is dropped, so tap until the choice shows.
        for _ in 0..<3 where addChosen.label != "Add 1" {
            cards.tap()
            _ = app.buttons["Add 1"].waitForExistence(timeout: 2)
        }
        let afterTap = XCTAttachment(screenshot: app.screenshot()); afterTap.name = "Picking more tasks for the category"; afterTap.lifetime = .keepAlways; add(afterTap)
        XCTAssertEqual(addChosen.label, "Add 1")
        let fill = XCTAttachment(screenshot: app.screenshot())
        fill.name = "Add more tasks to the category"; fill.lifetime = .keepAlways; add(fill)
        addChosen.tap()
        XCTAssertTrue(addChosen.waitForNonExistence(timeout: 5))

        let group = app.buttons["category-group"]
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        XCTAssertEqual(group.label, "Christmas")
        XCTAssertTrue(app.buttons["Complete Wrap gifts"].waitForNonExistence(timeout: 5))

        XCTAssertTrue(app.buttons["Complete Write cards"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(group.value as? String, "0 of 2 done, collapsed")
        let collapsed = XCTAttachment(screenshot: app.screenshot())
        collapsed.name = "Category dropdown, closed"; collapsed.lifetime = .keepAlways; add(collapsed)

        group.tap()
        let wrap = app.buttons["Complete Wrap gifts"]
        XCTAssertTrue(wrap.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Complete Write cards"].exists)
        wrap.tap()
        let progressed = NSPredicate(format: "value == %@", "1 of 2 done, expanded")
        expectation(for: progressed, evaluatedWith: group); waitForExpectations(timeout: 10)
        let open = XCTAttachment(screenshot: app.screenshot())
        open.name = "Category dropdown, open, 1 of 2 done"; open.lifetime = .keepAlways; add(open)

        selectTab("Tasks", in: app)
        XCTAssertTrue(app.buttons["category-group"].waitForExistence(timeout: 5))
        let tasks = XCTAttachment(screenshot: app.screenshot())
        tasks.name = "Category dropdown on Tasks"; tasks.lifetime = .keepAlways; add(tasks)
    }

    /// Things the December 2026 audit found: a category's typed name lost on Done, a double-tapped Save adding a
    /// habit twice, no way to edit what was just added, and the task's day hidden in its editor.
    func testEditsAreKeptAndTheLastTaskCanBeEdited() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing"]; app.launch()
        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap(); input.typeText("Pay rent tomorrow 9am\n")
        let edit = app.buttons["edit-last-added"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        let bar = XCTAttachment(screenshot: app.screenshot()); bar.name = "Edit in the bar"; bar.lifetime = .keepAlways; add(bar)
        edit.tap()
        XCTAssertTrue(app.navigationBars["Edit Task"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 1.5), "An existing task opens without the keyboard over it")
        let day = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Date & Time' AND (label CONTAINS '9:00' OR value CONTAINS '9:00')")).firstMatch
        for _ in 0..<4 where !day.exists { app.swipeUp() }
        XCTAssertTrue(day.waitForExistence(timeout: 5), "The planned day shows without opening the row")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Editor with its day"; shot.lifetime = .keepAlways; add(shot)
        app.navigationBars.buttons["Cancel"].tap()

        // A new category, then a new name for it, each kept by Done alone.
        selectTab("Tasks", in: app)
        let categories = app.buttons["Categories"]
        XCTAssertTrue(categories.waitForExistence(timeout: 5)); categories.tap()
        let name = app.textFields["new-list-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5)); name.tap(); name.typeText("Garden")
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Garden"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Add to Garden"].exists)
        categories.tap()
        let row = app.textFields.matching(NSPredicate(format: "value == 'Garden'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.tap(); row.typeText(" shed")
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        let renamed = app.buttons.matching(NSPredicate(format: "identifier == 'category-group' AND label CONTAINS 'shed'")).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))
    }
    func testCategoryPlusAddsTasksAndReturnClosesQuickAdd() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing"]; app.launch()
        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap(); input.typeText("Pack bags\n")
        // By default Return adds the task and puts the keyboard away.
        XCTAssertTrue(app.buttons["Complete Pack bags"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))

        app.buttons["Pack bags"].press(forDuration: 1.2)
        let addMenu = app.buttons["Move to Category"]
        XCTAssertTrue(addMenu.waitForExistence(timeout: 5)); addMenu.tap()
        let new = app.buttons["New Category…"]
        XCTAssertTrue(new.waitForExistence(timeout: 5)); new.tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5)); name.typeText("Trip")
        app.alerts.buttons["Add"].tap()
        let group = app.buttons["category-group"]
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        XCTAssertEqual(group.value as? String, "0 of 1 done, collapsed")

        // + opens the category with a field ready to type; Return files the task in it.
        let plus = app.buttons["Add to Trip"]
        XCTAssertTrue(plus.exists); plus.tap()
        let field = app.textFields["category-add-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Book hotel\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Complete Book hotel"].waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "value == %@", "0 of 2 done, expanded"), evaluatedWith: group); waitForExpectations(timeout: 10)

        // A day in the text still counts: tomorrow's task goes in the category, not on Today, and says so.
        plus.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Print tickets tomorrow\n")
        XCTAssertTrue(app.descendants(matching: .any)["category-add-receipt"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Complete Print tickets"].exists)
        XCTAssertEqual(group.value as? String, "0 of 2 done, expanded")
        let added = XCTAttachment(screenshot: app.screenshot())
        added.name = "Added to a category with +"; added.lifetime = .keepAlways; add(added)

        selectTab("Tasks", in: app)
        let onTasks = app.buttons["category-group"]
        XCTAssertTrue(onTasks.waitForExistence(timeout: 5))
        XCTAssertTrue((onTasks.value as? String ?? "").hasPrefix("0 of 3 done"), onTasks.value as? String ?? "")
        XCTAssertTrue(app.buttons["Complete Print tickets"].waitForExistence(timeout: 5))

        // Holding the header finishes the whole category, which then leaves the page; Undo brings it back.
        onTasks.press(forDuration: 1.2)
        let all = app.buttons["Complete All 3"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        let menu = XCTAttachment(screenshot: app.screenshot())
        menu.name = "Complete all in a category"; menu.lifetime = .keepAlways; add(menu)
        all.tap()
        XCTAssertTrue(onTasks.waitForNonExistence(timeout: 5))
        app.buttons["Undo"].tap()
        XCTAssertTrue(onTasks.waitForExistence(timeout: 5))
        XCTAssertTrue((onTasks.value as? String ?? "").hasPrefix("0 of 3 done"), onTasks.value as? String ?? "")

        // Turned off in Settings, Return keeps the box open for the next item.
        openSettings(app)
        let setting = app.switches["return-closes-capture"]
        for _ in 0..<6 where !(setting.exists && setting.isHittable) { app.swipeUp() }
        XCTAssertTrue(setting.waitForExistence(timeout: 5))
        XCTAssertEqual(setting.value as? String, "1")
        setting.switches.firstMatch.tap()
        if setting.value as? String != "0" { setting.tap() }
        XCTAssertEqual(setting.value as? String, "0")
        selectTab("Today", in: app)
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap(); input.typeText("Water plants\n")
        XCTAssertTrue(app.buttons["Complete Water plants"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.exists)
    }

    func testVoiceCaptureTurnsSpeechIntoTasks() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // The words play as if heard; the screen is the real one.
        app.launchArguments = ["--ui-testing", "--keep-capture-open", "-voiceTranscript",
                               "Um I need to do laundry tonight then call the dentist tomorrow at 9 am"]
        app.launch()
        let mic = app.buttons["voice-capture"]
        XCTAssertTrue(mic.waitForExistence(timeout: 15)); mic.tap()
        XCTAssertTrue(app.staticTexts["Listening…"].waitForExistence(timeout: 5))
        let cards = app.descendants(matching: .any).matching(identifier: "voice-card")
        let two = NSPredicate(format: "count == 2")
        expectation(for: two, evaluatedWith: cards); waitForExpectations(timeout: 10)
        XCTAssertTrue(cards.element(boundBy: 0).label.contains("Do laundry"), cards.element(boundBy: 0).label)
        XCTAssertTrue(cards.element(boundBy: 1).label.contains("Call the dentist"), cards.element(boundBy: 1).label)
        XCTAssertTrue(cards.element(boundBy: 1).label.contains("Tomorrow"), cards.element(boundBy: 1).label)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Voice capture"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["voice-pause"].tap()
        XCTAssertTrue(app.staticTexts["Paused"].waitForExistence(timeout: 5))
        app.buttons["voice-done"].tap()
        XCTAssertTrue(app.buttons["Complete Do laundry"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["voice-done"].exists)
        selectTab("Tasks", in: app)
        XCTAssertTrue(app.staticTexts["Call the dentist"].waitForExistence(timeout: 5))
        let tasks = XCTAttachment(screenshot: app.screenshot()); tasks.name = "Tasks list"; tasks.lifetime = .keepAlways; add(tasks)
    }

    func testDoOnCanMoveTaskToSomeday() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--keep-capture-open"]
        app.launch()
        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap(); input.typeText("Renew passport\n")
        let row = app.buttons["Complete Renew passport"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.buttons["Dismiss keyboard"].tap()
        app.buttons["Renew passport"].press(forDuration: 1.2)
        let doOn = app.buttons["Do on…"]
        XCTAssertTrue(doOn.waitForExistence(timeout: 5)); doOn.tap()
        let someday = app.buttons["Someday"]
        XCTAssertTrue(someday.waitForExistence(timeout: 5)); someday.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        selectTab("Tasks", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }

    func testSuggestedStartAndFinishForLaundry() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap(); input.typeText("Laundry\n")
        let options = app.buttons["Progress options for Laundry"]
        XCTAssertTrue(options.waitForExistence(timeout: 5)); options.tap()
        let suggestion = app.buttons["Track start & finish"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5)); suggestion.tap()
        let start = app.buttons["Start Laundry"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertEqual(start.frame.midY, app.buttons["Laundry"].frame.midY, accuracy: 2)
        let height = app.buttons["Laundry"].frame.height
        start.tap()
        let finish = app.buttons["Finish Laundry"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        // The tick reports progress; the row keeps its title.
        XCTAssertEqual(finish.value as? String, "In progress")
        XCTAssertEqual(finish.frame.midY, app.buttons["Laundry"].frame.midY, accuracy: 2)
        XCTAssertEqual(app.buttons["Laundry"].frame.height, height, accuracy: 2)
        // Starting suggests a timer once (a menu of lengths); it can be declined.
        let timerSuggestion = app.buttons["Start a timer: Laundry"]
        XCTAssertTrue(timerSuggestion.waitForExistence(timeout: 5))
        app.buttons["Not now"].tap()
        XCTAssertTrue(timerSuggestion.waitForNonExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Orbit inline task progress"; screenshot.lifetime = .keepAlways; add(screenshot)
        finish.tap()
        let completed = app.buttons["Completed (1)"]; reveal(completed, in: app)
        XCTAssertTrue(completed.waitForExistence(timeout: 5))
    }

    func testBottomCaptureStaysReachableAndKeepsDraftWhenKeyboardCloses() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        XCTAssertGreaterThanOrEqual(input.frame.height, 44)
        XCTAssertGreaterThan(input.frame.minY, app.frame.height * 0.6)
        XCTAssertLessThanOrEqual(input.frame.maxY, app.tabBars.firstMatch.frame.minY)
        let idle = XCTAttachment(screenshot: app.screenshot())
        idle.name = "Today bottom capture"; idle.lifetime = .keepAlways; add(idle)
        input.tap(); input.typeText("Pay bill\n")
        XCTAssertTrue(app.buttons["Complete Pay bill"].waitForExistence(timeout: 5))
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(input.frame.maxY, keyboard.frame.minY + 2)
        input.typeText("Call mum")
        // The preview chip is opaque and belongs to the keyboard.
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "quick-add-preview").firstMatch.waitForExistence(timeout: 5))
        let typing = XCTAttachment(screenshot: app.screenshot())
        typing.name = "Today capture above keyboard"; typing.lifetime = .keepAlways; add(typing)
        app.buttons["Dismiss keyboard"].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "quick-add-preview").firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "Call mum")
        selectTab("Notes", in: app); selectTab("Today", in: app)
        XCTAssertEqual(input.value as? String, "Call mum")
        app.buttons["Add a task"].tap()
        XCTAssertTrue(app.buttons["Complete Call mum"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "Complete Call mum").count, 1)
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        app.buttons["Dismiss keyboard"].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        holdToDelete(app.buttons["Call mum"], in: app)
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        XCTAssertTrue(app.buttons["Complete Call mum"].waitForExistence(timeout: 5))
        holdToDelete(app.buttons["Call mum"], in: app)
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        input.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let gap = input.frame.minY - undo.frame.maxY
        XCTAssertGreaterThanOrEqual(gap, -2)
        XCTAssertLessThan(gap, 50, "Undo should sit close above the capture bar")
        undo.swipeLeft()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 3))
        let longText = "These words should remain stable while typing a longer task that wraps across several lines and changes the capture preview into a note without replacing any of the characters already entered."
        input.typeText(longText)
        XCTAssertEqual(input.value as? String, longText)
        input.typeText(" More text")
        XCTAssertEqual(input.value as? String, longText + " More text")
        input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10))
        XCTAssertEqual(input.value as? String, longText)
        app.buttons["Dismiss keyboard"].tap()
        app.swipeDown()
        // Fresh test data starts today, and Recent progress starts on someone's first day: today's ring is there.
        let pieces = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        let key = String(format: "%04d-%02d-%02d", pieces.year!, pieces.month!, pieces.day!)
        let progress = app.descendants(matching: .any).matching(identifier: "progress-day-" + key).firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "progress-day-")).count, 0)
        // Tapping the rings opens habit history, like the heading; coming back leaves Today on the current date.
        progress.tap()
        XCTAssertTrue(app.staticTexts["Your week and the last 12 weeks. Open a habit for its check-ins."].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertFalse(app.buttons["Back to Today"].exists)
        XCTAssertTrue(app.buttons["Complete Pay bill"].waitForExistence(timeout: 5), "Tapping recent progress must leave Today on the current date")
        selectTab("Notes", in: app); selectTab("Today", in: app)
        XCTAssertFalse(app.buttons["Back to Today"].exists)
    }

    func testInlineCaptureAddsMultipleItemsWithoutASheet() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap(); input.typeText("Buy coffee\n")
        XCTAssertTrue(app.buttons["Complete Buy coffee"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars.buttons["Save"].exists)
        input.typeText("Walk every day\n")
        XCTAssertTrue(app.buttons["Log Walk"].waitForExistence(timeout: 5))
        // Return on an empty field means "done": it closes the keyboard without adding anything.
        input.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "Complete Buy coffee").count, 1)
        XCTAssertTrue(app.buttons["Speak tasks"].exists)
    }

    func testLongCaptureBecomesANote() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        let short = input.frame.height
        input.tap()
        input.typeText("Garden ideas. Plant tomatoes along the south fence, move the herbs closer to the kitchen door so they get used more often, and build a frame for the beans before the weekend")
        // The bar unfolds into a note card in place: a title above, the text as its body, and Save.
        let save = app.buttons["save-capture-note"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "capture-note-title").firstMatch.exists)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard stays up as the card unfolds")
        XCTAssertGreaterThan(input.frame.height, short + 10)
        let typing = XCTAttachment(screenshot: app.screenshot())
        typing.name = "Long capture grows into a note"; typing.lifetime = .keepAlways; add(typing)
        // Return is now a new line; Save adds the note.
        input.typeText("\nBeans by the shed")
        XCTAssertTrue((input.value as? String ?? "").contains("\nBeans by the shed"))
        save.tap()
        XCTAssertEqual(input.value as? String, "")
        XCTAssertFalse(app.buttons["Complete Garden ideas"].waitForExistence(timeout: 2))
        app.buttons["Dismiss keyboard"].tap()
        selectTab("Notes", in: app)
        let note = app.buttons.matching(identifier: "note-row").firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5), app.debugDescription)
        note.tap()
        XCTAssertTrue(app.textViews["note-body"].waitForExistence(timeout: 5) || app.textFields["note-body"].waitForExistence(timeout: 2))
        let page = XCTAttachment(screenshot: app.screenshot())
        page.name = "Note page"; page.lifetime = .keepAlways; add(page)
    }

    func testMenuConversionAndSwipeDelete() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--keep-capture-open"]
        app.launch()
        let addButton = app.buttons["Task options"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 15))
        addButton.tap()
        let field = app.descendants(matching: .any).matching(identifier: "task-title-input").firstMatch
        // The first launch on a cold simulator can swallow the first tap; try once more.
        if !field.waitForExistence(timeout: 5) { addButton.tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap(); field.typeText("Read a few pages")
        app.navigationBars.buttons["Save"].tap()
        let row = app.descendants(matching: .any).matching(identifier: "checklist-title").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        // The hold menu is short: conversions sit under More.
        row.press(forDuration: 1.2)
        let more = app.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 5)); more.tap()
        let makeHabit = app.buttons["Make It a Habit"]
        XCTAssertTrue(makeHabit.waitForExistence(timeout: 5)); makeHabit.tap()
        XCTAssertTrue(app.buttons["Log Read a few pages"].waitForExistence(timeout: 5))
        app.buttons["Read a few pages"].press(forDuration: 1.2)
        let makeTask = app.buttons["Make It a Task"]
        XCTAssertTrue(makeTask.waitForExistence(timeout: 5)); makeTask.tap()
        XCTAssertTrue(app.buttons["Complete Read a few pages"].waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Orbit Today checklist"; screenshot.lifetime = .keepAlways; add(screenshot)
        // A swipe right opens the editor.
        dragSideways(row, by: 120)
        XCTAssertTrue(app.navigationBars.buttons["Cancel"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["Cancel"].tap()
        // A short swipe left reveals Delete.
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        dragSideways(row, by: -110)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5)); delete.tap()
        // Wait for disappearance directly. Negating waitForExistence times out and
        // collects diagnostics, which can consume the eight-second Undo window.
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 2)); undo.tap()
        XCTAssertTrue(app.buttons["Complete Read a few pages"].waitForExistence(timeout: 5))
        // A swipe all the way left deletes in one motion, and Undo brings it back.
        dragSideways(row, by: -320)
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        XCTAssertTrue(undo.waitForExistence(timeout: 2)); undo.tap()
        XCTAssertTrue(app.buttons["Complete Read a few pages"].waitForExistence(timeout: 5))
    }
    func testTickCompletesAndRowOpens() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        let addButton = app.buttons["Task options"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 15)); addButton.tap()
        let field = app.descendants(matching: .any).matching(identifier: "task-title-input").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("Clean the car")
        app.navigationBars.buttons["Save"].tap()
        for title in ["Call Mom", "Wash car"] {
            addButton.tap()
            let input = app.descendants(matching: .any).matching(identifier: "task-title-input").firstMatch
            XCTAssertTrue(input.waitForExistence(timeout: 5)); input.tap(); input.typeText(title)
            app.navigationBars.buttons["Save"].tap()
            XCTAssertTrue(app.buttons["Complete " + title].waitForExistence(timeout: 5))
        }
        // One row per item, stacked, as on the website.
        XCTAssertEqual(app.buttons["Complete Clean the car"].frame.minX, app.buttons["Complete Call Mom"].frame.minX, accuracy: 2)
        XCTAssertNotEqual(app.buttons["Complete Clean the car"].frame.minY, app.buttons["Complete Call Mom"].frame.minY)
        // The tick completes the item.
        let toggle = app.buttons["Complete Clean the car"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
        toggle.tap()
        let completed = app.buttons["Completed (1)"]
        XCTAssertTrue(completed.waitForExistence(timeout: 5))
        reveal(completed, in: app); if completed.value as? String != "Expanded" { completed.tap() }
        let reopen = app.buttons["Reopen Clean the car"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 5))
        reveal(reopen, in: app); reopen.tap()
        XCTAssertTrue(app.buttons["Complete Clean the car"].waitForExistence(timeout: 5))
        // On Today the title checks the item off too; editing is in the touch-and-hold menu.
        reveal(app.buttons["Call Mom"], in: app)
        app.buttons["Call Mom"].press(forDuration: 1.2)
        let editItem = app.buttons["Edit"]
        XCTAssertTrue(editItem.waitForExistence(timeout: 5)); editItem.tap()
        XCTAssertTrue(app.navigationBars.buttons["Cancel"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["Cancel"].tap()
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = "Completed checklist tile"; screenshot.lifetime = .keepAlways; add(screenshot)
    }

    func testHabitTitleEditsAndCheckLogsOnTodayAndHabits() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        XCTAssertTrue(app.buttons["Add a habit"].waitForExistence(timeout: 15))
        app.buttons["Add a habit"].tap()
        let field = app.textFields["habit-title-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("Stretch")
        app.navigationBars.buttons["Save"].tap()
        // On Today, touch and hold opens Edit; on Habits the title still edits.
        let title = app.buttons["Stretch"]
        XCTAssertTrue(title.waitForExistence(timeout: 5)); title.press(forDuration: 1.2)
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5)); edit.tap()
        XCTAssertTrue(app.navigationBars["Edit Habit"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["Cancel"].tap()
        let log = app.buttons["Log Stretch"]
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(log.frame.width, 44)
        XCTAssertGreaterThanOrEqual(log.frame.height, 44)
        log.tap()
        let completed = app.buttons["Completed (1)"]
        XCTAssertTrue(completed.waitForExistence(timeout: 5))
        reveal(completed, in: app); if completed.value as? String != "Expanded" { completed.tap() }
        let undo = app.buttons["Undo Stretch"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5)); reveal(undo, in: app); undo.tap()
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        selectTab("Habits", in: app)
        app.buttons["Edit Stretch"].tap()
        XCTAssertTrue(app.navigationBars["Edit Habit"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(log.waitForExistence(timeout: 5)); log.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
    }

    func testReturnSavesAndKeepsCaptureOpen() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        XCTAssertTrue(app.buttons["Task options"].waitForExistence(timeout: 15))
        app.buttons["Task options"].tap()
        let field = app.textViews["task-title-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("Buy coffee\n")
        // No success message: the field simply clears for the next item.
        XCTAssertFalse(app.staticTexts["quick-add-receipt"].exists)
        XCTAssertEqual(field.value as? String, "")
        XCTAssertFalse(app.navigationBars.buttons["Save"].isEnabled)
        // Return on an empty field must not create a blank item or dismiss the sheet; it closes the keyboard.
        field.typeText("\n")
        XCTAssertTrue(field.exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        field.tap(); field.typeText("Call the dentist\n")
        XCTAssertEqual(field.value as? String, "")
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Complete Buy coffee"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Complete Call the dentist"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "Complete Buy coffee").count, 1)
    }

    func testNotesHaveSectionsAndPages() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open", "-appearance", "dark"]; app.launch()
        XCTAssertTrue(app.tabBars.buttons["Notes"].waitForExistence(timeout: 15)); selectTab("Notes", in: app)
        let sections = app.buttons["edit-sections"]
        XCTAssertTrue(sections.waitForExistence(timeout: 5))
        // Accessibility frames use floating-point coordinates (44 can read as 43.999999999999986).
        XCTAssertGreaterThanOrEqual(sections.frame.height + 0.001, 44)
        sections.tap()
        // On a slow simulator the first tap can land before the button responds: tap once more if needed.
        if !app.textFields["new-list-name"].waitForExistence(timeout: 8) { sections.tap() }
        XCTAssertTrue(app.textFields["new-list-name"].waitForExistence(timeout: 10))
        for name in ["Weekend", "Errands"] {
            app.textFields["new-list-name"].tap(); app.textFields["new-list-name"].typeText(name)
            app.buttons["Add Section"].tap()
        }
        // Hide keyboard sits on the toolbar right above the software keyboard.
        if app.keyboards.count > 0 {
            let hide = app.buttons["Hide keyboard"]
            XCTAssertTrue(hide.waitForExistence(timeout: 5)); hide.tap()
            // Measure rows only after the keyboard has finished closing and the list has settled.
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.5)
        }
        let errands = app.textFields.matching(NSPredicate(format: "value == %@", "Errands")).firstMatch
        let weekend = app.textFields.matching(NSPredicate(format: "value == %@", "Weekend")).firstMatch
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let order = { app.textFields.allElementsBoundByIndex.compactMap { $0.value as? String } }
        // The reorder handle sometimes misses the first synthesized drag on a busy simulator; one more
        // try, measured afresh, before checking the order.
        for _ in 0..<2 {
            let dragStart = origin.withOffset(CGVector(dx: app.frame.width - 40, dy: errands.frame.midY))
            let dragEnd = origin.withOffset(CGVector(dx: app.frame.width - 40, dy: weekend.frame.midY - 8))
            dragStart.press(forDuration: 0.8, thenDragTo: dragEnd)
            Thread.sleep(forTimeInterval: 0.4)
            let now = order()
            if let e = now.firstIndex(of: "Errands"), let w = now.firstIndex(of: "Weekend"), e < w { break }
        }
        let names = order()
        XCTAssertLessThan(try! XCTUnwrap(names.firstIndex(of: "Errands")), try! XCTUnwrap(names.firstIndex(of: "Weekend")))
        app.navigationBars.buttons["Done"].tap()
        app.buttons["New note in Weekend"].tap()
        let title = app.descendants(matching: .any).matching(identifier: "note-title").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap(); title.typeText("Trail options\n")
        // Return in the title moves to the text.
        let body = app.descendants(matching: .any).matching(identifier: "note-body").firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        app.typeText("Ridge loop or the lake path")
        XCTAssertEqual(title.value as? String, "Trail options")
        app.typeText("\n- one\n")
        XCTAssertTrue((body.value as? String ?? "").contains("• one\n• "))
        let keyboardDone = app.buttons["Done"].firstMatch
        XCTAssertTrue(keyboardDone.isHittable)
        XCTAssertLessThanOrEqual(keyboardDone.frame.maxX, app.frame.maxX)
        app.buttons["Indent"].tap()
        app.typeText("two")
        XCTAssertTrue((body.value as? String ?? "").contains("    • two"))
        app.buttons["Outdent"].tap()
        XCTAssertTrue((body.value as? String ?? "").contains("\n• two"))
        // Return twice ends the bullets; the Checklist button starts a checklist that Return carries on.
        app.typeText("\n\n")
        app.buttons["Checklist"].tap()
        app.typeText("Water\nSnacks")
        XCTAssertTrue((body.value as? String ?? "").contains("☐ Water\n☐ Snacks"), body.value as? String ?? "")
        let checklist = XCTAttachment(screenshot: app.screenshot())
        checklist.name = "Note checklist"; checklist.lifetime = .keepAlways; add(checklist)
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Change note icon"].tap()
        XCTAssertTrue(app.navigationBars["Note icon"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "note-icon-")).count, 24)
        app.buttons["note-icon-book.closed"].tap()
        XCTAssertEqual(app.buttons["Change note icon"].value as? String, "Book")
        body.tap()
        let page = XCTAttachment(screenshot: app.screenshot())
        page.name = "New note page"; page.lifetime = .keepAlways; add(page)
        let back = app.navigationBars.buttons["Notes"]
        if back.exists { back.tap() } else { app.navigationBars.buttons.element(boundBy: 0).tap() }
        let row = app.buttons["Trail options"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        row.tap()
        XCTAssertEqual(app.buttons["Change note icon"].value as? String, "Book")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let list = XCTAttachment(screenshot: app.screenshot())
        list.name = "Notes with sections"; list.lifetime = .keepAlways; add(list)
        app.buttons["More for Trail options"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Copy text"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Copy text"].tap()
        // The Notes dock opens the full editor, starting with the title.
        app.buttons["Write a note"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.typeText("Packing list")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Packing list"].firstMatch.waitForExistence(timeout: 5))
        let titleOnly = app.buttons["Packing list"].firstMatch
        dragSideways(titleOnly, by: -110)
        let deleteNote = app.buttons["Delete note"].firstMatch
        XCTAssertTrue(deleteNote.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(deleteNote.frame.height, titleOnly.frame.height + 2)
        let swipeImage = XCTAttachment(screenshot: app.screenshot())
        swipeImage.name = "Title-only note swipe"; swipeImage.lifetime = .keepAlways; add(swipeImage)
        deleteNote.tap()
        XCTAssertTrue(titleOnly.waitForNonExistence(timeout: 5))
        // Notes never appear as to-dos.
        selectTab("Today", in: app)
        XCTAssertFalse(app.buttons["Complete Trail options"].exists)
        selectTab("Tasks", in: app)
        app.buttons["Categories"].tap()
        XCTAssertTrue(app.textFields["new-list-name"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields.matching(NSPredicate(format: "value == %@", "Weekend")).firstMatch.exists)
        app.textFields["new-list-name"].tap(); app.textFields["new-list-name"].typeText("Home category")
        app.buttons["Add category"].tap()
        app.navigationBars.buttons["Done"].tap()
        selectTab("Notes", in: app)
        XCTAssertFalse(app.buttons["New note in Home category"].exists)

    }

    func testCalendarMakesAddingToAnotherDayExplicit() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        XCTAssertTrue(app.tabBars.buttons["Calendar"].waitForExistence(timeout: 15)); selectTab("Calendar", in: app)
        app.buttons["Next week"].tap()
        let add = app.buttons["calendar-add-task"]
        reveal(add, in: app); add.tap()
        let input = app.textViews["task-title-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5)); input.tap(); input.typeText("Pick up a parcel")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Complete Pick up a parcel"].waitForExistence(timeout: 5))
        selectTab("Today", in: app)
        XCTAssertFalse(app.buttons["Complete Pick up a parcel"].exists)
        // Tasks now holds the all-tasks overview, including future plans.
        selectTab("Tasks", in: app)
        XCTAssertTrue(app.buttons["Complete Pick up a parcel"].waitForExistence(timeout: 5))
        let everything = XCTAttachment(screenshot: app.screenshot())
        everything.name = "Tasks overview"; everything.lifetime = .keepAlways; self.add(everything)
    }

    func testLargeTextAndCompactRowsKeepReadableControls() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--keep-capture-open", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 15)); openSettings(app)
        XCTAssertGreaterThan(app.staticTexts["Preferences"].frame.minX, 0)
        let settingsImage = XCTAttachment(screenshot: app.screenshot())
        settingsImage.name = "Settings at largest text size"; settingsImage.lifetime = .keepAlways; add(settingsImage)
        selectTab("Notes", in: app)
        XCTAssertTrue(app.buttons["edit-sections"].isHittable)
        let listsImage = XCTAttachment(screenshot: app.screenshot())
        listsImage.name = "Notes at largest text size"; listsImage.lifetime = .keepAlways; add(listsImage)
        openSettings(app)
        let compact = app.switches["Compact habits and tasks"]
        reveal(compact, in: app); XCTAssertTrue(compact.exists)
        if compact.value as? String == "0" { compact.tap() }
        selectTab("Today", in: app)
        app.buttons["Add a habit"].tap()
        let title = app.textFields["habit-title-input"]
        XCTAssertTrue(title.waitForExistence(timeout: 5)); title.tap(); title.typeText("Take a walk outside and get some fresh air")
        app.navigationBars.buttons["Save"].tap()
        let check = app.buttons["Log Take a walk outside and get some fresh air"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        // Capture keeps the keyboard up after adding; at this size it covers the new row.
        if app.buttons["Dismiss keyboard"].exists { app.buttons["Dismiss keyboard"].tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        // The floating capture bar overlaps the bottom of the page; scroll the row clear of it.
        let capture = app.textViews["inline-task-input"]
        for _ in 0..<6 where capture.exists && check.frame.maxY > capture.frame.minY - 12 { app.swipeUp() }
        XCTAssertGreaterThanOrEqual(check.frame.width, 44)
        XCTAssertGreaterThanOrEqual(check.frame.height, 44)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Today at largest text size"; screenshot.lifetime = .keepAlways; add(screenshot)
        check.tap()
        XCTAssertTrue(check.waitForNonExistence(timeout: 5), "Logging moves the habit into Completed")
        // Completed sits at the bottom of Today, below the fold at this text size.
        let completed = app.buttons["Completed (1)"]; reveal(completed, in: app)
        XCTAssertTrue(completed.waitForExistence(timeout: 5))
        selectTab("Habits", in: app)
        let history = app.buttons["History"]; reveal(history, in: app); history.tap()
        let historyImage = XCTAttachment(screenshot: app.screenshot())
        historyImage.name = "Habit history at largest text size"; historyImage.lifetime = .keepAlways; add(historyImage)
        // Leave the user's default row density for following tests.
        openSettings(app); reveal(compact, in: app)
        if compact.value as? String == "1" { compact.tap() }
    }

    func testTodayRemembersCompletedAcrossRelaunches() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]
        func addCompletedTask() {
            let input = app.textViews["inline-task-input"]
            XCTAssertTrue(input.waitForExistence(timeout: 15))
            input.tap(); input.typeText("Remember this task\n")
            app.buttons["Dismiss keyboard"].tap()
            let complete = app.buttons["Complete Remember this task"]
            XCTAssertTrue(complete.waitForExistence(timeout: 5)); complete.tap()
        }
        app.launch(); addCompletedTask()
        let disclosure = app.buttons["Completed (1)"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5)); reveal(disclosure, in: app)
        if disclosure.value as? String != "Expanded" { disclosure.tap() }
        XCTAssertTrue(app.buttons["Reopen Remember this task"].waitForExistence(timeout: 5))
        app.terminate(); app.launch(); addCompletedTask()
        XCTAssertTrue(app.buttons["Reopen Remember this task"].waitForExistence(timeout: 5))
        reveal(disclosure, in: app); disclosure.tap()
        app.terminate(); app.launch(); addCompletedTask()
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        XCTAssertEqual(disclosure.value as? String, "Collapsed")
        XCTAssertFalse(app.buttons["Reopen Remember this task"].exists)
    }

    /// A steady sideways drag on a row that pauses before letting go, so how far it went decides what
    /// happens (not how fast): about -110 reveals Delete, further left deletes, and right opens Edit.
    /// A task's steps show under it on Today, each with its own tick; the last one finishes the task.
    func testStepsTickOffUnderTheirTask() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        let addButton = app.buttons["Task options"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 15)); addButton.tap()
        let field = app.descendants(matching: .any).matching(identifier: "task-title-input").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("Christmas shopping")
        app.navigationBars.buttons["Save"].tap()
        let row = app.buttons["Christmas shopping"]
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.press(forDuration: 1.2)
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5)); edit.tap()
        // Steps sit right under the title and notes.
        let stepInput = app.descendants(matching: .any).matching(identifier: "add-step-input").firstMatch
        XCTAssertTrue(stepInput.waitForExistence(timeout: 5)); stepInput.tap()
        stepInput.typeText("Mum\n"); stepInput.typeText("Dad\n")
        app.navigationBars.buttons["Save"].tap()
        let mum = app.buttons["Complete step Mum"]
        XCTAssertTrue(mum.waitForExistence(timeout: 5)); mum.tap()
        XCTAssertTrue(app.buttons["Reopen step Mum"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Complete Christmas shopping"].exists, "One step leaves the task open")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Task steps"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["Complete step Dad"].tap()
        XCTAssertTrue(app.buttons["Completed (1)"].waitForExistence(timeout: 5), "The last step finishes the task")
    }

    private func dragSideways(_ element: XCUIElement, by distance: CGFloat) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: distance < 0 ? 0.85 : 0.15, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)),
                    withVelocity: XCUIGestureVelocity(500), thenHoldForDuration: 0.3)
    }

    /// Long-presses a row and taps Delete, pressing again if a slow simulator hasn't opened the menu yet.
    private func holdToDelete(_ row: XCUIElement, in app: XCUIApplication) {
        let delete = app.buttons["Delete"]
        for _ in 0..<2 {
            row.press(forDuration: 1.2)
            if delete.waitForExistence(timeout: 4) { delete.tap(); return }
        }
        XCTFail("The hold menu never showed Delete")
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 { if element.isHittable { return }; app.swipeUp() }
    }

    func testNativeThemeMenusAndHabitHistory() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 15)); openSettings(app)
        // Coral, Sage and Blue are open from the start; the other six wait for badges.
        for name in ["Blue", "Coral"] {
            reveal(app.buttons[name], in: app); app.buttons[name].tap()
            XCTAssertTrue(app.buttons[name + ", selected"].waitForExistence(timeout: 5))
        }
        reveal(app.buttons["Sage"], in: app); app.buttons["Sage"].tap()
        XCTAssertTrue(app.buttons["Sage, selected"].waitForExistence(timeout: 5))
        let appearance = app.segmentedControls["appearance-picker"]
        reveal(appearance, in: app); appearance.buttons["Light"].tap()
        XCTAssertTrue(appearance.buttons["Light"].isSelected)
        // The tester reproduction: close Settings, reopen it, then change appearance again.
        app.navigationBars["Settings"].buttons["Done"].tap(); openSettings(app)
        reveal(appearance, in: app); appearance.buttons["Dark"].tap()
        XCTAssertTrue(appearance.buttons["Dark"].isSelected)
        XCTAssertTrue(app.navigationBars["Settings"].buttons["Done"].isHittable)
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "Sage appearance controls"; image.lifetime = .keepAlways; add(image)
        selectTab("Habits", in: app)
        let capture = app.textViews["inline-task-input"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        capture.tap(); capture.typeText("A small routine")
        app.buttons["Task options"].tap()
        XCTAssertTrue(app.navigationBars["New habit"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 5)); app.buttons["History"].tap()
        // Every habit's history is on one screen; Check-ins opens the full list for one.
        XCTAssertTrue(app.staticTexts["A small routine"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["0 of the last 7 days"].exists)
        let historyImage = XCTAttachment(screenshot: app.screenshot())
        historyImage.name = "Rounded habit history"; historyImage.lifetime = .keepAlways; add(historyImage)
        app.buttons["Check-ins"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["A small routine"].waitForExistence(timeout: 5))
        let grid = app.descendants(matching: .any).matching(identifier: "habit-history-grid").firstMatch
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(grid.frame.width, grid.frame.height)
        XCTAssertLessThan(grid.frame.height, 160)
        openSettings(app); reveal(app.buttons["Coral"], in: app); app.buttons["Coral"].tap()
        reveal(appearance, in: app); appearance.buttons["System"].tap()
        // Account has its own screen.
        // Scroll back to the top, however long Settings has grown.
        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Account")).firstMatch
        for _ in 0..<6 where !(account.exists && account.isHittable) { app.swipeDown() }
        account.tap()
        XCTAssertTrue(app.navigationBars["Account"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Sign in"].exists)
        for name in ["Sign in", "Forgot password?", "Create account"] { XCTAssertFalse(app.buttons[name].isEnabled) }
        app.textFields["Email"].tap(); app.textFields["Email"].typeText("invalid")
        XCTAssertFalse(app.buttons["Forgot password?"].isEnabled)
    }

    func testCaptureMinutesAndHabitColorKeepDrafts() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--keep-capture-open", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["Task options"].waitForExistence(timeout: 15)); app.buttons["Task options"].tap()
        let input = app.textViews["task-title-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5)); input.tap(); input.typeText("Minute regression")
        app.switches["Time"].tap()
        let picker = app.datePickers["quick-add-time"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let wheels = picker.pickerWheels
        wheels.element(boundBy: 0).adjust(toPickerWheelValue: "9")
        wheels.element(boundBy: 1).adjust(toPickerWheelValue: "37")
        if wheels.count > 2 { wheels.element(boundBy: 2).adjust(toPickerWheelValue: "AM") }
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "quick-add-preview").firstMatch.label.contains("9:37"))
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Minute regression"].waitForExistence(timeout: 5), app.debugDescription)

        selectTab("Today", in: app)
        app.buttons["Add a habit"].tap()
        let title = app.textFields["habit-title-input"]
        XCTAssertTrue(title.waitForExistence(timeout: 5)); title.tap(); title.typeText("Color regression")
        for color in ["Blue", "Lavender", "Coral"] {
            app.buttons["Color"].tap(); app.buttons[color].tap()
            XCTAssertEqual(title.value as? String, "Color regression")
            XCTAssertEqual(app.buttons["Color"].value as? String, color)
            XCTAssertTrue(app.navigationBars.buttons["Save"].isHittable)
        }
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Color regression"].waitForExistence(timeout: 5))
    }

    func testQuickAddPreviewCreatesHabit() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        let addButton = app.buttons["Task options"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 15)); addButton.tap()
        let field = app.descendants(matching: .any).matching(identifier: "task-title-input").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("Stretch every day 7am")
        let chip = app.descendants(matching: .any).matching(identifier: "quick-add-preview").firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(chip.label.hasPrefix("Habit · Daily · 7:00"), chip.label)
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Log Stretch")).firstMatch.waitForExistence(timeout: 5))
    }

    /// Found in the browser simulator: finishing the first example task closed the app.
    func testCompletingAnExampleTaskKeepsTheAppRunning() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open", "--onboarding"]; app.launch()
        XCTAssertTrue(app.staticTexts["Welcome to Orbit"].waitForExistence(timeout: 15))
        app.buttons["Try example tasks"].tap()
        XCTAssertTrue(app.staticTexts["Choose your first habits"].waitForExistence(timeout: 5))
        // The examples already include Drink water: it shows as added and is never added twice.
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["Use Orbit on your devices"].waitForExistence(timeout: 5))
        app.buttons["onboarding-skip"].tap()
        let task = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Complete Morning walk")).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout: 10))
        task.tap()
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground, "Completing a task must not close Orbit")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Completed")).firstMatch.waitForExistence(timeout: 5)
                      || app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Completed")).firstMatch.waitForExistence(timeout: 2))
    }

    /// The same, with the saved store and everything a normal launch runs (no --ui-testing).
    func testCompletingAnExampleTaskWithTheSavedStore() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        if app.staticTexts["Welcome to Orbit"].waitForExistence(timeout: 15) {
            app.buttons["Try example tasks"].tap()
            XCTAssertTrue(app.staticTexts["Choose your first habits"].waitForExistence(timeout: 5))
            app.buttons["Continue"].tap()
            XCTAssertTrue(app.staticTexts["Use Orbit on your devices"].waitForExistence(timeout: 5))
            app.buttons["onboarding-skip"].tap()
        }
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deny = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Don")).firstMatch
        if deny.waitForExistence(timeout: 5) { deny.tap() }
        // An earlier test in the same run may have left the saved store already onboarded (no examples):
        // add a task to tick.
        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), app.debugDescription)
        input.tap(); input.typeText("Saved store tick\n")
        let task = app.buttons["Complete Saved store tick"]
        XCTAssertTrue(task.waitForExistence(timeout: 10), app.debugDescription)
        task.tap()
        sleep(4)
        XCTAssertEqual(app.state, .runningForeground, "Completing a task must not close Orbit")
    }

    /// Lag check: scrolls a full Today and reports how often Today and its rows redraw, idle and while
    /// scrolling (they shouldn't redraw just because the page moves), plus the scroll hitch ratio.
    func testTodayScrollingRedraws() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--keep-capture-open", "--today-load-fixture", "--today-scroll-fixture", "--render-counts"]
        app.launch()
        XCTAssertTrue(app.buttons["Complete Today regression task"].waitForExistence(timeout: 30))
        let counts = app.buttons["render-counts"]
        XCTAssertTrue(counts.waitForExistence(timeout: 5))
        sleep(3)
        counts.tap(); sleep(5)
        print("ORBIT_RENDERS idle 5s: " + counts.label)
        counts.tap()
        let page = app.scrollViews.firstMatch
        for _ in 0..<3 { page.swipeUp(velocity: .fast); page.swipeDown(velocity: .fast) }
        sleep(1)
        print("ORBIT_RENDERS scrolling: " + counts.label)
        counts.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Complete Scroll task 1")).firstMatch.tap()
        sleep(2)
        print("ORBIT_RENDERS one tick: " + counts.label)
        let options = XCTMeasureOptions(); options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            page.swipeUp(velocity: .fast); page.swipeDown(velocity: .fast)
        }
    }

    func testTodayWithSampleDataScreenshot() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open", "--onboarding"]; app.launch()
        XCTAssertTrue(app.staticTexts["Welcome to Orbit"].waitForExistence(timeout: 15))
        let input = app.textFields["onboarding-input"]; input.tap(); input.typeText("dentist tomorrow 9am")
        XCTAssertTrue(app.staticTexts["onboarding-preview"].waitForExistence(timeout: 5))
        app.buttons["Try example tasks"].tap()
        XCTAssertTrue(app.staticTexts["Choose your first habits"].waitForExistence(timeout: 5))
        app.buttons["onboarding-skip"].tap()
        XCTAssertTrue(app.staticTexts["Use Orbit on your devices"].waitForExistence(timeout: 5))
        app.buttons["onboarding-skip"].tap()
        XCTAssertTrue(app.buttons["Add a task"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Complete Morning walk")).firstMatch.waitForExistence(timeout: 5))
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "Orbit Today screenshot"; image.lifetime = .keepAlways; add(image)
        openSettings(app)
        let remove = app.buttons["Remove Examples"]
        reveal(remove, in: app); remove.tap()
        // It asks first; the confirming button in the dialog has the same name.
        let confirm = app.buttons.matching(identifier: "Remove Examples").element(boundBy: 1)
        XCTAssertTrue(confirm.waitForExistence(timeout: 5)); confirm.tap()
        selectTab("Today", in: app)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Complete Morning walk")).firstMatch.waitForExistence(timeout: 2))
    }


    /// A task's @tag with a rule says so: quick add names the rule, and the tag in the row opens it in Settings.
    func testRuledTagShowsInCaptureAndOpensItsRule() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing", "--keep-capture-open"]; app.launch()
        openSettings(app)
        let rulesLink = app.buttons["Quick add rules"]
        for _ in 0..<8 where !rulesLink.isHittable { app.swipeUp() }
        rulesLink.tap()
        let example = app.buttons["Add office and home example"]
        XCTAssertTrue(example.waitForExistence(timeout: 5)); example.tap()
        app.navigationBars.buttons["Save"].tap()
        let leave = app.buttons["Leave Them on Their Days"]
        if leave.waitForExistence(timeout: 2) { leave.tap() }
        selectTab("Today", in: app)

        let input = app.textViews["inline-task-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap(); input.typeText("Print slides @office")
        let chip = app.buttons["quick-add-preview"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertTrue(chip.label.contains("Rule @office · Shows on Office day"), chip.label)
        input.typeText("\n")
        app.buttons["Dismiss keyboard"].tap()

        // Filed in Someday until the rule says today: find it under Tasks.
        selectTab("Tasks", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Print slides @office'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Ruled tag in a task row"; shot.lifetime = .keepAlways; add(shot)

        // Tapping the tag opens its rule.
        let link = app.links["@office"]
        if link.waitForExistence(timeout: 2) {
            link.tap()
        } else {
            // The tag sits after "Print slides " in the title.
            row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 150, dy: 0)).tap()
        }
        let focused = app.textFields["focused-rule-tag"]
        XCTAssertTrue(focused.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(focused.value as? String, "office")
        let opened = XCTAttachment(screenshot: app.screenshot())
        opened.name = "Rule opened from its tag"; opened.lifetime = .keepAlways; add(opened)
        app.buttons["Close"].tap()

        // The touch-and-hold menu offers the same.
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1.2)
        let open = app.buttons["Open @office Rule"]
        XCTAssertTrue(open.waitForExistence(timeout: 5)); open.tap()
        XCTAssertTrue(app.textFields["focused-rule-tag"].waitForExistence(timeout: 5))
        app.buttons["Close"].tap()
        // A UI-testing launch clears the saved @rules, so they don't reach other tests on this simulator.
        app.terminate(); app.launch()
        XCTAssertTrue(app.textViews["inline-task-input"].waitForExistence(timeout: 15))
    }

    /// Screenshots of a lived-in planner in light and dark, kept so the colours can be checked against
    /// docs/mockups/unslop-iphone. Rings, the month grid and @tags use the colour the user chose: coral in
    /// light, lavender in dark, so both show the accent following the setting.
    func testColoursMatchTheMockup() {
        continueAfterFailure = false
        for appearance in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-testing", "--keep-capture-open", "--look-fixture", "-appearance", appearance,
                                   "-accentTheme", appearance == "dark" ? "lavender" : "coral"]
            app.launch()
            XCTAssertTrue(app.textViews["inline-task-input"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["Christmas shopping"].waitForExistence(timeout: 10))
            let keep = { (name: String) in
                let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "look-\(appearance)-\(name)"
                shot.lifetime = .keepAlways; self.add(shot)
            }
            keep("today-1")
            app.swipeUp(); keep("today-2")
            app.swipeUp(); keep("today-3")
            selectTab("Tasks", in: app); _ = app.staticTexts["Christmas shopping"].waitForExistence(timeout: 5); keep("tasks")
            selectTab("Notes", in: app); keep("notes")
            selectTab("Habits", in: app); keep("habits")
            selectTab("Today", in: app); openSettings(app); keep("settings")
            app.terminate()
        }
        // A UI-testing launch clears the saved @rules, so the fixture's @mums rule doesn't reach other tests.
        let clean = XCUIApplication(); clean.launchArguments = ["--ui-testing"]; clean.launch()
        XCTAssertTrue(clean.textViews["inline-task-input"].waitForExistence(timeout: 15)); clean.terminate()
    }

}
