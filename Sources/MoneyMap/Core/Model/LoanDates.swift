import Foundation

/// Calendar days stored as `yyyy-MM-dd`, read and written in the user's time zone.
enum LoanDates {
    static let formatter = makeFormatter(in: .current)

    static func makeFormatter(in timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.isLenient = false
        return formatter
    }

    /// The start of the given day, or nil when the text is not exactly `yyyy-MM-dd`. Never guess a day
    /// in that case: on its own, the formatter reads "5-1-24" as the year 5.
    static func parse(_ value: String, using formatter: DateFormatter = formatter) -> Date? {
        guard value.count == 10, PropertyPeriod.isValid(value) else { return nil }
        // The formatter also rejects real days without midnight, where the clocks change at 0:00.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = formatter.timeZone
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard let date = formatter.date(from: value)
                ?? calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              formatter.string(from: date) == value else { return nil }
        return date
    }

    static func format(_ value: Date) -> String { formatter.string(from: value) }
}

/// A date edited in a form. It stays empty when the stored text cannot be read, until the user picks a day.
struct StoredDateInput: Equatable {
    static let missingMessage = "Wybierz datę: zapisanej w pliku nie udało się odczytać."

    var date: Date?
    /// The stored text that could not be read; kept after the user picks a day.
    let unreadableText: String?

    init(_ stored: String) {
        date = LoanDates.parse(stored)
        unreadableText = date == nil ? stored : nil
    }

    init(date: Date) {
        self.date = date
        unreadableText = nil
    }

    /// The day to save; nil while the user still has to pick one.
    var text: String? { date.map(LoanDates.format) }

    var warning: String? {
        unreadableText.map { $0.isEmpty ? "Brak daty w pliku" : "Nieczytelna data w pliku: „\($0)”" }
    }

    /// Starts choosing a day from today, or from the nearest allowed day.
    mutating func startChoosing(in range: ClosedRange<Date>? = nil, today: Date = Date()) {
        date = range.map { min(max(today, $0.lowerBound), $0.upperBound) } ?? today
    }
}
