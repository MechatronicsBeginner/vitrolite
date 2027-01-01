import UIKit

/// What a marker looks like. Equal styles share one drawn image.
enum MarkerStyle: Hashable {
    case station(radius: Int, label: String?, selected: Bool, dark: Bool)
    case train(line: TransitLine, palette: LinePalette, heading: Int, selected: Bool)
    case vehicle(route: String, streetcar: Bool, bearing: Int?)
    case vehicleDot(streetcar: Bool)
    case stop(selected: Bool)
    case bikes(Int)
    case bikeDot(empty: Bool)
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
        case .train(let line, let palette, let heading, let selected): train(palette.fill(line), heading, selected)
        case .vehicle(let route, let streetcar, let bearing): vehicle(route, streetcar, bearing)
        case .vehicleDot(let streetcar): dot(radius: streetcar ? 4 : 3, fill: streetcar ? .streetcar : .trim, size: 28) // 28 points is Apple's smallest tappable size
        case .stop(let selected): stop(selected)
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

    private static func train(_ fill: UIColor, _ heading: Int, _ selected: Bool) -> Drawing {
        let box: CGFloat = 40, angle = CGFloat(heading) * .pi / 180
        // Trains keep right, so the two directions never sit on top of each other.
        return draw(box, box, offset: CGPoint(x: cos(angle) * 5, y: sin(angle) * 5)) { context in
            context.translateBy(x: box / 2, y: box / 2)
            context.rotate(by: angle)
            context.scaleBy(x: selected ? 1.5 : 1, y: selected ? 1.5 : 1)
            let body = UIBezierPath() // points up, which is north
            body.move(to: CGPoint(x: -4.5, y: 9))
            body.addLine(to: CGPoint(x: -4.5, y: -4))
            body.addQuadCurve(to: CGPoint(x: 0, y: -10), controlPoint: CGPoint(x: -4, y: -10))
            body.addQuadCurve(to: CGPoint(x: 4.5, y: -4), controlPoint: CGPoint(x: 4, y: -10))
            body.addLine(to: CGPoint(x: 4.5, y: 9))
            body.close()
            body.lineJoinStyle = .round
            UIColor.white.setStroke()
            body.lineWidth = 5
            body.stroke()
            UIColor.trim.setStroke()
            body.lineWidth = 2.5
            body.stroke()
            fill.setFill()
            body.fill()
        }
    }

    private static func vehicle(_ route: String, _ streetcar: Bool, _ bearing: Int?) -> Drawing {
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: UIColor.white]
        let text = NSString(string: route), size = text.size(withAttributes: attributes), fill: UIColor = streetcar ? .streetcar : .trim
        let box = size.width + 30, center = CGPoint(x: box / 2, y: box / 2)
        return draw(box, box) { context in
            if let bearing {
                context.saveGState()
                context.translateBy(x: center.x, y: center.y)
                context.rotate(by: CGFloat(bearing) * .pi / 180)
                let arrow = UIBezierPath()
                arrow.move(to: CGPoint(x: 0, y: -box / 2 + 1))
                arrow.addLine(to: CGPoint(x: 6, y: -8))
                arrow.addLine(to: CGPoint(x: -6, y: -8))
                arrow.close()
                fill.setFill()
                arrow.fill()
                context.restoreGState()
            }
            let pill = CGRect(x: center.x - size.width / 2 - 5, y: center.y - 8.5, width: size.width + 10, height: 17)
            let path = UIBezierPath(roundedRect: pill, cornerRadius: streetcar ? 8.5 : 3)
            fill.setFill()
            path.fill()
            path.lineWidth = 1.5
            UIColor.white.setStroke()
            path.stroke()
            text.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attributes)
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
