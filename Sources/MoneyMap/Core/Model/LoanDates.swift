import Foundation

enum LoanDates {
    static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.isLenient = false
        return formatter
    }()

    static func parse(_ value: String) -> Date { formatter.date(from: value) ?? Date() }
    static func format(_ value: Date) -> String { formatter.string(from: value) }
}
