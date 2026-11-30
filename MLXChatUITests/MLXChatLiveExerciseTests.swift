import XCTest

/// Live user-impersonation exercise on a physical iPad.
/// Drives the real UI exactly as a user would: taps, types, waits, observes.
/// Screenshots are attached before and after each UI action.
///
/// On this device, the default 9B model exceeds available memory. The test
/// switches to the already-cached 4B model through the visible picker.
final class MLXChatLiveExerciseTests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        shot("00-before-launch")
        app.launch()
        shot("01-after-launch")
    }

    private func shot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLiveExercise() throws {
        // 1. Wait for the default model. If its memory preflight fails, choose
        // the cached 4B model once; do not retry the known-oversized 9B model.
        let composer = app.textFields["composer"]
        if !composer.waitForExistence(timeout: 30) {
            let retry = app.buttons["Retry"]
            XCTAssertTrue(retry.waitForExistence(timeout: 5), "Model did not become ready or show its failure state")

            let modelsButton = app.buttons["modelsButton"]
            XCTAssertTrue(modelsButton.waitForExistence(timeout: 5))
            shot("02-before-open-model-picker")
            modelsButton.tap()
            shot("03-model-picker-open")

            // On presto the picker sheet once vanished within ~5 s of the tap
            // (failure snapshot showed the model-error screen again, no sheet
            // present). Wait for the sheet itself via its Done button; re-open
            // the picker once if it did not stay presented.
            var pickerOpen = app.buttons["Done"].waitForExistence(timeout: 5)
            if !pickerOpen {
                shot("03b-picker-not-open-reopening")
                if modelsButton.exists { modelsButton.tap() }
                pickerOpen = app.buttons["Done"].waitForExistence(timeout: 5)
            }
            XCTAssertTrue(pickerOpen, "Model picker sheet did not stay open")

            let qwen4B = app.staticTexts["Qwen3.5 4B (4-bit, MLX)"]
            if !qwen4B.waitForExistence(timeout: 10) {
                // Record the picker's actual contents textually for triage.
                let pickerDump = XCTAttachment(string: app.debugDescription)
                pickerDump.name = "model-picker-hierarchy"
                pickerDump.lifetime = .keepAlways
                add(pickerDump)
                shot("03c-4b-not-listed")
            }
            XCTAssertTrue(qwen4B.waitForExistence(timeout: 10), "Cached Qwen3.5 4B was not listed")
            shot("04-before-select-qwen35-4b")
            // Tap visible model title, not wide row center (its trailing spacer
            // does not reliably hit the row action on this iPad layout).
            qwen4B.tap()
            shot("05-after-select-qwen35-4b")

            XCTAssertTrue(composer.waitForExistence(timeout: 240), "Qwen3.5 4B did not reach ready state")
        }
        shot("06-model-ready")

        // 2. Type a message and send it.
        shot("07-before-focus-composer")
        composer.tap()
        shot("08-composer-focused")
        shot("09-before-type")
        composer.typeText("Say hello in exactly one word.")
        shot("10-message-typed")
        let send = app.buttons["sendButton"]
        shot("11-before-send")
        send.tap()
        shot("12-after-send")

        // 3. Wait for generation to finish. The send button is disabled again
        // once input clears, so completion is the stop button disappearing.
        let stopButton = app.buttons["stopButton"]
        XCTAssertTrue(stopButton.waitForExistence(timeout: 10), "Generation did not start")
        let generationFinished = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: stopButton
        )
        let generationResult = XCTWaiter.wait(for: [generationFinished], timeout: 180)
        shot("13-after-generation-wait")
        XCTAssertEqual(generationResult, .completed, "Generation did not finish within 180 s")

        // 4. Mic path: start and stop; never interact with a system permission prompt.
        let mic = app.buttons["micButton"]
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        shot("14-before-start-dictation")
        mic.tap()
        shot("15-after-start-dictation")
        let stopDictation = app.buttons["Stop dictation"]
        let listening = stopDictation.waitForExistence(timeout: 15)
        if !listening {
            // The app shows its own alert when dictation fails to start (seen
            // on presto: OSStatus 561017449 '!pri' while another app held a
            // higher-priority audio session). Record the alert text so the
            // cause survives in logs without image review. This is app UI, not
            // a system permission prompt; it is read here, never interacted with.
            let alert = app.alerts.firstMatch
            let detail = alert.exists
                ? "app alert '\(alert.label)': \(alert.staticTexts.allElementsBoundByIndex.map { $0.label }.joined(separator: " | "))"
                : "no app alert visible"
            shot("15b-dictation-failure-state")
            XCTFail("Dictation did not enter listening state within 15 s (\(detail))")
        }
        XCTAssertTrue(app.state == .runningForeground, "App died after tapping mic")
        shot("16-before-stop-dictation")
        stopDictation.tap()
        shot("17-after-stop-dictation")
        XCTAssertTrue(app.buttons["Start dictation"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.state == .runningForeground, "App died after stopping dictation")

        // 5. Model picker opens and lists catalog models; dismiss.
        shot("18-before-open-model-picker")
        app.buttons["modelsButton"].tap()
        shot("19-model-picker-open")
        XCTAssertTrue(app.staticTexts["Qwen3.5 9B (4-bit, MLX)"].waitForExistence(timeout: 5))
        shot("20-before-dismiss-model-picker")
        app.buttons["Done"].tap()
        shot("21-model-picker-dismissed")

        // 6. Server sheet opens, toggle on, address visible, toggle off, close.
        // On this iPad the switch's accessibility frame does not reliably hit
        // the visible control (manual run needed a coordinate tap at the
        // physical switch, screen point (929, 338); an AX-center tap once left
        // the value unchanged). Tap, verify the value, fall back to the manual
        // coordinate, and re-open the sheet if a miss dismissed it.
        shot("22-before-open-server-sheet")
        app.buttons["serverButton"].tap()
        shot("23-server-sheet-open")
        let toggle = app.switches["serverToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Server toggle not found in sheet")

        XCTAssertTrue(setServer(toggle: toggle, to: "1"), "Server switch did not turn ON")

        let address = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '8765'")
        ).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10), "Server address not shown while enabled")
        shot("25-server-enabled")

        shot("26-before-disable-server")
        XCTAssertTrue(setServer(toggle: toggle, to: "0"), "Server switch did not turn OFF")
        shot("27-server-disabled")

        shot("28-before-dismiss-server-sheet")
        app.buttons["Done"].tap()
        shot("29-server-sheet-dismissed")
    }

    /// Manual-workaround tap point for the server sheet's switch on this iPad
    /// layout (screen points; the screen is 1408 × 970 pt).
    private var serverSwitchPoint: XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 929.0 / 1408.0, dy: 338.0 / 970.0))
    }

    /// Taps the server toggle until its accessibility value equals `value`:
    /// element tap first, then the manual coordinate workaround, re-opening
    /// the sheet if the first miss dismissed it. Returns whether reached.
    private func setServer(toggle: XCUIElement, to value: String) -> Bool {
        shot(value == "1" ? "24-before-enable-server" : "28a-before-disable-server")
        toggle.tap()
        if (toggle.value as? String) == value { return true }
        if waitForValue(toggle, value, timeout: 2) { return true }
        shot(value == "1" ? "25b-enable-first-tap-missed" : "27b-disable-first-tap-missed")
        // A missed tap can land outside the sheet and dismiss it entirely.
        if !app.buttons["Done"].exists {
            app.buttons["serverButton"].tap()
            if !app.buttons["Done"].waitForExistence(timeout: 5) { return false }
        }
        for _ in 0..<2 {
            serverSwitchPoint.tap()
            if waitForValue(toggle, value, timeout: 2) { return true }
        }
        return (toggle.value as? String) == value
    }

    private func waitForValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value),
            object: element
        )
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
