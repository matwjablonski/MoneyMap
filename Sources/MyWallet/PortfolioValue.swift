import Foundation

/// Money of the owner's own: positive when put into shares, negative when taken out.
struct CashFlow: Equatable {
    let date: String
    let amount: Double
}

struct PortfolioMonth: Equatable {
    let date: String
    let value: Double
    let capital: Double
}

struct PortfolioMetrics {
    /// Returns as fractions; annual rates need at least a year of history.
    var xirr: Double? = nil
    var realXIRR: Double? = nil
    var twrTotal: Double? = nil
    var twrAnnual: Double? = nil
    var realTWRTotal: Double? = nil
    var realTWRAnnual: Double? = nil
}

enum PortfolioValue {
    static func capital(_ flows: [CashFlow], on date: String) -> Double {
        flows.reduce(0) { $1.date <= date ? $0 + $1.amount : $0 }
    }

    /// The start of the range and every month end after it; a day without prices keeps the last value.
    static func months(values: [PricePoint], flows: [CashFlow], from start: String) -> [PortfolioMonth] {
        let days = [start] + PerformanceComparison.monthEnds(values.map(\.date).filter { $0 > start })
        return days.compactMap { day in
            values.last { $0.date <= day }.map {
                PortfolioMonth(date: day, value: $0.value, capital: capital(flows, on: day))
            }
        }
    }

    private static func years(_ from: String, _ to: String) -> Double? {
        guard let start = SavingsDates.date(from), let end = SavingsDates.date(to) else { return nil }
        return Double(SavingsDates.days(from: start, to: end)) / 365
    }

    /// The yearly rate at which all flows grow into the value on the end date.
    static func xirr(_ flows: [CashFlow], value: Double, on end: String) -> Double? {
        let spans = flows.compactMap { flow in
            years(flow.date, end).map { (years: max($0, 0), amount: flow.amount) }
        }
        guard value >= 0, spans.contains(where: { $0.years > 0 }),
              spans.contains(where: { $0.amount > 0 }),
              value > 0 || spans.contains(where: { $0.amount < 0 }) else { return nil }
        /// Value missing at the rate: positive while the rate is too high.
        func gap(_ rate: Double) -> Double {
            spans.reduce(-value) { $0 + $1.amount * pow(1 + rate, $1.years) }
        }
        var low = -0.999_999, high = 1.0
        while gap(high) < 0 && high < 1_000_000 { high *= 2 }
        guard gap(low) < 0, gap(high) > 0 else { return nil }
        for _ in 0..<200 {
            let middle = (low + high) / 2
            if gap(middle) > 0 { high = middle } else { low = middle }
        }
        return (low + high) / 2
    }

    /// How many times prices rose between the two days; the latest published month serves later days.
    static func inflation(_ cpi: [PricePoint], from: String, to: String) -> Double? {
        func level(_ date: String) -> Double? { cpi.last { $0.date <= String(date.prefix(7)) }?.value }
        guard let start = level(from), let end = level(to), start > 0 else { return nil }
        return end / start
    }

    /// Flows restated in the money of the end date.
    static func inToday(_ flows: [CashFlow], on end: String, cpi: [PricePoint]) -> [CashFlow]? {
        var result: [CashFlow] = []
        for flow in flows {
            guard let factor = inflation(cpi, from: flow.date, to: end) else { return nil }
            result.append(CashFlow(date: flow.date, amount: flow.amount * factor))
        }
        return result
    }

