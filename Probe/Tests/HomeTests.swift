import XCTest
final class HomeTests: XCTestCase {
    let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/home/\(name).png"))
        try? board.debugDescription.write(toFile: "/tmp/home/\(name).txt", atomically: true, encoding: .utf8)
    }
    func tapFirst(_ names: [String], _ kind: XCUIElementQuery) -> Bool {
        for n in names { let e = kind[n].firstMatch; if e.waitForExistence(timeout: 4) { e.tap(); return true } }
        return false
    }
    func testAddWidget() {
        XCUIDevice.shared.press(.home); sleep(2)
        board.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.72)).press(forDuration: 2.5); sleep(1)
        shot("1-jiggle")
        if tapFirst(["Edit"], board.buttons) { sleep(1); shot("2-edit") }
        _ = tapFirst(["Add Widget", "Add Widgets"], board.buttons); sleep(3)
        shot("3-gallery")
        let search = board.searchFields.firstMatch
        if search.waitForExistence(timeout: 5) { search.tap(); search.typeText("Vitrolite"); sleep(3) }
        shot("4-search")
        let cell = board.collectionViews.cells.containing(NSPredicate(format: "label CONTAINS 'Vitrolite'")).firstMatch
        if cell.exists { cell.tap() } else { board.staticTexts["Vitrolite"].firstMatch.tap() }
        sleep(12); shot("5-vitrolite")
        let add = board.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch
        if add.waitForExistence(timeout: 5) { add.tap() }
        sleep(3)
        _ = tapFirst(["Done"], board.buttons); sleep(15)
        shot("6-home")
        let widget = board.otherElements.containing(NSPredicate(format: "label CONTAINS 'Line 1'")).firstMatch
        let icon = board.icons.matching(NSPredicate(format: "label CONTAINS 'Vitrolite' OR label CONTAINS 'Next Trains'")).firstMatch
        let target = icon.exists ? icon : widget
        target.press(forDuration: 1.5); sleep(2); shot("7-menu")
        if tapFirst(["Edit Widget"], board.buttons) {
            sleep(4); shot("8-settings")
            if !tapFirst(["Union"], board.buttons) { board.staticTexts["Union"].firstMatch.tap() }; sleep(4); shot("9-stations")
            let field = board.searchFields.firstMatch
            if field.exists { field.tap(); field.typeText("St George"); sleep(3); shot("10-station-search") }
            // The row's second line, which only the whole station has.
            let pick = board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Line 1, Line 2, all directions'")).allElementsBoundByIndex.last ?? board.staticTexts["St George"].firstMatch
            if pick.exists { pick.tap(); sleep(3); shot("11-picked") }
            // Tapping outside the card saves and closes it.
            board.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.93)).tap(); sleep(3); shot("11b-closed")
            XCUIDevice.shared.press(.home); sleep(12); shot("12-changed")
        }
        board.coordinate(withNormalizedOffset: .init(dx: 0.27, dy: 0.2)).tap(); sleep(10); shot("13-tapped")
    }
}
