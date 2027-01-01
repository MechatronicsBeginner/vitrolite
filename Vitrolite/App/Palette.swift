import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    /// The fixed red of tiles and markers. Text and buttons use the accent colour instead, which adapts to dark mode.
    static let streetcar = UIColor(hex: Contrast.streetcar)
    static let trim = UIColor(hex: Contrast.trim)
    static let bus = UIColor(hex: Contrast.bus)
    static let live = adaptive(Contrast.live), warning = adaptive(Contrast.warning)
    private static func adaptive(_ pair: (light: UInt32, dark: UInt32)) -> UIColor {
        UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? pair.dark : pair.light) }
    }
    /// Edges of lines and trains: near-black would vanish on a dark background.
    static func outline(dark: Bool) -> UIColor { dark ? UIColor(hex: 0xE8E2E3) : .trim }
}

extension Color {
    static let streetcar = Color(uiColor: .streetcar)
    static let trim = Color(uiColor: .trim)
}

extension LinePalette {
    func fill(_ line: TransitLine) -> UIColor { UIColor(hex: fillHex(line)) }
    func color(_ line: TransitLine) -> Color { Color(uiColor: fill(line)) }
    func textColor(_ line: TransitLine) -> Color { Color(uiColor: UIColor(hex: textHex(line))) }
}
