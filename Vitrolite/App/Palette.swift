import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    static let streetcar = UIColor(hex: 0xC4122F)
    static let trim = UIColor(hex: 0x1C1516)
}

extension Color {
    static let streetcar = Color(uiColor: .streetcar)
    static let trim = Color(uiColor: .trim)
}

/// Line colours. The safe set was chosen by measuring how far apart the five
/// colours stay under simulated red, green and blue colour blindness.
enum LinePalette: String, Codable, CaseIterable, Identifiable {
    case standard = "Standard", safe = "Colour-blind safe"
    var id: String { rawValue }

    func fill(_ line: TransitLine) -> UIColor {
        switch (self, line) {
        case (.standard, .one): UIColor(hex: 0xF8C300)
        case (.standard, .two): UIColor(hex: 0x00853A)
        case (.standard, .four): UIColor(hex: 0xA21A68)
        case (.standard, .five): UIColor(hex: 0xDF7A1C)
        case (.standard, .six): UIColor(hex: 0x9A9A9A)
        case (.safe, .one): UIColor(hex: 0xFFE36E)
        case (.safe, .two): UIColor(hex: 0x1F7A8C)
        case (.safe, .four): UIColor(hex: 0x3B0F4F)
        case (.safe, .five): UIColor(hex: 0xE4572E)
        case (.safe, .six): UIColor(hex: 0xA9B8C2)
        }
    }
    func text(_ line: TransitLine) -> UIColor { line == .two || line == .four ? .white : .trim }

    func color(_ line: TransitLine) -> Color { Color(uiColor: fill(line)) }
    func textColor(_ line: TransitLine) -> Color { Color(uiColor: text(line)) }
}
