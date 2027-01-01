import Foundation

/// Which of two published files is newer. Later service wins. The City also corrects a timetable already out, and then the
/// later publishing date wins.
struct FileVersion: Comparable, Sendable {
    let from: String, published: String
    static func < (a: Self, b: Self) -> Bool { (a.from, a.published) < (b.from, b.published) }
}

/// A file made from the City's timetable. It holds the timetable running now and, for its last days, the next one too.
protocol CityFile: Sendable {
    /// Reads a file, and refuses one that is damaged or would show something wrong.
    init(checking data: Data, now: Date) throws
    var version: FileVersion { get }
}

enum CityFileProblem: Error, Equatable { case empty, dates, stops, routes, night, lines, services, pattern(Int) }

/// Bus and streetcar stops, route names, Blue Night stops and streetcar lines, as they are in one published timetable.
struct SurfaceNetwork: Sendable {
    let version: FileVersion
    let stops: [Stop]
    let routeNames: [String: String]
    let night: NightNetwork
    let streetcars: [StreetcarRoute]
}

/// surface.json, made by Tools/refresh.py.
struct SurfaceFile: CityFile {
    private struct File: Decodable { let periods: [Period] }
    private struct Period: Decodable {
        struct Line: Decodable { let name: String; let path: [[Double]] }
        let from: String, to: String, published: String?
        let stops: [Stop.Row], routes: [String: String], night: [NightNetwork.Row], streetcars: [String: Line]
    }
    private let periods: [SurfaceNetwork]
    var version: FileVersion { periods.last!.version }

    init(checking data: Data, now: Date) throws {
        let file = try JSONDecoder().decode(File.self, from: data).periods
        try Timetable.checkDates(file.map { ($0.from, $0.to) }, now: now)
        periods = try file.map { period in
            let stops = period.stops.map(\.stop), poles = Set(stops.map(\.code))
            func near(_ places: some Sequence<Coordinate>) -> Bool { places.allSatisfy { (43...44.5).contains($0.lat) && (-80.5...(-78.5)).contains($0.lon) } }
            guard stops.count > 5000, poles.count == stops.count, Set(stops.map { $0.feedID(.new) }).count == stops.count,
                  near(stops.lazy.map(\.coordinate)) else { throw CityFileProblem.stops }
            guard period.routes.count > 100, !period.routes.values.contains("") else { throw CityFileProblem.routes }
            guard Set(period.night.map(\.route)).count > 20, period.night.allSatisfy({ !$0.poles.isEmpty && poles.isSuperset(of: $0.poles) })
            else { throw CityFileProblem.night }
            guard !period.streetcars.isEmpty, period.streetcars.values.allSatisfy({ line in
                line.path.count > 1 && line.path.allSatisfy { $0.count == 2 } && near(line.path.lazy.map { Coordinate(lat: $0[0], lon: $0[1]) })
            }) else { throw CityFileProblem.lines }
            return SurfaceNetwork(
                version: FileVersion(from: period.from, published: period.published ?? ""), stops: stops, routeNames: period.routes,
                night: NightNetwork(period.night, stops: stops),
                streetcars: period.streetcars.map { StreetcarRoute(id: $0.key, name: $0.value.name, path: $0.value.path.map { Coordinate(lat: $0[0], lon: $0[1]) }) }
                    .sorted { $0.id < $1.id })
        }
    }

    /// The one in use on a day. Before the first begins, that one; after the last ends, still that one, because stops do not vanish.
    func network(on now: Date) -> SurfaceNetwork {
        let today = Timetable.day(now)
        return periods.last { $0.version.from <= today } ?? periods[0]
    }
}

/// Keeps the newest good copy of a city file on the phone. The one inside the app always remains as the fallback.
struct CityStore<File: CityFile>: Sendable {
    let file: URL

    init(_ name: String, in folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) {
        file = folder.appendingPathComponent(name)
    }

    func load(bundled: Data?, now: Date) -> File? {
        let inside = bundled.flatMap { try? File(checking: $0, now: now) }
        guard let data = try? Data(contentsOf: file), let saved = try? File(checking: data, now: now) else { return inside }
        // The same timetable in both: the app's copy, because a newer app may have read it better.
        return inside.map { saved.version > $0.version ? saved : $0 } ?? saved
    }

    /// Checks a download, then saves it. Throws, and changes nothing, if it is no good.
    func adopt(_ data: Data, now: Date) throws -> File {
        let new = try File(checking: data, now: now)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return new
    }
}
