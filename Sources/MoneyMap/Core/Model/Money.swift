import Foundation

enum Money {
    /// The largest single amount the app accepts (100 billion PLN), so that totals never overflow `Int`.
    static let maxCents = 10_000_000_000_000

    static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "pl_PL")
        formatter.currencyCode = "PLN"
        return formatter
    }()

    static func format(_ cents: Int) -> String {
        formatter.string(from: NSNumber(value: Double(cents) / 100)) ?? "\(cents) gr"
    }

    static func parse(_ text: String) -> Int? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: "PLN", with: "", options: .caseInsensitive)
        guard !cleaned.isEmpty else { return nil }
        let normalized = cleaned.replacingOccurrences(of: ",", with: ".")
        guard normalized.filter({ $0 == "." }).count <= 1,
              normalized.allSatisfy({ ("0"..."9").contains($0) || $0 == "." }),
              let value = Decimal(string: normalized), value >= 0 else { return nil }
        let cents = value * 100
        guard cents <= Decimal(maxCents), cents == Decimal(Int(truncating: NSDecimalNumber(decimal: cents))) else { return nil }
        return NSDecimalNumber(decimal: cents).intValue
    }
}
