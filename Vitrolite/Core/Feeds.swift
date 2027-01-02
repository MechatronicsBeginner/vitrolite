import Foundation

/// A bus or streetcar with a real GPS position.
struct Vehicle: Identifiable, Hashable, Sendable {
    var id: String
    var route: String
    var coordinate: Coordinate
    var bearing: Double?
    var seen: Date
    var occupancy: Int?

    var isStreetcar: Bool { Route.isStreetcar(route) }

    var room: String? {
        guard let occupancy else { return nil }
        let words = ["Empty", "Many seats", "Few seats", "Standing room", "Very crowded", "Full"]
        return words.indices.contains(occupancy) ? words[occupancy] : nil
    }
}

enum Route {
    /// 501 to 512 by day, 301 to 312 overnight.
    static func isStreetcar(_ route: String) -> Bool {
        guard let n = Int(route) else { return false }
        return (501...512).contains(n) || [301, 303, 304, 305, 306, 310, 311, 312].contains(n)
    }
}

/// A predicted bus or streetcar arrival at a stop.
struct Arrival: Hashable, Sendable {
    var route: String
    var time: Date
    var vehicle: String

    func minutes(from now: Date) -> Int { max(0, Int(time.timeIntervalSince(now) / 60)) }
}

struct ServiceAlert: Identifiable, Hashable, Sendable {
    var id: String
    var routes: [String]
    /// Platform or stop IDs.
    var stops: [String] = []
    var effect: String
    var title: String
    var detail: String
    /// When it applies. Empty means always.
    var periods: [Period] = []
    struct Period: Hashable, Sendable {
        let start: Date
        /// Nil when the TTC gives no end.
        let end: Date?
    }

    /// The TTC's surveys and news, which change nothing about a trip.
    static let noEffect = "Information"

    func isActive(at time: Date) -> Bool { periods.isEmpty || periods.contains { $0.start <= time && time <= $0.end ?? .distantFuture } }
    func affects(_ line: TransitLine) -> Bool { routes.contains(line.rawValue) }
    /// Subway, LRT or streetcar, as opposed to one of about 200 bus routes.
    var isRail: Bool { routes.contains { TransitLine(rawValue: $0) != nil || Route.isStreetcar($0) } }
}

extension Sequence<ServiceAlert> {
    /// The ones that stop a trip before the ones that only change it. Otherwise in the TTC's order.
    var worstFirst: [ServiceAlert] {
        let order = ["No service", "Reduced service", "Delays", "Detour", "Stop moved", "Changed service"]
        func rank(_ alert: ServiceAlert) -> Int { order.firstIndex(of: alert.effect) ?? order.count }
        return enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
}

/// Decoders for the three GTFS-Realtime feeds the TTC publishes.
enum GTFSRealtime {
    static func vehicles(_ data: Data) throws -> [Vehicle] {
        var list: [Vehicle] = []
        try entities(data, field: 4) { entity, _ in
            var id = "", route = "", lat: Double?, lon: Double?, bearing: Double?, seen = 0, occupancy: Int?
            try entity.forEach { field, value in
                switch field {
                case 1: route = try trip(value).route
                case 2: try value.message?.forEach { f, v in
                    if f == 1 { lat = v.double }
                    if f == 2 { lon = v.double }
                    if f == 3 { bearing = v.double }
                }
                case 5: seen = value.int
                case 8: try value.message?.forEach { f, v in if f == 1 { id = v.string } }
                case 9: occupancy = value.int
                default: break
                }
            }
            // No route means parked in a yard.
            guard let lat, let lon, !route.isEmpty else { return }
            list.append(Vehicle(id: id, route: route, coordinate: Coordinate(lat: lat, lon: lon), bearing: bearing,
                                seen: Date(timeIntervalSince1970: Double(seen)), occupancy: occupancy))
        }
        return list
    }

    /// Predicted bus and streetcar trips. `StopNumbers` turns them into arrivals at a stop.
    static func surfaceTrips(_ data: Data) throws -> [SurfaceTrip] {
        var list: [SurfaceTrip] = []
        try trips(data) { list.append(SurfaceTrip(route: $0, vehicle: $1, calls: $2)) }
        return list
    }

    /// Predicted subway and LRT times by platform, and the time the TTC made them.
    struct Subway: Sendable { var made: Date, times: [String: [Date]] }

    /// Past times are dropped, because a line can be stuck on an old day. Some trains list a platform twice; the first time counts.
    static func subway(_ data: Data, now: Date) throws -> Subway {
        var made = 0, times: [String: [Date]] = [:]
        try ProtobufMessage(data).forEach { field, value in
            if field == 1 { try value.message?.forEach { f, v in if f == 3 { made = v.int } } }
        }
        try trips(data) { _, _, calls in
            let ahead = calls.filter { $0.time > now.addingTimeInterval(-30) }.map { ($0.stop, $0.time) }
            for (stop, time) in Dictionary(ahead, uniquingKeysWith: min) { times[stop, default: []].append(time) }
        }
        return Subway(made: Date(timeIntervalSince1970: Double(made)), times: times.mapValues { $0.sorted() })
    }

