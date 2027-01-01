import Foundation

/// Walking, as the planner estimates it. Streets are not straight, so a straight line counts for 1.3 times its length, at 4.5 km/h.
enum Walking {
    static func metres(_ straight: Double) -> Double { straight * 1.3 }
    static func seconds(_ straight: Double) -> Int32 { Int32((metres(straight) / 1.25).rounded()) }
    /// Between the street and a subway or LRT platform.
    static let stationSeconds: Int32 = 120
}

/// The timetable made ready for planning: every route in every direction, every stop, and which stops are a short walk apart.
/// Building it takes a moment, so it is kept between plans.
final class TripBoard: Sendable {
    struct Place: Sendable {
        /// Pole number, or the platform ID of a station.
        let code: String
        let name: String
        let coordinate: Coordinate?
        /// Set for subway and LRT platforms.
        let station: String?
        /// The station whose bus bay or streetcar platform this is.
        let bayOf: String?
        let stepFree: Bool
    }
    /// Trips of one route that call at the same stops, from one published timetable.
    struct Line: Sendable {
        let period: Int
        let route: String, sign: String
        /// Set for the subway and LRT.
        let rail: TransitLine?
        let stepFree: Bool
        /// Positions in `places`.
        let stops: [Int]
        let canBoard: [Bool], canLeave: [Bool]
        let runs: [[Int32]]
        let trips: [String: [TripTable.Trip]]
    }
    struct Link: Sendable {
        let to: Int
        /// Estimated length of the walk in metres. Zero between the platforms of one station.
        let metres: Double
        let walk: Int32
        /// Seconds from getting off one vehicle to getting on the next. More than the walk, because neither is ever on the dot.
        let gap: Int32
    }

    static let reach = 400.0
    /// Spare seconds at a change. Trains are frequent, so missing one matters less.
    static let spare: Int32 = 120, railSpare: Int32 = 60

    let periods: [FileVersion]
    let places: [Place]
    let lines: [Line]
    /// By place: where to walk to change. The first one is the place itself.
    let links: [[Link]]
    /// By place: every line that calls there, and where along it.
    let visits: [[(line: Int, index: Int)]]
    let number: [String: Int]
    private let grid: Grid

    init(_ periods: [TripTable.Period], stops: [Stop], network: TransitNetwork) {
        self.periods = periods.map { FileVersion(from: $0.from, published: $0.published) }
        let known = Dictionary(stops.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
        // Bays are named like "Kipling Station at Bus Bay 9". The TTC's stop names still use two stations' old names.
        let bays = network.stationNames.flatMap { name in [name, TransitNetwork.formerNames[name]].compactMap { $0 }.map { (prefix: $0 + " Station", station: name) } }
        var number: [String: Int] = [:], places: [Place] = [], lines: [Line] = []
        for (k, period) in periods.enumerated() {
            let index = zip(period.stops, period.access).map { code, access in
                if let have = number[code] { return have }
                let station = network.station(platform: code), stop = known[code], name = station ?? stop?.name ?? "Stop \(code)"
                number[code] = places.count
                places.append(Place(code: code, name: name, coordinate: station.flatMap { network.stations[$0] } ?? stop?.coordinate, station: station,
                                    bayOf: station == nil ? bays.first { name.hasPrefix($0.prefix) }?.station : nil,
                                    stepFree: station.map { network.stepFree($0) == .yes } ?? (access == .yes)))
                return places.count - 1
            }
            for p in period.patterns {
                let rail = network.station(platform: period.stops[p.stops[0]]) == nil ? nil : TransitLine(rawValue: p.route)
                lines.append(Line(period: k, route: p.route, sign: p.sign, rail: rail,
                                  // The City's file marks every streetcar trip as not accessible. The TTC says otherwise: "Low-floor accessible
                                  // streetcars operate on Toronto's streets, serving all TTC streetcar routes" (ttc.ca, Riding the Streetcar,
                                  // checked 1 January 2027). Many streetcar stops are not accessible, and the file's marks for stops still count.
                                  stepFree: p.accessible || rail != nil || Route.isStreetcar(p.route), stops: p.stops.map { index[$0] },
                                  canBoard: p.stops.indices.map { !p.noBoarding.contains($0) && $0 < p.stops.count - 1 },
                                  canLeave: p.stops.indices.map { !p.noLeaving.contains($0) && $0 > 0 }, runs: p.runs, trips: p.trips))
            }
        }
        var visits = [[(line: Int, index: Int)]](repeating: [], count: places.count)
        for (k, line) in lines.enumerated() { for (i, stop) in line.stops.enumerated() { visits[stop].append((k, i)) } }
        let grid = Grid(places.map(\.coordinate))
        links = places.indices.map { here in
            let place = places[here]
            var made = [Link(to: here, metres: 0, walk: 0, gap: place.station == nil ? Self.spare : Self.railSpare)]
            guard let coordinate = place.coordinate else { return made }
            for (there, straight) in grid.near(coordinate, within: Self.reach) where there != here {
                if let station = place.station, station == places[there].station {
                    // Across the platform or between lines. The walk between lines already leaves time to spare.
                    let sameLine = Set(visits[here].map { lines[$0.line].route }) == Set(visits[there].map { lines[$0.line].route })
                    let walk = Int32((sameLine ? 2 : network.transferWalk(at: station)) * 60)
                    made.append(Link(to: there, metres: 0, walk: walk, gap: walk))
                } else {
                    let doors = Int32((place.station == nil ? 0 : 1) + (places[there].station == nil ? 0 : 1))
                    let walk = Walking.seconds(straight) + doors * Walking.stationSeconds
                    made.append(Link(to: there, metres: Walking.metres(straight), walk: walk, gap: walk + (places[there].station == nil ? Self.spare : Self.railSpare)))
                }
            }
            return made
        }
        (self.number, self.places, self.lines, self.visits, self.grid) = (number, places, lines, visits, grid)
    }

    /// Stops and stations within a straight distance in metres.
    func near(_ here: Coordinate, within reach: Double) -> [(place: Int, straight: Double)] { grid.near(here, within: reach) }

    /// Squares of about 400 metres, so that looking around one place does not go through all 9,000.
    private struct Grid: Sendable {
        private static let side = 0.004
        private struct Square: Hashable { let x: Int, y: Int }
        private var squares: [Square: [(Int, Coordinate)]] = [:]

        private static func square(_ c: Coordinate) -> Square { Square(x: Int((c.lon / side).rounded(.down)), y: Int((c.lat / side).rounded(.down))) }

        init(_ places: [Coordinate?]) {
            for (i, place) in places.enumerated() { if let place { squares[Self.square(place), default: []].append((i, place)) } }
        }

        func near(_ here: Coordinate, within reach: Double) -> [(place: Int, straight: Double)] {
            let middle = Self.square(here)
            // A degree of longitude is about 80 km in Toronto, and one of latitude 111 km.
            let wide = Int((reach / (Self.side * 78_000)).rounded(.up)), high = Int((reach / (Self.side * 111_000)).rounded(.up))
            var found: [(place: Int, straight: Double)] = []
            for x in middle.x - wide...middle.x + wide {
                for y in middle.y - high...middle.y + high {
                    for (i, place) in squares[Square(x: x, y: y)] ?? [] {
                        let straight = here.distance(to: place)
                        if straight <= reach { found.append((i, straight)) }
                    }
                }
            }
            return found
        }
    }
}
