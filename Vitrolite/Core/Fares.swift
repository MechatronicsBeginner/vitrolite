import Foundation

/// Who is paying. The TTC sets the price by age, or by the Fair Pass discount.
enum Rider: String, CaseIterable, Identifiable, Codable, Sendable {
    case adult, youth, senior, fairPass, child
    var id: String { rawValue }
    var label: String {
        switch self {
        case .adult: "Adult"
        case .youth: "Youth, 13 to 19"
        case .senior: "Senior, 65 and Over"
        case .fairPass: "Fair Pass"
        case .child: "Child, 12 and Under"
        }
    }
}

enum Payment: CaseIterable, Sendable {
    case presto, bankCard, cash
    var label: String {
        switch self {
        case .presto: "PRESTO Card"
        case .bankCard: "Debit or Credit Card"
        case .cash: "Cash"
        }
    }
}

/// TTC prices, in cents. They are typed in, not live: when the TTC changes one, change it here with the date.
enum TTCFare {
    static let source = URL(string: "https://www.ttc.ca/Fares-and-passes")!
    /// When the prices and rules here were last compared with `source`.
    static let checked = "January 1, 2027"
    /// Taps within this long of the first one are not charged again. Cash has no such window, but its paper transfer covers one continuous trip.
    static let transferWindow: TimeInterval = 2 * 3600

    static func cents(_ rider: Rider, _ payment: Payment) -> Int {
        switch (rider, payment) {
        case (.child, _): 0
        case (_, .bankCard): 330 // always the adult price
        case (.adult, .presto): 330
        case (.adult, .cash), (.fairPass, .cash): 335
        case (.youth, .presto): 235
        case (.youth, .cash): 240
        case (.senior, .presto): 225
        case (.senior, .cash): 230
        case (.fairPass, .presto): 210
        }
    }
    static func text(_ cents: Int) -> String { String(format: "$%d.%02d", cents / 100, cents % 100) }
}

extension Journey {
    /// The most fares this trip can cost by card. It counts a tap wherever one may be needed, because the data does not say
    /// which stations let you change from a bus without tapping. So a second fare here is possible, not certain.
    var mostFares: Int {
        var clock = leaves, windowStart: Date?, fares = 0
        // Changing between trains inside one station needs no tap.
        var insideStation = false
        for step in steps {
            switch step {
            case .walk(let walk):
                clock += walk.seconds
                if !walk.withinStation { insideStation = false }
            case .ride(let ride):
                let onRails = ride.line != nil
                if !(onRails && insideStation) {
                    // Stations are tapped on the way in, before the wait. Buses and streetcars are tapped on board.
                    let tap = onRails ? min(clock, ride.from.time) : ride.from.time
                    if windowStart.map({ tap.timeIntervalSince($0) > TTCFare.transferWindow }) ?? true { (windowStart, fares) = (tap, fares + 1) }
                }
                insideStation = onRails
                clock = ride.to.time
            }
        }
        return fares
    }

    /// Such as "$3.30 with PRESTO". Nil for a trip on foot.
    func fareText(_ rider: Rider) -> String? {
        let fares = mostFares
        guard fares > 0 else { return nil }
        guard rider != .child else { return "Free for children 12 and under" }
        let one = TTCFare.cents(rider, .presto)
        return fares == 1 ? "\(TTCFare.text(one)) with PRESTO"
            : "\(TTCFare.text(one)) with PRESTO, or up to \(TTCFare.text(one * fares)) if you tap again after two hours"
    }
}