    static func metrics(flows: [CashFlow], values: [PricePoint], index: [PricePoint],
                        cpi: [PricePoint]) -> PortfolioMetrics {
        var metrics = PortfolioMetrics()
        guard let first = index.first, let last = index.last, first.value > 0,
              let value = values.last?.value, let span = years(first.date, last.date), span > 0 else {
            return metrics
        }
        let flows = flows.filter { $0.date <= last.date }
        // The index starts a day before the first purchase.
        let isYear = span >= 1
        func annual(_ total: Double) -> Double? { isYear && total > -1 ? pow(1 + total, 1 / span) - 1 : nil }
        let total = last.value / first.value - 1
        metrics.twrTotal = total
        metrics.twrAnnual = annual(total)
        // The day before the first purchase may fall in an earlier month than the purchase itself.
        let start = flows.map(\.date).min() ?? first.date
        // With nothing published after the first purchase's month, "real" would just repeat the nominal.
        if let published = cpi.last?.date, published > String(start.prefix(7)),
           let factor = inflation(cpi, from: start, to: last.date) {
            metrics.realTWRTotal = (1 + total) / factor - 1
            metrics.realTWRAnnual = annual((1 + total) / factor - 1)
        }
        // Money already taken out has only been invested until the last sale.
        let until = value > 0 ? last.date : flows.map(\.date).max() ?? last.date
        guard let invested = years(start, until), invested >= 1 else { return metrics }
        metrics.xirr = xirr(flows, value: value, on: last.date)
        if let real = inToday(flows, on: last.date, cpi: cpi) {
            metrics.realXIRR = xirr(real, value: value, on: last.date)
        }
        return metrics
    }
}

struct InvestmentSummary {
    var realizedCents = 0
    var unrealizedCents = 0
    var dividendsCents = 0
    var feesCents = 0
    var taxesCents = 0
    var unpricedSymbols: [String] = []
    /// Dividends without a PLN amount, so missing from the sums and the capital.
    var dividendsWithoutPLN = 0
}

extension BudgetDocument {
    private func stockPositions(account: StockAccount?) -> [StockPosition] {
        allStockPositions.filter { account == nil || $0.account == account }
    }

    private func dividends(account: StockAccount?) -> [InvestmentIncome] {
        allInvestmentIncome.filter { $0.kind == .dividend && (account == nil || $0.account == account) }
    }

    /// Purchases, less sales and dividends received, of the listed companies.
    func investedFlows(account: StockAccount?, instrumentIDs: Set<String>) -> [CashFlow] {
        let trades = stockPositions(account: account)
            .filter { instrumentIDs.contains($0.instrumentID ?? $0.symbol) }
            .flatMap(\.trades)
            .map { CashFlow(date: $0.date,
                            amount: Double($0.effectiveAmountPLNCents) / 100 * ($0.kind == .buy ? 1 : -1)) }
        let paid = dividends(account: account).compactMap { entry -> CashFlow? in
            guard let company = dividendCompany(named: entry.name), instrumentIDs.contains(company.id),
                  let cents = entry.effectivePLNCents else { return nil }
            return CashFlow(date: entry.date, amount: -Double(cents) / 100)
        }
        return (trades + paid).sorted { $0.date < $1.date }
    }

    /// Profits, dividends and costs of the listed companies.
    func investmentSummary(account: StockAccount?, instrumentIDs: Set<String>) -> InvestmentSummary {
        var summary = InvestmentSummary()
        /// A part of an amount, converted at the rate of the whole.
        func pln(_ part: Int, of whole: Int, worth wholePLN: Int, isPLN: Bool) -> Int {
            if isPLN { return part }
            guard whole > 0 else { return 0 }
            return Int((Double(part) * Double(wholePLN) / Double(whole)).rounded())
        }
        for position in stockPositions(account: account)
        where instrumentIDs.contains(position.instrumentID ?? position.symbol) {
            if let result = position.financialResult {
                summary.realizedCents += result.realizedProfitCents
                if let unrealized = result.unrealizedProfitCents {
                    summary.unrealizedCents += unrealized
                } else if position.remainingShares > 0 {
                    summary.unpricedSymbols.append(position.symbol)
                }
            }
            for trade in position.trades {
                summary.feesCents += pln(trade.feeCents ?? 0, of: trade.amountCents,
                                         worth: trade.effectiveAmountPLNCents,
                                         isPLN: trade.effectiveCurrency == .pln)
            }
        }
        for entry in dividends(account: account) {
            guard let company = dividendCompany(named: entry.name), instrumentIDs.contains(company.id) else { continue }
            guard let cents = entry.effectivePLNCents else {
                summary.dividendsWithoutPLN += 1
                continue
            }
            summary.dividendsCents += cents
            summary.taxesCents += pln(entry.withheldTaxCents ?? 0, of: entry.amountCents, worth: cents,
                                      isPLN: entry.currency == .pln)
        }
        summary.unpricedSymbols = Array(Set(summary.unpricedSymbols)).sorted()
        return summary
    }
}
