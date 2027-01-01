import UIKit

/// What a marker looks like. Equal styles share one drawn image.
enum MarkerStyle: Hashable {
    case station(radius: Int, label: String?, selected: Bool, dark: Bool)
    /// A picture and a line or route number, with a pointer on the edge for direction.
    case badge(VehicleKind, number: String, fill: UInt32, ink: UInt32, heading: Int?, selected: Bool)
    /// The same vehicle from further away.
    case arrowhead(VehicleKind, fill: UInt32, heading: Int?)
    case stop(selected: Bool)
    case bikes(Int)
    case bikeDot(empty: Bool)
    case tripPoint(TripFocus.Point.Kind, label: String?, dark: Bool)
}

/// Draws and remembers marker images.
@MainActor
enum MarkerArt {
    struct Drawing { let image: UIImage, offset: CGPoint }
    private static var cache: [MarkerStyle: Drawing] = [:]

    static func drawing(_ style: MarkerStyle) -> Drawing {
        if let known = cache[style] { return known }
        if cache.count > 1500 { cache.removeAll() }
        let made = make(style)
        cache[style] = made
        return made
    }

    private static func make(_ style: MarkerStyle) -> Drawing {
        switch style {
        case .station(let radius, let label, let selected, let dark): station(CGFloat(radius), label, selected, dark)
        case .badge(let kind, let number, let fill, let ink, let heading, let selected): badge(kind, number, UIColor(hex: fill), UIColor(hex: ink), heading, selected)
        case .arrowhead(let kind, let fill, let heading): arrowhead(kind, UIColor(hex: fill), heading)
        case .stop(let selected): stop(selected)
        case .tripPoint(let kind, let label, let dark): tripPoint(kind, label, dark)
        case .bikes(let count): bikes(count)
        case .bikeDot(let empty): dot(radius: 3.5, fill: empty ? .gray : UIColor(hex: 0x1F7A8C), size: 28)
        }
    }

    private static func draw(_ width: CGFloat, _ height: CGFloat, offset: CGPoint = .zero, _ body: (CGContext) -> Void) -> Drawing {
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { body($0.cgContext) }
        return Drawing(image: image, offset: offset)
    }

    private static func circle(_ center: CGPoint, _ radius: CGFloat, fill: UIColor, stroke: UIColor, width: CGFloat) {
        let path = UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        fill.setFill()
        path.fill()
        path.lineWidth = width
        stroke.setStroke()
        path.stroke()
    }

    private static func dot(radius: CGFloat, fill: UIColor, size: CGFloat) -> Drawing {
        draw(size, size) { _ in circle(CGPoint(x: size / 2, y: size / 2), radius, fill: fill, stroke: .white, width: 1.5) }
    }

