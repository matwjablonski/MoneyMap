import Foundation
import SwiftUI

/// One dividend, dated by its ex-dividend day. The amount uses the same unit as the instrument's
/// original quote (`quotePriceTenThousandthCurrencyUnits`), so pence stay pence and yields are unit-free.
struct DividendPayment: Codable, Equatable {
    var date: String
    var amountTenThousandths: Int
}

struct DividendHistory: Codable, Equatable {
    var payments: [DividendPayment]
    /// ISO 8601 time of the last successful download.
    var fetchedAt: String
    /// True once the whole history (not just the first three years) was downloaded.
    var isComplete: Bool? = nil
}

enum DividendFrequency: Equatable {
    case monthly, quarterly, semiannual, annual, irregular

    var title: String {
        switch self {
        case .monthly: return "miesięcznie"
        case .quarterly: return "kwartalnie"
        case .semiannual: return "półrocznie"
        case .annual: return "rocznie"
        case .irregular: return "nieregularnie"
        }
    }
}

enum DividendStatus: Equatable {
    /// A payment within the last 13 months that fits the usual rhythm.
    case pays
    /// Paid recently, but the next payment is clearly overdue for its rhythm.
    case paused
    /// No payment in the last 13 months (or never).
    case none
}

struct DividendSummary: Equatable {
    var status: DividendStatus
    var frequency: DividendFrequency?
    var lastDate: String?
    var lastAmountTenThousandths: Int?
    /// Sum of payments in the 365 days before the reference date.
    var trailingTenThousandths: Int
    var yieldBasisPoints: Int?
    var nextExpectedDate: String?

    /// Forecast of one year of gross dividends for a holding worth `valueCents`, assuming the
    /// last 12 months repeat; nil unless the company is still paying.
    func forecastCents(valueCents: Int) -> Int? {
        guard status == .pays, let yieldBasisPoints, valueCents > 0 else { return nil }
        var amount = Decimal(valueCents) * Decimal(yieldBasisPoints) / 10_000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &amount, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    var badgeText: String {
        switch status {
        case .pays:
            let rhythm = frequency?.title ?? ""
            let rate = yieldBasisPoints.map { " · stopa \(PortfolioPercent.format($0))" } ?? ""
            return "Dywidenda · \(rhythm)\(rate)"
        case .paused: return "Dywidenda wstrzymana?"
        case .none: return "Nie wypłaca dywidendy"
        }
    }
}

enum DividendFormat {
    /// "0,27 USD", or "27,00 GBp" for London pence.
    static func amount(_ tenThousandths: Int, currency: StockCurrency?) -> String {
        let number = (Decimal(tenThousandths) / 10_000).formatted(.number
            .locale(Locale(identifier: "pl_PL")).precision(.fractionLength(2...4)))
        return "\(number) \(currency?.rawValue ?? "")".trimmingCharacters(in: .whitespaces)
    }

    static func color(for status: DividendStatus) -> Color {
        switch status {
        case .pays: return .green
        case .paused: return .orange
        case .none: return .secondary
        }
    }

    /// Detail line for a stock, optionally with the yearly forecast for the held value.
    static func detail(_ summary: DividendSummary?, instrument: StockInstrument, heldValueCents: Int) -> String {
        guard let summary else { return "Dywidendy: brak danych. Pobierane są razem z notowaniami z sieci." }
        switch summary.status {
        case .none:
            return "Nie wypłaca dywidendy (brak wypłat w ostatnich 13 miesiącach)."
        case .paused:
            let last = summary.lastDate.map { ", ostatnia \($0)" } ?? ""
            return "Dywidenda prawdopodobnie wstrzymana: kolejna wypłata się spóźnia\(last)."
        case .pays:
            var parts = ["Dywidenda \(summary.frequency?.title ?? "")"]
            if let yield = summary.yieldBasisPoints {
                parts.append("stopa dywidendy \(PortfolioPercent.format(yield)) rocznie, brutto")
            }
            if let last = summary.lastDate, let lastAmount = summary.lastAmountTenThousandths {
                parts.append("ostatnia (dzień ex-dywidendy) \(last): \(amount(lastAmount, currency: instrument.quoteCurrency))")
            }
            if let next = summary.nextExpectedDate { parts.append("kolejna ok. \(next) (szacunek)") }
            if let forecast = summary.forecastCents(valueCents: heldValueCents), forecast > 0 {
                parts.append("prognoza ok. \(Money.format(forecast)) rocznie brutto")
            }
            return parts.joined(separator: " · ")
        }
    }
}

enum DividendAnalyzer {
    static let activeWindowDays = 395
    static let trailingDays = 365
    static let rhythmDays = 1_100