    private static func trips(_ data: Data, _ each: (_ route: String, _ vehicle: String, _ calls: [(stop: String, time: Date)]) -> Void) throws {
        try entities(data, field: 3) { entity, _ in
            var route = "", vehicle = "", calls: [(stop: String, time: Date)] = []
            try entity.forEach { field, value in
                switch field {
                case 1: route = try trip(value).route
                case 3: try value.message?.forEach { f, v in if f == 1 { vehicle = v.string } }
                case 2:
                    var stop = "", arrival = 0, departure = 0, relationship = 0
                    try value.message?.forEach { f, v in
                        switch f {
                        case 2: arrival = try time(v)
                        case 3: departure = try time(v)
                        case 4: stop = v.string
                        case 5: relationship = v.int
                        default: break
                        }
                    }
                    let when = arrival != 0 ? arrival : departure
                    // 1 is a skipped stop, 2 means no data.
                    if !stop.isEmpty, when != 0, relationship != 1, relationship != 2 { calls.append((stop, Date(timeIntervalSince1970: Double(when)))) }
                default: break
                }
            }
            each(route, vehicle, calls)
        }
    }

    /// Alerts in effect at `now`, in English where there is a choice.
    static func alerts(_ data: Data, now: Date) throws -> [ServiceAlert] { try allAlerts(data).filter { $0.isActive(at: now) } }

    /// Also the ones that have not begun, for planning ahead.
    static func allAlerts(_ data: Data) throws -> [ServiceAlert] {
        let effects = [1: "No service", 2: "Reduced service", 3: "Delays", 4: "Detour", 5: "Extra service",
                       6: "Changed service", 9: "Stop moved", 10: ServiceAlert.noEffect, 11: "Accessibility"]
        var list: [ServiceAlert] = []
        try entities(data, field: 5) { entity, id in
            var alert = ServiceAlert(id: id, routes: [], effect: "Notice", title: "", detail: "")
            try entity.forEach { field, value in
                switch field {
                case 1:
                    var start = 0, end: Int?
                    try value.message?.forEach { f, v in
                        if f == 1 { start = v.int }
                        if f == 2, v.int != 0 { end = v.int }
                    }
                    alert.periods.append(.init(start: Date(timeIntervalSince1970: Double(start)), end: end.map { Date(timeIntervalSince1970: Double($0)) }))
                case 5: try value.message?.forEach { f, v in
                    if f == 2, !alert.routes.contains(v.string) { alert.routes.append(v.string) }
                    if f == 5, !alert.stops.contains(v.string) { alert.stops.append(v.string) }
                }
                case 7: alert.effect = effects[value.int] ?? "Notice"
                case 10: alert.title = try translation(value)
                case 11: alert.detail = try translation(value)
                default: break
                }
            }
            if !alert.title.isEmpty { list.append(alert) }
        }
        return list
    }

    // MARK: Pieces

    private static func entities(_ data: Data, field wanted: Int, _ each: (ProtobufMessage, String) throws -> Void) throws {
        // Every real feed has a header. An empty answer must not pass for "no alerts".
        var hasHeader = false
        try ProtobufMessage(data).forEach { field, value in
            if field == 1 { hasHeader = true }
            guard field == 2, let entity = value.message else { return }
            var id = "", found: ProtobufMessage?
            try entity.forEach { f, v in
                if f == 1 { id = v.string }
                if f == wanted { found = v.message }
            }
            if let found { try each(found, id) }
        }
        guard hasHeader else { throw ProtobufError.truncated }
    }

    private static func trip(_ value: ProtobufMessage.Value) throws -> (id: String, route: String) {
        var id = "", route = ""
        try value.message?.forEach { f, v in
            if f == 1 { id = v.string }
            if f == 5 { route = v.string }
        }
        return (id, route)
    }

    private static func time(_ value: ProtobufMessage.Value) throws -> Int {
        var time = 0
        try value.message?.forEach { f, v in if f == 2 { time = v.int } }
        return time
    }

    private static func translation(_ value: ProtobufMessage.Value) throws -> String {
        var first = "", english = ""
        try value.message?.forEach { f, v in
            guard f == 1 else { return }
            var text = "", language = ""
            try v.message?.forEach { g, w in
                if g == 1 { text = w.string }
                if g == 2 { language = w.string }
            }
            if first.isEmpty { first = text }
            if language.hasPrefix("en") { english = text }
        }
        return english.isEmpty ? first : english
    }
}
