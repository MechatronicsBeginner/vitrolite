import XCTest
@testable import VitroliteCore

final class LineAlertTests: XCTestCase {
    private let network = CoreTests.network
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text + ":00-05:00")! }
    /// 4 January 2027 is a Monday.
    private func commute(_ start: Int = 7 * 60, _ end: Int = 19 * 60, days: Set<Int> = [2, 3, 4, 5, 6]) -> AlertWatch {
        AlertWatch(isOn: true, lines: [.one], days: days, start: start, end: end)
    }

    // The first two are as the TTC sent them on 1 January 2027. The third is invented.
    private let closure = ServiceAlert(id: "83456", routes: ["1"], effect: "No service",
        title: "Line 1 Yonge-University: No service between Pioneer Village and Finch West stations due to a security incident at York University station.", detail: "")
    private let elevator = ServiceAlert(id: "83453", routes: [], effect: "Accessibility",
        title: "Cedarvale: Elevator ELV02-B out of service between Line 5 platform, Line 1 northbound platform/east concourse, and upper concourse while we perform maintenance.", detail: "")
    private let delay = ServiceAlert(id: "1", routes: ["2", "4"], effect: "Delays", title: "Slow near Sheppard", detail: "")
    private let escalator = ServiceAlert(id: "83433", routes: [], effect: "Accessibility",
        title: "Highway 407: Escalator 14S2E out of service from concourse to Line 1 platform due to a technical problem.", detail: "")

    func testHoursAreWatchedOnTheChosenDaysOnly() {
        let watch = commute()
        XCTAssertFalse(watch.covers(at("2027-01-04T06:59")))
        XCTAssertTrue(watch.covers(at("2027-01-04T07:00")))
        XCTAssertFalse(watch.covers(at("2027-01-04T19:00")))
        XCTAssertFalse(watch.covers(at("2027-01-03T12:00")), "Sunday")
        var off = watch; off.isOn = false
        XCTAssertFalse(off.covers(at("2027-01-04T12:00")))
        XCTAssertNil(off.nextCheck(after: at("2027-01-04T12:00")))
        var none = watch; none.lines = []
        XCTAssertNil(none.nextCheck(after: at("2027-01-04T12:00")))
        XCTAssertNil(commute(days: []).nextCheck(after: at("2027-01-04T12:00")))
    }

    func testANightBelongsToTheDayItStarts() {
        let friday = commute(22 * 60, 2 * 60, days: [6])
        XCTAssertTrue(friday.covers(at("2027-01-08T23:00")))
        XCTAssertTrue(friday.covers(at("2027-01-09T01:59")))
        XCTAssertFalse(friday.covers(at("2027-01-08T01:00")), "Thursday's night")
        XCTAssertTrue(commute(0, 0, days: [6]).covers(at("2027-01-08T15:00")), "the same start and end is a whole day")
    }

    func testNextCheckWaitsForTheHours() {
        let watch = commute()
        XCTAssertEqual(watch.nextCheck(after: at("2027-01-04T12:00")), at("2027-01-04T12:15"))
        XCTAssertEqual(watch.nextCheck(after: at("2027-01-04T18:50")), at("2027-01-05T07:00"), "15 minutes later is past the end")
        XCTAssertEqual(watch.nextCheck(after: at("2027-01-08T20:00")), at("2027-01-11T07:00"), "over the weekend")
        XCTAssertEqual(commute(days: [2]).nextCheck(after: at("2027-01-04T20:00")), at("2027-01-11T07:00"), "one day a week")
    }

    func testHoursStayPutWhenTheClocksChange() {
        // Daylight time starts on Sunday 14 March 2027.
        XCTAssertEqual(commute(days: [1]).nextCheck(after: at("2027-03-13T12:00")), ISO8601DateFormatter().date(from: "2027-03-14T07:00:00-04:00"))
    }

    func testDaysInWords() {
        XCTAssertEqual([[2, 3, 4, 5, 6], [1, 7], Set(1...7), [], [6, 2]].map { commute(days: $0).daysText }, ["Weekdays", "Weekends", "Every Day", "Never", "Mon, Fri"])
    }

    func testOnlyChosenLinesMatch() {
        let all = [closure, elevator, delay, escalator]
        var watch = commute()
        XCTAssertEqual(watch.matching(all, on: network), [closure])
        watch.elevators = true
        XCTAssertEqual(watch.matching(all, on: network), [closure, elevator], "the elevator's station is on Line 1, and escalators never count")
        watch.lines = [.four]
        XCTAssertEqual(watch.matching(all, on: network), [delay])
    }

    // As the TTC sent them on 1 January 2027, except for the last two.
    private let diversion = ServiceAlert(id: "100", routes: ["88"], effect: "Changed service", title: "88 South Leaside – Route change, due to Ontario Line construction", detail: "")
    private let bay = ServiceAlert(id: "101", routes: ["154", "54", "954"], effect: "Changed service",
        title: "– Temporary route change due to Lawrence East Station Bus Bay – Rehabilitation", detail: "")
    private let queen = ServiceAlert(id: "102", routes: ["1", "501"], effect: "No service", title: "No service near Queen", detail: "")
    private let survey = ServiceAlert(id: "103", routes: ["5", "54"], effect: ServiceAlert.noEffect, title: "Tell us about your experience", detail: "")

    func testChosenRoutesMatch() {
        let all = [diversion, bay, survey, queen, delay, elevator]
        var watch = AlertWatch(isOn: true, routes: ["54"], elevators: true, days: Set(1...7), start: 0, end: 0)
        XCTAssertTrue(watch.covers(at("2027-01-04T12:00")), "a bus route alone is enough to check for")
        XCTAssertNotNil(watch.nextCheck(after: at("2027-01-04T12:00")))
        XCTAssertEqual(watch.matching(all, on: network), [bay], "no survey, and no elevator without a line")
        XCTAssertEqual(AlertWatch(isOn: true, routes: ["8", "15"]).matching(all, on: network), [], "88 is not 8, and 154 is not 15")
        watch.routes = ["54", "88", "501"]
        XCTAssertEqual(watch.matching(all, on: network), [queen, diversion, bay], "the worst first")
        watch.lines = [.five]
        XCTAssertFalse(watch.matching(all, on: network).contains(survey))
    }

    func testNotificationNamesTheChosenRoutes() {
        func words(_ alert: ServiceAlert, _ lines: Set<TransitLine>, _ routes: Set<String>) -> [String] {
            let said = alert.notification(on: network, for: AlertWatch(isOn: true, lines: lines, routes: routes))
            return [said.title, said.body]
        }
        XCTAssertEqual(words(bay, [], ["54", "88"]), ["Bus 54: Changed Service", "Temporary route change due to Lawrence East Station Bus Bay – Rehabilitation"])
        XCTAssertEqual(words(bay, [], ["954", "54"])[0], "Buses 54 and 954: Changed Service")
        XCTAssertEqual(words(queen, [], ["501"])[0], "Streetcar 501: No Service")
        XCTAssertEqual(words(queen, [.one, .two], ["501"])[0], "Line 1, Streetcar 501: No Service")
        XCTAssertEqual(words(diversion, [], ["88"])[1], diversion.title)
    }

    func testChosenRoutesInWords() {
        XCTAssertEqual(AlertWatch(lines: [.two, .one], routes: ["54", "501", "7", "504"]).chosenText, "Lines 1 and 2, Streetcars 501 and 504, Buses 7 and 54")
        XCTAssertEqual(AlertWatch(routes: ["7"]).chosenText, "Bus 7")
        XCTAssertEqual(AlertWatch(lines: [.one], routes: ["7", "8", "9", "54", "88", "95"]).chosenText, "your 7 routes")
    }

    func testSettingsFromBeforeRoutesSurvive() throws {
        let old = #"{"isOn":true,"lines":["1","2"],"elevators":true,"days":[1,7],"start":60,"end":90}"#
        var watch = try JSONDecoder().decode(AlertWatch.self, from: Data(old.utf8))
        XCTAssertEqual(watch, AlertWatch(isOn: true, lines: [.one, .two], elevators: true, days: [1, 7], start: 60, end: 90))
        watch.routes = ["54"]
        XCTAssertEqual(try JSONDecoder().decode(AlertWatch.self, from: JSONEncoder().encode(watch)), watch)
    }

    func testRoutesToPickFrom() {
        let names = ["1": "LINE 1 SHUTTLE BUS", "2": "LINE 2 SHUTTLE BUS", "805": "Line 5 Shuttle", "7": "Bathurst", "54": "Lawrence East", "354": "Lawrence East",
                     "954": "Lawrence East Express", "501": "Queen", "160": "Bathurst North"]
        func find(_ text: String) -> [String] { RouteChoice.surface(text, names: names).map(\.route) }
        XCTAssertEqual(find(""), ["501", "7", "54", "160", "354", "954"], "streetcars first, no subway and no shuttles")
        XCTAssertEqual(find("54"), ["54", "354", "954"])
        XCTAssertEqual(find("lawrence express"), ["954"])
        XCTAssertEqual(find("the 501 streetcar"), ["501"])
        XCTAssertEqual(find("Bathurst bus"), ["7", "160"])
        XCTAssertEqual(find("nowhere"), [])
    }

    func testNobodyHearsTwice() {
        var memory = AlertMemory()
        let now = at("2027-01-04T08:00")
        XCTAssertEqual(memory.takeNew(from: [closure], now: now), [closure])
        XCTAssertEqual(memory.takeNew(from: [closure], now: now), [])
        memory.forget(closure)
        XCTAssertEqual(memory.takeNew(from: [closure], now: now), [closure], "iOS did not take the first one")
        XCTAssertEqual(memory.unseen(in: [closure, delay]), [closure, delay], "a notification is not proof that it was read")
        memory.markSeen([closure, delay], now: now)
        XCTAssertEqual(memory.unseen(in: [closure, delay]), [])
        XCTAssertEqual(memory.takeNew(from: [closure, delay], now: now), [], "seen in the app, so no notification")
        var worse = delay; worse.effect = "No service"
        XCTAssertEqual(memory.takeNew(from: [worse], now: now), [worse])
        XCTAssertEqual(memory.unseen(in: [worse]), [worse])
    }

    func testAlertsThatEndAreWithdrawnAndForgottenADayLater() {
        var memory = AlertMemory()
        let now = at("2027-01-04T08:00")
        _ = memory.takeNew(from: [closure], now: now)
        XCTAssertEqual(memory.update(with: [closure], now: now + 3600), [])
        XCTAssertEqual(memory.update(with: [], now: now + 7200), ["83456"])
        XCTAssertEqual(memory.takeNew(from: [closure], now: now + 7200), [], "a gap in the feed is not news")
        XCTAssertEqual(memory.update(with: [], now: now + 30 * 3600), [])
        XCTAssertEqual(memory.takeNew(from: [closure], now: now + 30 * 3600), [closure])
    }

    func testNotificationWords() {
        let words = [closure, elevator, delay].map { $0.notification(on: network, for: AlertWatch(lines: [.one, .two, .four])) }
        XCTAssertEqual(words.map(\.title), ["Line 1: No Service", "Cedarvale: Elevator Outage", "Lines 2 and 4: Delays"])
        XCTAssertTrue(words[0].body.hasPrefix("No service between Pioneer Village"))
        XCTAssertTrue(words[1].body.hasPrefix("Elevator ELV02-B out"))
        XCTAssertEqual(words[2].body, "Slow near Sheppard")
    }

    /// Two real requests two minutes apart: `LIVE_TTC=1 swift test --filter testLiveAlerts`, or "[live]" in a commit message.
    /// A notification is remembered by the alert's ID, so an ID that changes by itself would notify twice.
    func testLiveAlerts() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_TTC"] != nil)
        func read() async throws -> [ServiceAlert] {
            try GTFSRealtime.alerts(try await TransitClient.live(URL(string: "https://gtfsrt.ttc.ca/alerts/all?format=binary")!), now: Date())
        }
        let first = try await read()
        try await Task.sleep(nanoseconds: 120_000_000_000)
        let second = try await read(), ids = Set(second.map(\.id)), titles = Set(second.map(\.title))
        print("LIVE alerts", Date(), first.count, "then", second.count, "| same ID", first.filter { ids.contains($0.id) }.count,
              "same title", first.filter { titles.contains($0.title) }.count, "| IDs used twice", second.count - ids.count)
        for alert in second where alert.routes.contains(where: { TransitLine(rawValue: $0) != nil }) || alert.effect == "Accessibility" {
            print("LIVE alert", alert.id, alert.routes, alert.effect, "|", alert.title.prefix(160), "| detail", alert.detail.count)
        }
    }
}
