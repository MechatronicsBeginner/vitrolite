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
        // Cold start: the app is not running when the widget is tapped.
        let app = XCUIApplication(bundleIdentifier: "io.github.mechatronicsbeginner.vitrolite")
        app.terminate(); sleep(3)
        _ = widget
        icon.tap(); sleep(20); shot("13-cold")
        try? app.debugDescription.write(toFile: "/tmp/home/14-cold-app.txt", atomically: true, encoding: .utf8)
    }
}
