/**
 * [INPUT]: 依赖 Debug 开发版、XCTest、隔离参数与辅助功能标识。
 * [OUTPUT]: 验证原生按钮状态、浮窗备注和单一工作台窗口。
 * [POS]: Xcode UI 验收入口；按原生窗口标题区分工作台窗口。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import XCTest

final class FocusDeskUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testStartPauseResumeAndEnd() throws {
        let app = launchIsolatedApplication()
        let title = app.textFields["session.titleField"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.click()
        title.typeText("导数练习")
        app.buttons["session.start"].click()
        XCTAssertTrue(app.buttons["session.pause"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["session.duration"].exists)
        app.buttons["session.pause"].click()
        XCTAssertTrue(app.buttons["session.resume"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["session.pause"].exists)
        app.buttons["session.resume"].click()
        XCTAssertTrue(app.buttons["session.pause"].waitForExistence(timeout: 5))
        app.buttons["session.end"].click()
        XCTAssertTrue(app.buttons["session.start"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["session.resume"].exists)
    }

    @MainActor
    func testCompletionNoteStaysInThePanel() throws {
        let app = launchIsolatedApplication()
        let title = app.textFields["session.titleField"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.click()
        title.typeText("原事项")
        app.buttons["session.start"].click()
        XCTAssertTrue(app.buttons["session.pause"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["session.switch"].exists)
        app.buttons["session.end"].click()
        app.buttons["completion.addNote"].click()
        let note = app.textFields["completion.note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.click()
        note.typeText("下次从第二题继续")
        app.buttons["completion.save"].click()
        XCTAssertTrue(app.buttons["session.start"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.windows["FocusDesk Dev"].exists)
    }

    @MainActor
    func testOpeningWorkbenchAgainReusesTheWindow() throws {
        let app = launchIsolatedApplication()
        let historyButton = app.buttons["workbench.open"]
        XCTAssertTrue(historyButton.waitForExistence(timeout: 5))
        historyButton.click()
        let history = app.windows["FocusDesk Dev"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        let windowCount = app.windows.count
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(history.exists)
        XCTAssertEqual(app.windows.count, windowCount)
        XCTAssertFalse(history.buttons["history.add"].exists)
        history.staticTexts["记录"].firstMatch.click()
        XCTAssertTrue(history.buttons["history.add"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func launchIsolatedApplication() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--show-test-panel"]
        app.launch()
        return app
    }
}
