import Foundation

/// What a moving marker is. The picture is one of Apple's own symbols, used on the map and in its layer menu.
enum VehicleKind: Hashable, Sendable {
    case train, streetcar, bus

    var symbol: String {
        switch self {
        case .train: "tram.fill.tunnel"
        case .streetcar: "lightrail.fill"
        case .bus: "bus.fill"
        }
    }

    /// Pictures need room. Further out a vehicle is only a small arrowhead, or a dot if its direction is unknown.
    static func showsPicture(zoom: Double, selected: Bool) -> Bool { selected || zoom > 13 }
}

/// Where a badge's edge is, so its direction pointer can sit there at any angle.
enum Badge {
    /// Distance from the middle of a rounded rectangle to its edge. 0 degrees is up, and angles run clockwise.
    static func edge(width: Double, height: Double, corner: Double, degrees: Double) -> Double {
        let angle = degrees * .pi / 180, x = abs(sin(angle)), y = abs(cos(angle))
        /// Negative inside the shape, positive outside.
        func outside(_ distance: Double) -> Double {
            let dx = distance * x - (width / 2 - corner), dy = distance * y - (height / 2 - corner)
            return hypot(max(dx, 0), max(dy, 0)) + min(max(dx, dy), 0) - corner
        }
        var low = 0.0, high = hypot(width, height) / 2
        for _ in 0..<20 {
            let middle = (low + high) / 2
            if outside(middle) < 0 { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }
}
