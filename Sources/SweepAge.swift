import Foundation

/// How long a tab goes unviewed before `sweep` closes it, in whole hours: the sweep dial's scale, the stops it clicks
/// through and how the time is written. The scale is logarithmic, so an afternoon and a season both get room on it.
/// Below an hour is `everything`: every tab but the one on screen, whenever it was seen.
enum SweepAge {
    /// A week, until a sweep has been run with another time.
    static let standard = 7 * 24
    static let everything = 0
    static let range = everything...(365 * 24)
    /// The detents the dial clicks through and the arrow keys step between.
    static let stops = [everything, 1, 2, 4, 8, 12, 24, 48, 72, 96, 120, 168, 240, 336, 504, 720, 1440, 2160, 4320, 8760]
    /// The stops named around the dial.
    static let labeled = [everything, 1, 8, 24, 168, 720, 2160, 8760]
    /// How much of the dial lies between everything and an hour.
    private static let firstHour = 0.07

    /// Where `hours` sits on the dial, from 0 for everything through `firstHour` for an hour to 1 for a year. Ages
    /// under an hour fall between everything and an hour.
    static func position(_ hours: Double) -> Double {
        guard hours >= 1 else { return max(hours, 0) * firstHour }
        return firstHour + (1 - firstHour) * log(min(hours, Double(range.upperBound))) / log(Double(range.upperBound))
    }

    /// The time at `position` on the dial, snapped to the nearest stop.
    static func stop(at position: Double) -> Int {
        stops.min { abs(Self.position(Double($0)) - position) < abs(Self.position(Double($1)) - position) } ?? standard
    }

    /// The stop `steps` detents past `hours`. A time between stops, as typed after `sweep`, first goes to the stop
    /// beside it in that direction.
    static func step(_ hours: Int, by steps: Int) -> Int {
        guard steps != 0 else { return hours }
        if steps > 0 {
            let next = stops.firstIndex { $0 > hours } ?? stops.count - 1
            return stops[min(next + steps - 1, stops.count - 1)]
        }
        let previous = stops.lastIndex { $0 < hours } ?? 0
        return stops[max(previous + steps + 1, 0)]
    }

    /// The time typed after `sweep`: a bare number is days, as it always was; "12h", "2w", "3mo" and "1y" name
    /// other units, and "all" or 0 everything. Nil when the text names no time; anything past a year is a year.
    static func parse(_ text: String) -> Int? {
        let typed = text.lowercased().replacingOccurrences(of: " ", with: "")
        if ["all", "everything", "any"].contains(typed) { return everything }
        let digits = typed.prefix { $0.isASCII && $0.isNumber }
        guard let count = Int(digits) else { return nil }
        let unit = typed.dropFirst(digits.count)
        let hours: Int
        switch unit {
        case "", "d", "day", "days": hours = count * 24
        case "h", "hr", "hrs", "hour", "hours": hours = count
        case "w", "wk", "wks", "week", "weeks": hours = count * 7 * 24
        case "m", "mo", "mos", "month", "months": hours = count * 30 * 24
        case "y", "yr", "yrs", "year", "years": hours = count * 365 * 24
        default: return nil
        }
        return min(max(hours, range.lowerBound), range.upperBound)
    }

    /// "everything", "1 hour", "3 days", "2 weeks", "1 month", "1 year".
    static func describe(_ hours: Int) -> String {
        if hours <= everything { return "everything" }
        guard hours % 24 == 0 else { return counted(hours, "hour") }
        let days = hours / 24
        if days == 365 { return "1 year" }
        if days % 30 == 0 { return counted(days / 30, "month") }
        if days % 7 == 0 && days < 30 { return counted(days / 7, "week") }
        return counted(days, "day")
    }

    /// The short names around the dial: "all", "1h", "1d", "1w", "1mo", "1y".
    static func short(_ hours: Int) -> String {
        if hours <= everything { return "all" }
        guard hours % 24 == 0 else { return "\(hours)h" }
        let days = hours / 24
        if days == 365 { return "1y" }
        if days % 30 == 0 { return "\(days / 30)mo" }
        if days % 7 == 0 && days < 30 { return "\(days / 7)w" }
        return "\(days)d"
    }

    /// How long ago a tab was seen, in its largest whole unit: "40m", "5h", "3d", "2w", "4mo", "1y".
    static func ago(_ interval: TimeInterval) -> String {
        let minutes = Int(max(interval, 0) / 60)
        let hours = minutes / 60, days = hours / 24
        if hours < 1 { return "\(max(minutes, 1))m" }
        if days < 1 { return "\(hours)h" }
        if days < 14 { return "\(days)d" }
        if days < 60 { return "\(days / 7)w" }
        if days < 365 { return "\(days / 30)mo" }
        return "\(days / 365)y"
    }

    /// What closes, after "Close 12 tabs": " not viewed for 1 week", or nothing more for everything.
    static func reason(_ hours: Int) -> String {
        hours <= everything ? "" : " not viewed for \(describe(hours))"
    }

    private static func counted(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }
}
