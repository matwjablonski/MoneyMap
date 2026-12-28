import Foundation

enum SavingsDates {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    /// Strict "yyyy-MM-dd" → date at UTC midnight.
    static func date(_ text: String) -> Date? {
        guard text.count == 10, PropertyPeriod.isValid(text) else { return nil }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func text(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func days(from start: Date, to end: Date) -> Int {
        calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }

    static func adding(days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    static func adding(months: Int, to date: Date) -> Date {
        calendar.date(byAdding: .month, value: months, to: date) ?? date
    }

    /// Today's local calendar day, expressed as UTC midnight like every other date here.
    static func today() -> Date {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return calendar.date(from: parts) ?? Date()
    }

    static func startOfDay(_ date: Date) -> Date {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return calendar.date(from: parts) ?? date
    }
}

enum SavingsCurrency {
    static func pln(amountCents: Int, currency: CashCurrency, document: BudgetDocument) -> Int? {
        if currency == .pln { return amountCents }
        guard let quote = document.cashQuote(for: currency) else { return nil }
        return CashRate.valueCents(amountCents: amountCents, rateTenThousandthsPLN: quote.rateTenThousandthsPLN)
    }

    static func plnPriceTicks(_ ticks: Int, rateTenThousandths: Int) -> Int {
        var converted = Decimal(ticks) * Decimal(rateTenThousandths) / 10_000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &converted, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    /// Per-unit price with four decimals, "107,1400 zł" or "25,0000 USD".
    static func formatPrice(_ ticks: Int, _ currency: CashCurrency) -> String {
        let amount = (Decimal(ticks) / 10_000).formatted(.number.locale(Locale(identifier: "pl_PL"))
            .precision(.fractionLength(4)))
        return "\(amount) \(currency == .pln ? "zł" : currency.rawValue)"
    }

    /// "1 234,56 USD"; PLN keeps the app's usual "zł" format.
    static func format(_ cents: Int, _ currency: CashCurrency) -> String {
        guard currency != .pln else { return Money.format(cents) }
        let amount = (Decimal(cents) / 100).formatted(.number.locale(Locale(identifier: "pl_PL"))
            .precision(.fractionLength(2)))
        return "\(amount) \(currency.rawValue)"
    }
}

struct SavingsAccount: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var bank: String
    var balanceCents: Int
    /// Date the balance was last confirmed, "yyyy-MM-dd".
    var balanceDate: String
    var annualRateBasisPoints: Int? = nil
    /// nil means PLN, so files written before currencies existed keep loading unchanged.
    var currency: CashCurrency? = nil

    var effectiveCurrency: CashCurrency { currency ?? .pln }

    /// Balance in PLN, converted with the stored exchange rate; nil when the rate is missing.
    func valuePLNCents(in document: BudgetDocument) -> Int? {
        SavingsCurrency.pln(amountCents: balanceCents, currency: effectiveCurrency, document: document)
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && balanceCents >= 0
            && SavingsDates.date(balanceDate) != nil
            && (annualRateBasisPoints.map { (0...10_000).contains($0) } ?? true)
    }

    /// Gross interest for one year at the current balance and rate.
    var projectedYearlyInterestCents: Int? {
        guard let rate = annualRateBasisPoints, rate > 0, balanceCents > 0 else { return nil }
        return Int((Double(balanceCents) * Double(rate) / 10_000).rounded())
    }
}

enum DepositCapitalization: String, Codable, CaseIterable, Identifiable {
    case atMaturity, monthly, quarterly, yearly

    var id: String { rawValue }
    var title: String {
        switch self {
        case .atMaturity: return "Na koniec lokaty"
        case .monthly: return "Miesięczna"
        case .quarterly: return "Kwartalna"
        case .yearly: return "Roczna"
        }
    }
    var monthsPerPeriod: Int? {
        switch self {
        case .atMaturity: return nil
        case .monthly: return 1
        case .quarterly: return 3
        case .yearly: return 12
        }
    }
}

enum DepositStatus: Equatable {
    case upcoming, active, matured, closed

    var title: String {
        switch self {
        case .upcoming: return "Przed startem"
        case .active: return "Aktywna"
        case .matured: return "Po terminie"
        case .closed: return "Zamknięta"
        }
    }
}

struct TermDeposit: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var bank: String
    var principalCents: Int
    var annualRateBasisPoints: Int
    var startDate: String
    var endDate: String
    var capitalization: DepositCapitalization
    var isClosed: Bool? = nil

    var isValid: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              principalCents > 0, (0...10_000).contains(annualRateBasisPoints),
              let start = SavingsDates.date(startDate), let end = SavingsDates.date(endDate),
              start < end, end <= SavingsDates.adding(months: 600, to: start) else { return false }
        return true
    }

    func status(on date: Date = SavingsDates.today()) -> DepositStatus {
        if isClosed == true { return .closed }
        guard let start = SavingsDates.date(startDate), let end = SavingsDates.date(endDate) else { return .closed }
        let day = SavingsDates.startOfDay(date)
        if day < start { return .upcoming }
        return day >= end ? .matured : .active
    }

    /// Gross value (before tax) on `date`: principal plus accrued interest, with the interest
    /// capitalised at each full period. Capped at the maturity date; a closed deposit is worth 0.
    func valueCents(on date: Date = SavingsDates.today()) -> Int {
        guard isValid, isClosed != true,
              let start = SavingsDates.date(startDate), let end = SavingsDates.date(endDate) else { return 0 }
        let day = SavingsDates.startOfDay(date)
        // Before the start the money is still elsewhere (cash or an account), so do not count it twice.
        if day < start { return 0 }
        let target = min(day, end)
        return Self.round(accrued(from: start, to: target))
    }

    var valueAtMaturityCents: Int {
        guard isValid, let end = SavingsDates.date(endDate) else { return 0 }
        var copy = self
        copy.isClosed = nil
        return copy.valueCents(on: end)
    }

    var interestAtMaturityCents: Int { max(0, valueAtMaturityCents - principalCents) }

    private func accrued(from start: Date, to target: Date) -> Decimal {
        let rate = Decimal(annualRateBasisPoints) / 10_000
        var capital = Decimal(principalCents)
        var cursor = start
        if let months = capitalization.monthsPerPeriod {
            var period = 1
            while true {
                let boundary = SavingsDates.adding(months: months * period, to: start)
                guard boundary <= target, boundary > cursor else { break }
                capital *= 1 + rate * Decimal(SavingsDates.days(from: cursor, to: boundary)) / 365
                cursor = boundary
                period += 1
            }
        }
        return capital * (1 + rate * Decimal(SavingsDates.days(from: cursor, to: target)) / 365)
    }

    private static func round(_ value: Decimal) -> Int {
        var source = value
        var result = Decimal()
        NSDecimalRound(&result, &source, 0, .plain)
        return NSDecimalNumber(decimal: result).intValue
    }
}

extension BudgetDocument {
    var allSavingsAccounts: [SavingsAccount] { savingsAccounts ?? [] }
    var allTermDeposits: [TermDeposit] { termDeposits ?? [] }

