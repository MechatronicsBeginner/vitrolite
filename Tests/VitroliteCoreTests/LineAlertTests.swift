import XCTest
@testable import VitroliteCore

final class LineAlertTests: XCTestCase {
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