    static func summary(for instrument: StockInstrument, asOf: Date = SavingsDates.today()) -> DividendSummary? {
        guard let history = instrument.dividends else { return nil }
        let today = SavingsDates.startOfDay(asOf)
        let payments = history.payments
            .compactMap { payment -> (Date, DividendPayment)? in
                guard let date = SavingsDates.date(payment.date), date <= today, payment.amountTenThousandths > 0
                else { return nil }
                return (date, payment)
            }
            .sorted { $0.0 < $1.0 }
        guard let last = payments.last,
              SavingsDates.days(from: last.0, to: today) <= activeWindowDays else {
            return DividendSummary(status: .none, frequency: nil, lastDate: payments.last?.1.date,
                                   lastAmountTenThousandths: payments.last?.1.amountTenThousandths,
                                   trailingTenThousandths: 0, yieldBasisPoints: nil, nextExpectedDate: nil)
        }
        // The rhythm comes from the last three years only: the stored history now reaches back to the
        // listing, and old gaps (a skipped year, a different policy) must not decide how it pays today.
        let rhythm = payments.filter { SavingsDates.days(from: $0.0, to: today) <= Self.rhythmDays }
        let gaps = zip(rhythm, rhythm.dropFirst()).map { SavingsDates.days(from: $0.0, to: $1.0) }
            .sorted()
        let medianGap = gaps.isEmpty ? nil : gaps[gaps.count / 2]
        let frequency = Self.frequency(forMedianGap: medianGap)
        let interval = medianGap ?? 365
        let sinceLast = SavingsDates.days(from: last.0, to: today)
        let paused = Double(sinceLast) > Double(interval) * 1.5 + 14
        // The last year's payments: as many as the rhythm implies, so a payment date that drifts by
        // a few days between years is neither counted twice nor dropped.
        let recent = payments.filter { SavingsDates.days(from: $0.0, to: today) <= activeWindowDays }
        let perYear: Int? = {
            switch frequency {
            case .monthly: return 12
            case .quarterly: return 4
            case .semiannual: return 2
            case .annual: return 1
            case .irregular: return nil
            }
        }()
        let counted: [(Date, DividendPayment)] = perYear.map { Array(recent.suffix($0)) }
            ?? payments.filter { SavingsDates.days(from: $0.0, to: today) < trailingDays }
        let trailing = counted.reduce(0) { $0 + $1.1.amountTenThousandths }
        var yield: Int?
        if let price = instrument.quotePriceTenThousandthCurrencyUnits, price > 0, trailing > 0 {
            var value = Decimal(trailing) * 10_000 / Decimal(price)
            var rounded = Decimal()
            NSDecimalRound(&rounded, &value, 0, .plain)
            yield = NSDecimalNumber(decimal: rounded).intValue
        }
        let next = SavingsDates.adding(days: interval, to: last.0)
        return DividendSummary(status: paused ? .paused : .pays, frequency: frequency,
                               lastDate: last.1.date, lastAmountTenThousandths: last.1.amountTenThousandths,
                               trailingTenThousandths: trailing, yieldBasisPoints: yield,
                               nextExpectedDate: !paused && next >= today ? SavingsDates.text(next) : nil)
    }

    /// One payment so far is treated as a yearly dividend.
    private static func frequency(forMedianGap gap: Int?) -> DividendFrequency {
        guard let gap else { return .annual }
        switch gap {
        case ...45: return .monthly
        case ...120: return .quarterly
        case ...220: return .semiannual
        case ...420: return .annual
        default: return .irregular
        }
    }
}

extension BudgetDocument {
    /// Expected gross dividends over the next year for held, priced positions, extrapolated from
    /// the last 12 months. Positions of companies that do not pay contribute nothing.
    func forecastAnnualDividendsCents(account: StockAccount? = nil, asOf: Date = SavingsDates.today()) -> Int {
        let instruments = Dictionary(allStockInstruments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return allStockPositions.reduce(0) { total, position in
            guard account == nil || position.account == account,
                  position.remainingShares > 0, position.pricePerShareTenThousandthPLN > 0,
                  let id = position.instrumentID, let instrument = instruments[id],
                  let summary = DividendAnalyzer.summary(for: instrument, asOf: asOf) else { return total }
            return total + (summary.forecastCents(valueCents: position.valueCents) ?? 0)
        }
    }
}
