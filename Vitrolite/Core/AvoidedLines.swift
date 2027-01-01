import Foundation

/// Lines a planned trip may not use: the subway, the LRT and streetcars.
struct AvoidedLines: Hashable, Sendable {
    /// Route numbers as the TTC writes them by day: "1", "501".
    var chosen: Set<String> = []

    var isEmpty: Bool { chosen.isEmpty }
    /// What the planner leaves out. A Blue Night streetcar runs on the same street as its day route: 301 for 501.
    var routes: Set<String> { chosen.union(chosen.filter { $0.count == 3 && $0.hasPrefix("5") }.map { "3" + $0.dropFirst() }.filter(Route.isStreetcar)) }
    var rail: Set<TransitLine> { Set(chosen.compactMap(TransitLine.init)) }

    private var sorted: [String] { chosen.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) } }
    private static func name(_ route: String) -> String { (TransitLine(rawValue: route) == nil ? "Streetcar " : "Line ") + route }

    /// On the button in the trip form.
    var title: String { chosen.count > 1 ? "Avoiding \(chosen.count) Lines" : sorted.first.map { "Avoiding " + Self.name($0) } ?? "Avoid Lines" }
    /// After "No trip": " without Line 1 or Streetcar 501". Empty when nothing is avoided.
    var without: String {
        let names = sorted.map(Self.name)
        guard let last = names.last else { return "" }
        return " without " + (names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " or " + last)
    }

    /// The day streetcars to choose from. The map draws some in several pieces, "501", "501-2", so each number comes once.
    static func streetcars(_ pieces: [StreetcarRoute]) -> [(route: String, name: String)] {
        pieces.filter { Int($0.id) != nil }.map { (route: $0.id, name: $0.name) }.sorted { $0.route < $1.route }
    }
}
