import Foundation

enum Clock {
    private static let toronto: Date.FormatStyle = {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = TimeZone(identifier: "America/Toronto") ?? .current
        return style
    }()
    static func text(_ date: Date) -> String { date.formatted(toronto) }
    /// "3:00 AM" for today, and "Jan 5, 3:00 AM" for any other day.
    static func moment(_ date: Date, now: Date) -> String {
        guard AlertWatch.calendar.isDate(date, inSameDayAs: now) == false else { return text(date) }
        var style = Date.FormatStyle().month(.abbreviated).day()
        style.timeZone = toronto.timeZone
        return date.formatted(style) + ", " + text(date)
    }
    /// "8:42", for times in the next hour or so where the space is small. A phone set to 24 hours keeps its own style.
    static func short(_ date: Date) -> String {
        var style = Date.FormatStyle().hour(.defaultDigits(amPM: .omitted)).minute()
        style.timeZone = toronto.timeZone
        // Without AM or PM, Apple writes "08:42" even where the full time is "8:42 AM".
        let short = date.formatted(style)
        return short.hasPrefix("0") && !text(date).hasPrefix("0") ? String(short.dropFirst()) : short
    }
    /// Such as "February 13, 2027".
    static func day(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = toronto.timeZone
        return date.formatted(style)
    }
}
