#if DEBUG
import SwiftUI

/// "-answers YES" asks the real actions with live data and shows what Siri would, because a simulator has nobody to ask Siri.
/// The words, and how long each took, go in a file which the automatic build prints.
struct AnswerGallery: View {
    private struct Shown: Identifiable { let id: Int, question: String, reply: Reply }
    @State private var shown: [Shown] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(shown) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.question).font(.footnote).foregroundStyle(.secondary)
                        Text(item.reply.short).font(.subheadline)
                        item.reply.view.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                    }
                }
            }
            .padding(12)
        }
        .task { await ask() }
    }

    private func ask() async {
        var report = ""
        func add(_ question: String, _ reply: () async throws -> Reply) async {
            let began = Date()
            do {
                let reply = try await reply()
                shown.append(Shown(id: shown.count, question: question, reply: reply))
                report += String(format: "%.1f s | ", Date().timeIntervalSince(began)) + question + " | " + reply.full + "\n"
            } catch { report += question + " | failed: \(error)\n" }
        }
        func stop(_ text: String) async throws -> StopEntity { try await StopEntityQuery().entities(matching: text)[0] }
        func line(_ text: String) async throws -> LineEntity { try await LineQuery().entities(matching: text)[0] }
        func arrivals(_ place: String, _ route: String?) async throws -> Reply {
            let intent = NextArrivalsIntent(stop: try await stop(place))
            if let route { intent.line = try await line(route) }
            return try await intent.reply()
        }
        func alerts(_ route: String) async throws -> Reply {
            let intent = ServiceAlertsIntent()
            intent.line = try await line(route)
            return try await intent.reply()
        }
        func trip(_ from: String, _ to: String, at time: String?, by deadline: String? = nil) async throws -> Reply {
            let intent = PlanTripIntent(), places = DestinationQuery()
            (intent.origin, intent.destination) = (try await places.entities(matching: from)[0], try await places.entities(matching: to)[0])
            intent.leaveAt = time.flatMap { ISO8601DateFormatter().date(from: $0) }
            intent.arriveBy = deadline.flatMap { ISO8601DateFormatter().date(from: $0) }
            return try await intent.reply()
        }
        await add("Next arrivals at Pape Station") { try await arrivals("Pape Station", nil) }
        await add("When is the next 72C at Pape?") { try await arrivals("Pape", "72C") }
        await add("Is Line 2 delayed?") { try await alerts("Line 2") }
        await add("How do I get from High Park to Pape on Monday at 8:30?") { try await trip("High Park", "Pape", at: "2027-01-04T08:30:00-05:00") }
        await add("How do I get from High Park to Pape by 9:30 on Monday?") { try await trip("High Park", "Pape", at: nil, by: "2027-01-04T09:30:00-05:00") }
        await add("The same, but leaving at 9:20?") { try await trip("High Park", "Pape", at: "2027-01-04T09:20:00-05:00", by: "2027-01-04T09:30:00-05:00") }
        await add("How do I get from Union to an address, now?") { try await trip("Union", "100 Queen St W", at: nil) }
        await add("Next arrivals at Spadina, Line 1 only") { try await arrivals("Spadina", "Line 1") }
        report += "phrases know \((try? await StopEntityQuery().suggestedEntities().count) ?? 0) stops and \((try? await LineQuery().suggestedEntities().count) ?? 0) lines\n"
        try? Data(report.utf8).write(to: URL.documentsDirectory.appending(path: "answers.txt"))
    }
}
#endif
