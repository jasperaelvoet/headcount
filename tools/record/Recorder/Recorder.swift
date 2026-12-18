import XCTest

/// Walks through the whole app by itself while Xcode records the screen: the intro, typing the number, a scan, the
/// questions if there are any, the result, Finish. See tools/record/record.sh.
@MainActor
final class Recorder: XCTestCase {
    func testWalkthrough() throws {
        let env = ProcessInfo.processInfo.environment
        let expected = env["PEOPLE"] ?? "6"
        let sweep = Double(env["SWEEP"] ?? "") ?? 19
        let app = XCUIApplication()
        // The clip fills the screen as the camera picture does, so an unfolded phone gets the wide one.
        let size = XCUIScreen.main.screenshot().image.size
        let clip = size.width > size.height ? "class-wide.mp4" : "class.mp4"
        app.launchArguments = ["-introSeen", "NO"] + (env["FEED"] ?? "-demoVideo \(clip)").split(separator: " ").map(String.init)
        app.launch()

        // The intro: long enough on every page to see its picture play.
        if app.buttons["Continue"].waitForExistence(timeout: 5) {
            for _ in 0..<3 {
                pause(3.2)
                app.buttons["Continue"].tap()
            }
            pause(3.6)
            app.buttons["Start counting"].tap()
        }

        // How many people: typed.
        XCTAssertTrue(app.buttons["Type the number"].waitForExistence(timeout: 5))
        pause(1.2)
        app.buttons["Type the number"].tap()
        pause(0.8)
        for digit in expected {
            app.keys[String(digit)].tap()
            pause(0.3)
        }
        pause(0.6)
        app.buttons["Hide the number pad"].tap()
        pause(0.9)
        app.buttons["Start"].firstMatch.tap()

        // The sweep, out and back, then the round button. It says Done, Stop or Check.
        pause(sweep)
        let stop = app.buttons.matching(NSPredicate(format: "label IN {'Done', 'Stop'} OR label BEGINSWITH 'Check'")).firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap()

        // "Same person?": ANSWERS is a string of s (same person) and t (two people), one letter a question.
        var answers = Array(env["ANSWERS"] ?? "")
        while app.staticTexts["Same person?"].waitForExistence(timeout: 2.5), !answers.isEmpty {
            pause(2)
            let word = answers.removeFirst() == "s" ? "Same person" : "Two people"
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", word)).firstMatch.tap()
            pause(1)
        }

        // The result, then Finish, which erases the faces and returns to the start.
        let finish = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Finish'")).firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 8))
        pause(3.5)
        finish.tap()
        // With a count that does not match, Finish asks once more.
        if !app.buttons["Type the number"].waitForExistence(timeout: 2) {
            let sure = app.alerts.buttons["Finish"].exists ? app.alerts.buttons["Finish"] : app.sheets.buttons["Finish"]
            if sure.exists { pause(1); sure.tap() }
        }
        XCTAssertTrue(app.buttons["Type the number"].waitForExistence(timeout: 8))
        pause(2)
    }

    private func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
}
