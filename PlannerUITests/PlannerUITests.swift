import XCTest

final class PlannerUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func prepare(_ app: XCUIApplication) {
        let ready = app.tabBars.buttons["目標"]
        let start = app.buttons["startNewMenu"]
        let predicate = NSPredicate { _, _ in ready.exists || start.exists }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 20), .completed)
        if start.exists {
            start.tap(); app.buttons["startNewDefault"].tap()
        }
        XCTAssertTrue(ready.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["planAddTask"].waitForExistence(timeout: 30))
        let layout = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            ready.exists && ready.frame.midY > app.frame.height * 0.75 && ready.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [layout], timeout: 30), .completed)
    }

    @MainActor
    func testCreateGoalTaskScheduleAndComplete() throws {
        let app = XCUIApplication(); app.launch(); prepare(app)
        app.tabBars.buttons["目標"].tap()
        for name in ["目標", "計畫", "日記", "人脈"] { XCTAssertTrue(app.tabBars.buttons[name].exists) }
        XCTAssertTrue(app.buttons["domain_spiritual"].exists)
        XCTAssertTrue(app.buttons["domain_work"].exists)
        let home = XCTAttachment(screenshot: app.screenshot()); home.name = "Goals-home"; home.lifetime = .keepAlways; add(home)
        app.buttons["domain_intellectual"].tap()
        app.buttons["新增目標"].tap()
        let title = "測試日文目標 \(UUID().uuidString.prefix(4))"
        app.textFields["goalTitle"].tap(); app.textFields["goalTitle"].typeText(title)
        app.buttons["saveGoal"].tap()
        app.staticTexts[title].tap()
        app.buttons["addGoalTask"].tap()
        let task = "練習自我介紹"
        app.textFields["taskTitle"].tap(); app.textFields["taskTitle"].typeText(task)
        app.buttons["saveTask"].tap()
        XCTAssertTrue(app.staticTexts[task].waitForExistence(timeout: 5))
        app.buttons["安排日期：\(task)"].tap()
        app.buttons["schedule_今天"].tap()
        app.buttons["完成：\(task)"].tap()
        XCTAssertTrue(app.staticTexts["任務完成 1/1"].waitForExistence(timeout: 5))
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "Goal-task-completed"; attachment.lifetime = .keepAlways; add(attachment)
        app.tabBars.buttons["計畫"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "切換期間")).firstMatch.exists)
        app.tabBars.buttons["日記"].tap()
        XCTAssertTrue(app.buttons["寫日記"].exists)
        app.tabBars.buttons["人脈"].tap()
        XCTAssertTrue(app.buttons["新增聯絡人"].exists)
    }

    // After an alert or sheet dismisses, the simulator sometimes reports
    // an empty AX visible frame even for a row that is fully on screen.
    @MainActor
    private func tapVisible(_ item: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        let frame = item.frame
        XCTAssertFalse(frame.isEmpty)
        XCTAssertTrue(app.frame.contains(CGPoint(x: frame.midX, y: frame.midY)))
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    @MainActor
    func testAttentionSwipeDeletionKeepsNeighborAndHonorsCancel() {
        let app = XCUIApplication(); app.launch(); prepare(app)
        app.tabBars.buttons["計畫"].tap()
        let previousPeriod = app.buttons["上一期間"]
        if !previousPeriod.exists || !previousPeriod.isHittable {
            app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "，切換期間")).firstMatch.tap()
        }
        previousPeriod.tap()
        let suffix = String(UUID().uuidString.prefix(4))
        let target = "Delete this task \(suffix)"
        let neighbor = "Keep this task \(suffix)"
        for title in [target, neighbor] {
            app.buttons["planAddTask"].tap()
            let field = app.textFields["taskTitle"]
            field.tap()
            field.typeText(title)
            app.buttons["saveTask"].tap()
        }
        app.buttons["filter_待處理"].tap()

        let targetRow = app.staticTexts[target]
        let neighborRow = app.staticTexts[neighbor]
        XCTAssertTrue(targetRow.waitForExistence(timeout: 5))
        XCTAssertTrue(neighborRow.exists)

        // Replay repeated swipes at the same visible position. The first
        // deletion moves the second task into that slot, even if accessibility
        // still reports its old frame. Verify identity in the alert every time.
        let firstSlotY = targetRow.frame.midY
        func showConfirmation(for row: XCUIElement, title: String) -> XCUIElement {
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            let frame = row.frame
            XCTAssertFalse(frame.isEmpty)
            XCTAssertTrue(app.frame.contains(CGPoint(x: frame.midX, y: frame.midY)))
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: app.frame.width * 0.68, dy: firstSlotY))
            start.press(forDuration: 0.04, thenDragTo: origin.withOffset(CGVector(dx: 36, dy: firstSlotY)))
            let action = app.buttons["刪除"].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 8))
            tapVisible(action, in: app)
            let alert = app.alerts["刪除任務？"]
            XCTAssertTrue(alert.waitForExistence(timeout: 5))
            XCTAssertTrue(alert.staticTexts[title].exists)
            return alert
        }

        showConfirmation(for: targetRow, title: target).buttons["取消"].tap()
        XCTAssertTrue(targetRow.exists)
        XCTAssertTrue(neighborRow.exists)

        showConfirmation(for: targetRow, title: target).buttons["刪除任務"].tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: targetRow)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 30), .completed)
        XCTAssertTrue(neighborRow.exists)
        XCTAssertEqual(app.state, .runningForeground)

        showConfirmation(for: neighborRow, title: neighbor).buttons["刪除任務"].tap()
        let neighborRemoved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: neighborRow)
        // A positive screen transition distinguishes the last row disappearing
        // from AX becoming unresponsive or the process quitting.
        XCTAssertTrue(app.buttons["查看已安排"].waitForExistence(timeout: 30))
        XCTAssertEqual(XCTWaiter.wait(for: [neighborRemoved], timeout: 30), .completed)
        XCTAssertEqual(app.state, .runningForeground)
        app.terminate()
        app.launch()
        prepare(app)
        app.buttons["filter_待處理"].tap()
        XCTAssertTrue(app.buttons["查看已安排"].waitForExistence(timeout: 30))
        XCTAssertFalse(targetRow.exists)
        XCTAssertFalse(neighborRow.exists)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testPDFPreviewStaysOpenAndReopens() throws {
        let app = XCUIApplication(); app.launch(); prepare(app)
        func checkPreview(_ title: String) {
            let done = app.buttons["bookPreviewDone"]
            XCTAssertTrue(done.waitForExistence(timeout: 30))
            XCTAssertTrue(app.navigationBars[title].exists)
            XCTAssertTrue(app.buttons["bookPreviewShare"].exists)
            // The original regression dismissed the sheet within one second.
            let vanished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: done)
            vanished.isInverted = true
            XCTAssertEqual(XCTWaiter.wait(for: [vanished], timeout: 4), .completed)
            XCTAssertEqual(app.state, .runningForeground)
            done.tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: done)], timeout: 15), .completed)
        }
        app.tabBars.buttons["日記"].tap()
        app.buttons["寫日記"].tap()
        let page = app.textViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        page.tap()
        page.typeText("Synthetic PDF preview")
        app.buttons["saveJournal"].tap()
        let book = app.buttons["journalBookButton"]
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        let year = Calendar.current.component(.year, from: Date())
        for _ in 0..<2 {
            book.tap()
            app.buttons["\(year) 年日記 PDF"].tap()
            checkPreview("Journal-\(year)")
        }
        app.tabBars.buttons["人脈"].tap()
        app.buttons["contactsBookButton"].tap()
        checkPreview("Contacts")
    }

    @MainActor
    func testUnplannedBulkAndContinuousScheduling() throws {
        let app = XCUIApplication(); app.launch(); prepare(app)
        app.tabBars.buttons["計畫"].tap()
        app.buttons["filter_待安排"].tap()
        let suffix = String(UUID().uuidString.prefix(4))
        for name in ["整理資料", "準備報告"] {
            app.buttons["planAddTask"].tap()
            app.textFields["taskTitle"].tap(); app.textFields["taskTitle"].typeText(name + suffix)
            app.buttons["saveTask"].tap()
        }
        tapVisible(app.buttons["planActions"], in: app)
        app.buttons["選取"].tap()
        app.buttons["選取：整理資料\(suffix)"].tap()
        app.buttons["選取：準備報告\(suffix)"].tap()
        app.buttons["安排日期"].tap()
        app.buttons["schedule_下週"].tap()
        XCTAssertTrue(app.buttons["planActions"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["整理資料\(suffix)"].exists)
        tapVisible(app.buttons["planActions"], in: app)
        app.buttons["全部任務"].tap()
        app.buttons["安排日期：整理資料\(suffix)"].tap()
        app.buttons["clearSchedule"].tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["clearSchedule"])
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        app.buttons["filter_待安排"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "連續安排這")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["queueTaskTitle"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["queueTaskTitle"].label, "整理資料\(suffix)")
        app.buttons["queue_today"].tap()
        XCTAssertTrue(app.staticTexts["這一輪安排完成"].waitForExistence(timeout: 5))
        app.buttons["復原上一項"].tap()
        XCTAssertEqual(app.staticTexts["queueTaskTitle"].label, "整理資料\(suffix)")
        app.buttons["完成"].tap()
    }
}


extension PlannerUITests {
    @MainActor
    func testSixWeekBoard() {
        let app = XCUIApplication()
        app.launch()
        prepare(app)
        app.tabBars.buttons["目標"].tap()
        let menu = app.buttons["goalsMode"]
        XCTAssertTrue(menu.waitForExistence(timeout:10))
        menu.tap()
        app.buttons["期週看板"].firstMatch.tap()
        XCTAssertTrue(app.buttons["回到今天"].waitForExistence(timeout:10))
        app.buttons["新增目標"].tap()
        let name = "Board " + String(UUID().uuidString.prefix(4))
        let field = app.textFields["goalTitle"]
        field.tap()
        field.typeText(name)
        app.buttons["saveGoal"].tap()
        let detail = app.buttons["detail_"+name]
        XCTAssertTrue(detail.waitForExistence(timeout:10))
        detail.tap()
        XCTAssertTrue(app.staticTexts["計"].waitForExistence(timeout:10))
        detail.tap()
        XCTAssertTrue(app.buttons["下一週"].waitForExistence(timeout:10))
        menu.tap()
        app.buttons["主題分類"].firstMatch.tap()
        XCTAssertTrue(app.buttons["domain_work"].waitForExistence(timeout:10))
    }
}