    @discardableResult
    mutating func upsertSavingsAccount(_ account: SavingsAccount) -> Bool {
        guard account.isValid,
              !allSavingsAccounts.contains(where: {
                  $0.id != account.id
                      && $0.name.localizedCaseInsensitiveCompare(account.name) == .orderedSame
                      && $0.bank.localizedCaseInsensitiveCompare(account.bank) == .orderedSame
              }) else { return false }
        if savingsAccounts == nil { savingsAccounts = [] }
        if let index = savingsAccounts?.firstIndex(where: { $0.id == account.id }) {
            savingsAccounts?[index] = account
        } else {
            savingsAccounts?.append(account)
        }
        return true
    }

    @discardableResult
    mutating func removeSavingsAccount(id: String) -> Bool {
        guard let index = savingsAccounts?.firstIndex(where: { $0.id == id }) else { return false }
        savingsAccounts?.remove(at: index)
        return true
    }

    @discardableResult
    mutating func upsertTermDeposit(_ deposit: TermDeposit) -> Bool {
        guard deposit.isValid else { return false }
        if termDeposits == nil { termDeposits = [] }
        if let index = termDeposits?.firstIndex(where: { $0.id == deposit.id }) {
            termDeposits?[index] = deposit
        } else {
            termDeposits?.append(deposit)
        }
        return true
    }

    @discardableResult
    mutating func removeTermDeposit(id: String) -> Bool {
        guard let index = termDeposits?.firstIndex(where: { $0.id == id }) else { return false }
        termDeposits?.remove(at: index)
        return true
    }
}
