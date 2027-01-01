import XCTest
@testable import VitroliteCore

final class TimetableTests: XCTestCase {
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    /// Weekday trains at 08:00 and 25:10, Sunday trains at 09:00, and Monday 4 January run as a Sunday holiday.
    private func sample() throws -> Timetable {
        try JSONDecoder().decode(Timetable.self, from: Data("""
        {"periods":[{"from":"20270103","to":"20270320","services":{
          "week":{"days":"1111100","from":"20270103","to":"20270320","add":[],"drop":["20270104"]},
          "sun":{"days":"0000001","from":"20270103","to":"20270320","add":["20270104"],"drop":[]}},
         "patterns":{"1:0":{"runs":[[0,120],[null,0]],"trips":{"week":[28800,0,90600,0],"sun":[32400,0,32700,1]}}}},
         {"from":"20270314","to":"20270320","services":{"s":{"days":"1111111","from":"20270314","to":"20270320","add":[],"drop":[]}},
         "patterns":{"1:0":{"runs":[[0,120]],"trips":{"s":[36000,0]}}}}]}
        """.utf8))
    }

    func testHolidayUsesItsOwnTimetable() throws {
        let t = try sample()
        XCTAssertEqual(t.departures("1:0", at: 1, after: at("2027-01-04T07:00:00-05:00"), limit: 2),
                       [at("2027-01-04T09:02:00-05:00"), at("2027-01-04T09:05:00-05:00")])
        XCTAssertEqual(t.departures("1:0", at: 0, after: at("2027-01-05T07:00:00-05:00"), limit: 1), [at("2027-01-05T08:00:00-05:00")])
    }

    func testTripThatSkipsAStationIsNotShownThere() throws {
        XCTAssertEqual(try sample().departures("1:0", at: 0, after: at("2027-01-03T08:00:00-05:00"), limit: 1), [at("2027-01-03T09:00:00-05:00")])
        XCTAssertEqual(try sample().departures("1:0", at: 0, after: at("2027-01-03T09:01:00-05:00"), limit: 1), [at("2027-01-04T09:00:00-05:00")])
    }

    func testTrainsAfterMidnightBelongToTheDayBefore() throws {
        // Early Saturday: Friday's last train, although nothing runs on Saturday itself.
        XCTAssertEqual(try sample().departures("1:0", at: 0, after: at("2027-01-09T01:00:00-05:00"), limit: 1), [at("2027-01-09T01:10:00-05:00")])
    }

    func testDaysOutsideTheTimetableAreUnknown() throws {
        let t = try sample()
        XCTAssertNil(t.departures("1:0", at: 0, after: at("2027-01-01T08:00:00-05:00")))
        XCTAssertNil(t.departures("1:0", at: 0, after: at("2027-01-02T12:00:00-05:00")), "tomorrow's trains are not today's")
        XCTAssertNil(t.departures("1:0", at: 0, after: at("2027-01-03T00:30:00-05:00")), "Saturday night's trains are missing")
        XCTAssertNil(t.departures("1:0", at: 0, after: at("2027-03-21T08:00:00-04:00")))
    }

    func testNewerTimetableTakesOverAndClocksChange() throws {
        // The clocks go forward on 14 March 2027, the day the second timetable starts.
        XCTAssertEqual(try sample().departures("1:0", at: 0, after: at("2027-03-14T08:00:00-04:00"), limit: 1), [at("2027-03-14T10:00:00-04:00")])
    }

    func testScheduledTimesNeverMixWithLiveOnes() {
        XCTAssertTrue(Timetable.standsIn(for: [nil, nil]))
        XCTAssertFalse(Timetable.standsIn(for: [nil, [4]]))
        XCTAssertFalse(Timetable.standsIn(for: [nil, []]), "a live answer of no trains is still live")
        XCTAssertFalse(Timetable.standsIn(for: []))
    }

    /// Every station in the app has trains at noon on a Wednesday, Saturday and Sunday of every timetable in the bundled file.
    func testBundledTimetableCoversEveryStation() throws {
        let timetable = try JSONDecoder().decode(Timetable.self, from: CoreTests.resource("timetable.json"))
        let network = CoreTests.network
        let noon = DateFormatter()
        noon.locale = Locale(identifier: "en_US_POSIX"); noon.timeZone = TimeZone(identifier: "America/Toronto"); noon.dateFormat = "yyyyMMdd HH"
        for period in timetable.periods {
            let first = try XCTUnwrap(noon.date(from: period.from + " 12"))
            for day in 0..<7 {
                let now = first.addingTimeInterval(Double(day) * 86400)
                guard noon.string(from: now).prefix(8) <= period.to else { break }
                for pattern in network.patterns { for i in pattern.stations.indices.dropLast() {
                    let next = try XCTUnwrap(timetable.departures(pattern.id, at: i, after: now)?.first, "\(pattern.id) \(pattern.stations[i])")
                    XCTAssertLessThan(next.timeIntervalSince(now), 20 * 60, "\(pattern.id) \(pattern.stations[i]) \(now)")
                } }
            }
        }
    }
}
