import Foundation

/// Line colours as plain numbers, so a test can measure their contrast. The safe set was chosen by
/// measuring how far apart the five colours stay under simulated red, green and blue colour blindness.
enum LinePalette: String, Codable, CaseIterable, Identifiable {
    // These strings are saved on the phone. Change `label`, not them.
    case standard = "Standard", safe = "Colour-blind safe"
    var id: String { rawValue }
    var label: String { self == .standard ? "Standard" : "Colour-Blind Safe" }

    func fillHex(_ line: TransitLine) -> UInt32 {
        switch (self, line) {
        case (.standard, .one): 0xF8C300
        case (.standard, .two): 0x00853A
        case (.standard, .four): 0xA21A68
        case (.standard, .five): 0xDF7A1C
        case (.standard, .six): 0x9A9A9A
        case (.safe, .one): 0xFFE36E
        case (.safe, .two): 0x1F7A8C
        case (.safe, .four): 0x3B0F4F
        case (.safe, .five): 0xE4572E
        case (.safe, .six): 0xA9B8C2
        }
    }
    func textHex(_ line: TransitLine) -> UInt32 { line == .two || line == .four ? 0xFFFFFF : Contrast.trim }
}

enum Contrast {
    static let trim: UInt32 = 0x1C1516, streetcar: UInt32 = 0xC4122F
    /// Buses in trip plans, with white numbers.
    static let bus: UInt32 = 0x1F5FD0

    /// Words that say a time is live, and warnings, each for light and for dark backgrounds. An icon and a word always say the same thing.
    static let live: (light: UInt32, dark: UInt32) = (0x17702F, 0x4ADE80), warning: (light: UInt32, dark: UInt32) = (0x934600, 0xFFB340)

    /// WCAG contrast ratio, 1 to 21. Apple asks for 4.5 for text up to 17 points, and 3 for larger or bold text.
    static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        func light(_ hex: UInt32) -> Double {
            let parts = [hex >> 16 & 255, hex >> 8 & 255, hex & 255].map { part -> Double in
                let c = Double(part) / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
