import Foundation

/// Polish statutory days off and the business-day rule for tax and ZUS deadlines
/// (art. 12 § 5 Ordynacji podatkowej: a deadline on a Saturday or a day off moves to the next business day).
enum TaxCalendar {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    static func date(_ text: String) -> Date? {
        guard text.count == 10, PropertyPeriod.isValid(text),
              let year = Int(text.prefix(4)), let month = Int(text.dropFirst(5).prefix(2)),
              let day = Int(text.suffix(2)) else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    static func text(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func adding(days: Int, to day: String) -> String? {
        guard let date = date(day), let moved = calendar.date(byAdding: .day, value: days, to: date) else { return nil }
        return text(moved)
    }

    /// Easter Sunday (anonymous Gregorian algorithm).
    static func easterSunday(year: Int) -> String {
        let a = year % 19, b = year / 100, c = year % 100
        let d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = (h + l - 7 * m + 114) % 31 + 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func publicHolidays(year: Int) -> Set<String> {
        let fixed = ["01-01", "01-06", "05-01", "05-03", "08-15", "11-01", "11-11", "12-25", "12-26"]
            + (year >= 2025 ? ["12-24"] : [])
        var days = Set(fixed.map { String(format: "%04d-", year) + $0 })
        let easter = easterSunday(year: year)
        for offset in [0, 1, 49, 60] {
            if let day = adding(days: offset, to: easter) { days.insert(day) }
        }
        return days
    }

    static func isBusinessDay(_ day: String) -> Bool {
        guard let date = date(day), let year = Int(day.prefix(4)) else { return false }
        let weekday = calendar.component(.weekday, from: date)
        return weekday != 1 && weekday != 7 && !publicHolidays(year: year).contains(day)
    }

    static func firstBusinessDay(onOrAfter day: String) -> String {
        var current = day
        for _ in 0..<14 where !isBusinessDay(current) {
            guard let next = adding(days: 1, to: current) else { return day }
            current = next
        }
        return current
    }
}
