import Foundation

/// The Console Clock widget's time and date: what it shows, and when it redraws. Shared so the app's tests reach it.
enum ConsoleClock {
    /// The widget's timeline: `now`, then each minute boundary after it, so the clock turns over on the minute.
    static func ticks(from now: Date, minutes: Int = 60, calendar: Calendar = .current) -> [Date] {
        let start = calendar.dateInterval(of: .minute, for: now)?.start ?? now
        return [now] + (1...max(1, minutes)).compactMap { calendar.date(byAdding: .minute, value: $0, to: start) }
    }

    /// The time, as the device writes it (12 or 24 hour): "6:16" / "18:16". The AM/PM mark goes separately.
    static func time(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> (clock: String, period: String?) {
        let style = Date.FormatStyle(locale: locale, timeZone: timeZone)
        let clock = date.formatted(style.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits))
        // The hour with its mark ("6 PM", or "18" where the device keeps 24 hours): the letters are the mark.
        let mark = date.formatted(style.hour(.defaultDigits(amPM: .abbreviated))).filter { $0.isLetter || $0 == "." }
        return (clock, mark.isEmpty ? nil : mark.uppercased(with: locale))
    }

    /// The weekday, in capitals: "MONDAY".
    static func weekday(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.wide)).uppercased(with: locale)
    }

    /// The date, in capitals: "DEC 21 2026" (in the device's order), or without the year.
    static func day(_ date: Date, year: Bool = true, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let style = Date.FormatStyle(locale: locale, timeZone: timeZone).month(.abbreviated).day()
        return date.formatted(year ? style.year() : style)
            .replacingOccurrences(of: ",", with: "").uppercased(with: locale)
    }
}