    private static func station(_ radius: CGFloat, _ label: String?, _ selected: Bool, _ dark: Bool) -> Drawing {
        let box: CGFloat = 34, center = CGPoint(x: box / 2, y: box / 2), r = selected ? radius + 5 : radius
        guard let label else {
            return draw(box, box) { _ in circle(center, r, fill: .white, stroke: .trim, width: selected ? 5 : 2) }
        }
        let font = UIFont.systemFont(ofSize: selected ? 16 : 13, weight: .semibold)
        let halo: [NSAttributedString.Key: Any] = [.font: font, .strokeColor: dark ? UIColor.black : UIColor.white, .strokeWidth: 28, .foregroundColor: UIColor.clear]
        let ink: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: dark ? UIColor.white : UIColor.trim]
        let text = NSString(string: label), size = text.size(withAttributes: ink), left = center.x + r + 5
        let width = left + size.width + 5
        // The dot, not the middle of the image, must sit on the station.
        return draw(width, box, offset: CGPoint(x: width / 2 - center.x, y: 0)) { _ in
            circle(center, r, fill: .white, stroke: .trim, width: selected ? 5 : 2)
            let at = CGPoint(x: left, y: (box - size.height) / 2)
            text.draw(at: at, withAttributes: halo)
            text.draw(at: at, withAttributes: ink)
        }
    }

    /// A planned trip's start, changes and end. Each has its own shape and picture, so they do not differ by colour alone.
    private static func tripPoint(_ kind: TripFocus.Point.Kind, _ label: String?, _ dark: Bool) -> Drawing {
        let picture: String? = switch kind {
        case .start: "figure.walk"
        case .change: "arrow.left.arrow.right"
        case .end: "flag.checkered"
        case .board, .leave: nil
        }
        let radius: CGFloat = picture == nil ? 6 : kind == .change ? 11 : 15, filled = kind == .end
        let font = UIFont.systemFont(ofSize: picture == nil ? 13 : 15, weight: .bold)
        let halo: [NSAttributedString.Key: Any] = [.font: font, .strokeColor: dark ? UIColor.black : UIColor.white, .strokeWidth: 30, .foregroundColor: UIColor.clear]
        let ink: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: dark ? UIColor.white : UIColor.trim]
        let text = NSString(string: label ?? ""), size = label == nil ? .zero : text.size(withAttributes: ink)
        // The mark stays in the middle of the image. Names go under the two ends and over the changes, which keeps them apart.
        let half = max(radius + 4, 16) + size.height + 2, above = kind == .change || kind == .board
        let width = max(size.width + 8, 36), center = CGPoint(x: width / 2, y: half)
        return draw(width, half * 2) { _ in
            circle(center, radius + 1.5, fill: .white, stroke: .white, width: 3)
            circle(center, radius, fill: filled ? .trim : .white, stroke: .trim, width: 2.5)
            if let picture, let symbol = UIImage(systemName: picture, withConfiguration: UIImage.SymbolConfiguration(pointSize: radius * 1.05, weight: .bold))?
                .withTintColor(filled ? .white : .trim, renderingMode: .alwaysOriginal) {
                symbol.draw(at: CGPoint(x: center.x - symbol.size.width / 2, y: center.y - symbol.size.height / 2))
            }
            let at = CGPoint(x: (width - size.width) / 2, y: above ? center.y - radius - 4 - size.height : center.y + radius + 4)
            text.draw(at: at, withAttributes: halo)
            text.draw(at: at, withAttributes: ink)
        }
    }

    /// Trains keep right, so the two directions never sit on top of each other.
    private static func keepRight(_ kind: VehicleKind, _ heading: Int?, by distance: CGFloat) -> CGPoint {
        guard kind == .train, let heading else { return .zero }
        let angle = CGFloat(heading) * .pi / 180
        return CGPoint(x: cos(angle) * distance, y: sin(angle) * distance)
    }

    /// A triangle pointing up, which is north, with its tip at `tip` and its base on `base`.
    private static func triangle(tip: CGFloat, base: CGFloat, half: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 0, y: tip))
        path.addLine(to: CGPoint(x: half, y: base))
        path.addLine(to: CGPoint(x: -half, y: base))
        path.close()
        path.lineJoinStyle = .round
        return path
    }

    /// The outline goes under every fill, so a badge and its pointer read as one shape.
    private static func badge(_ kind: VehicleKind, _ number: String, _ fill: UIColor, _ ink: UIColor, _ heading: Int?, _ selected: Bool) -> Drawing {
        let scale: CGFloat = selected ? 1.35 : 1
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11 * scale, weight: .bold), .foregroundColor: ink]
        let text = NSString(string: number), size = text.size(withAttributes: attributes)
        let symbol = UIImage(systemName: kind.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12 * scale, weight: .semibold))?
            .withTintColor(ink, renderingMode: .alwaysOriginal)
        let picture = symbol?.size ?? .zero, gap = 2 * scale, height = 21 * scale
        let width = picture.width + gap + size.width + 11 * scale
        let corner = kind == .bus ? 4 * scale : height / 2
        let box = (width * width + height * height).squareRoot() + 20 * scale, center = CGPoint(x: box / 2, y: box / 2)
        let arrow = heading.map { heading in
            let edge = CGFloat(Badge.edge(width: Double(width), height: Double(height), corner: Double(corner), degrees: Double(heading)))
            return triangle(tip: -edge - 7 * scale, base: -edge + 8 * scale, half: 8.5 * scale) // wide part hidden inside, or it sticks out at corners
        }
        return draw(box, box, offset: keepRight(kind, heading, by: height / 2)) { context in
            let body = UIBezierPath(roundedRect: CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height), cornerRadius: corner)
            func pointer(_ paint: (UIBezierPath) -> Void) {
                guard let heading, let arrow else { return }
                context.saveGState()
                context.translateBy(x: center.x, y: center.y)
                context.rotate(by: CGFloat(heading) * .pi / 180)
                paint(arrow)
                context.restoreGState()
            }
            func outline(_ color: UIColor, _ width: CGFloat) {
                color.setStroke()
                body.lineWidth = width
                body.stroke()
                pointer { $0.lineWidth = width; $0.stroke() }
            }
            if kind == .train { outline(.white, 5); outline(.trim, 2.5) } else { outline(.white, 3) }
            fill.setFill()
            pointer { $0.fill() }
            body.fill()
            let left = center.x - (picture.width + gap + size.width) / 2
            symbol?.draw(at: CGPoint(x: left, y: center.y - picture.height / 2))
            text.draw(at: CGPoint(x: left + picture.width + gap, y: center.y - size.height / 2), withAttributes: attributes)
        }
    }

    private static func arrowhead(_ kind: VehicleKind, _ fill: UIColor, _ heading: Int?) -> Drawing {
        let half: CGFloat = kind == .train ? 7 : kind == .streetcar ? 4.5 : 4, box: CGFloat = 32 // never under 28 points, Apple's smallest tappable size
        guard let heading else { return dot(radius: kind == .bus ? 3 : 4, fill: fill, size: box) }
        let path = triangle(tip: -half * 1.3, base: half, half: half)
        return draw(box, box, offset: keepRight(kind, heading, by: 5)) { context in
            context.translateBy(x: box / 2, y: box / 2)
            context.rotate(by: CGFloat(heading) * .pi / 180)
            func outline(_ color: UIColor, _ width: CGFloat) {
                color.setStroke()
                path.lineWidth = width
                path.stroke()
            }
            if kind == .train { outline(.white, 5); outline(.trim, 2.5) } else { outline(.white, 3) }
            fill.setFill()
            path.fill()
        }
    }

    private static func stop(_ selected: Bool) -> Drawing {
        let side: CGFloat = selected ? 18 : 12
        return draw(32, 32) { _ in
            let path = UIBezierPath(roundedRect: CGRect(x: 16 - side / 2, y: 16 - side / 2, width: side, height: side), cornerRadius: 2)
            UIColor.white.setFill()
            path.fill()
            path.lineWidth = selected ? 4 : 2.5
            UIColor.trim.setStroke()
            path.stroke()
        }
    }

    private static func bikes(_ count: Int) -> Drawing {
        draw(32, 32) { _ in
            circle(CGPoint(x: 16, y: 16), 12, fill: count == 0 ? .gray : UIColor(hex: 0x1F7A8C), stroke: .white, width: 2)
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: UIColor.white]
            let text = NSString(string: "\(count)"), size = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: 16 - size.width / 2, y: 16 - size.height / 2), withAttributes: attributes)
        }
    }
}
