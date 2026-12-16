import Foundation

struct Drawdown: Equatable {
    /// Fall from the highest level so far, as a fraction: zero at a new high, negative below it.
    var series: [PricePoint] = []
    var maximum = 0.0
    var troughDate: String? = nil
    /// The first day back at the level from before the deepest fall.
    var recoveredDate: String? = nil
    /// Days from the bottom to the recovery, or to the last day while it has not happened.
    var recoveryDays: Int? = nil

    var current: Double { series.last?.value ?? 0 }
}

/// The change over one week, dated on its last day.
struct WeeklyReturn: Equatable {
    /// Counted from a Monday, so that series with different last days still meet.
    let week: Int
    let date: String
    let value: Double
}

/// Risk of a time-weighted index, so that money added or taken out never changes it.
/// Weekly returns are used where series are compared or annualised: exchanges close at different hours.
enum PortfolioRisk {
    /// A year of weeks; anything shorter says little about a yearly figure.
    static let minimumWeeks = 52
    private static let weeksInYear = 52.0

    static func drawdown(_ index: [PricePoint]) -> Drawdown? {
        guard index.count > 1 else { return nil }
        var result = Drawdown()
        var peak = 0.0, peakBeforeTrough = 0.0
        for point in index {
            peak = max(peak, point.value)
            let fall = peak > 0 ? point.value / peak - 1 : 0
            result.series.append(PricePoint(date: point.date, value: fall))
            if fall < result.maximum - 1e-9 {
                result.maximum = fall
                result.troughDate = point.date
                peakBeforeTrough = peak
                result.recoveredDate = nil
            } else if result.troughDate != nil, result.recoveredDate == nil,
                      point.value >= peakBeforeTrough * (1 - 1e-9) {
                result.recoveredDate = point.date
            }
        }
        if let trough = result.troughDate.flatMap(SavingsDates.date),
           let end = SavingsDates.date(result.recoveredDate ?? index[index.count - 1].date) {
            result.recoveryDays = SavingsDates.days(from: trough, to: end)
        }
        return result
    }

    /// The number of the Monday-to-Sunday week. Plain arithmetic: it runs for every day of every company
    /// on each redraw, where parsing dates through a calendar was too slow.
    private static func week(_ date: String) -> Int? {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        // Days since 1970-01-01, a Thursday, with the year starting in March to keep leap days last.
        let year = parts[1] <= 2 ? parts[0] - 1 : parts[0]
        let month = (parts[1] + 9) % 12
        let days = 365 * year + year / 4 - year / 100 + year / 400 + (153 * month + 2) / 5 + parts[2] - 719_469
        return (days + 3) / 7
    }

    /// Changes between the last days of neighbouring weeks, dated on the later one; nothing spans a hole.
    /// With `values`, weeks that began and ended without any shares are left out.
    static func weeklyReturns(_ series: [PricePoint], values: [PricePoint]? = nil) -> [WeeklyReturn] {
        let held = values.map { Dictionary($0.map { ($0.date, $0.value) }, uniquingKeysWith: { _, last in last }) }
        var ends: [(week: Int, point: PricePoint)] = []
        for point in series {
            guard let number = week(point.date) else { continue }
            if ends.last?.week == number { ends[ends.count - 1].point = point } else { ends.append((number, point)) }
        }
        return zip(ends, ends.dropFirst()).compactMap { previous, next in
            guard next.week == previous.week + 1, previous.point.value > 0 else { return nil }
            if let held, held[previous.point.date] == 0, held[next.point.date] == 0 { return nil }
            return WeeklyReturn(week: next.week, date: next.point.date, value: next.point.value / previous.point.value - 1)
        }
    }

    private static func mean(_ values: [Double]) -> Double {
        values.reduce(0, +) / Double(values.count)
    }

    private static func covariance(_ first: [Double], _ second: [Double]) -> Double {
        let a = mean(first), b = mean(second)
        return zip(first, second).reduce(0) { $0 + ($1.0 - a) * ($1.1 - b) } / Double(first.count - 1)
    }

    /// The yearly standard deviation of weekly returns.
    static func volatility(_ returns: [WeeklyReturn]) -> Double? {
        guard returns.count >= minimumWeeks else { return nil }
        let values = returns.map(\.value)
        return (covariance(values, values) * weeksInYear).squareRoot()
    }

    /// Weekly returns above the reference rate in force in that week.
    private static func excess(_ returns: [WeeklyReturn], rates: [PricePoint]) -> [Double]? {
        guard returns.count >= minimumWeeks else { return nil }
        let result = returns.compactMap { point in
            rates.last { $0.date <= point.date }.map { point.value - $0.value / weeksInYear }
        }
        return result.count == returns.count ? result : nil
    }

    static func sharpe(_ returns: [WeeklyReturn], rates: [PricePoint]) -> Double? {
        guard let excess = excess(returns, rates: rates) else { return nil }
        let deviation = covariance(excess, excess).squareRoot()
        return deviation > 1e-9 ? mean(excess) / deviation * weeksInYear.squareRoot() : nil
    }

    /// Like Sharpe, but only weeks below the reference rate count as risk.
    static func sortino(_ returns: [WeeklyReturn], rates: [PricePoint]) -> Double? {
        guard let excess = excess(returns, rates: rates) else { return nil }
        let downside = mean(excess.map { pow(min($0, 0), 2) }).squareRoot()
        return downside > 1e-9 ? mean(excess) / downside * weeksInYear.squareRoot() : nil
    }

    /// The returns of the weeks both series have.
    private static func common(_ first: [WeeklyReturn], _ second: [WeeklyReturn]) -> ([Double], [Double])? {
        let other = Dictionary(second.map { ($0.week, $0.value) }, uniquingKeysWith: { _, last in last })
        let pairs = first.compactMap { point in other[point.week].map { (point.value, $0) } }
        return pairs.count >= minimumWeeks ? (pairs.map(\.0), pairs.map(\.1)) : nil
    }

    static func beta(_ returns: [WeeklyReturn], benchmark: [WeeklyReturn]) -> Double? {
        guard let (own, other) = common(returns, benchmark) else { return nil }
        let variance = covariance(other, other)
        return variance > 1e-12 ? covariance(own, other) / variance : nil
    }

    static func correlation(_ first: [WeeklyReturn], _ second: [WeeklyReturn]) -> Double? {
        guard let (a, b) = common(first, second) else { return nil }
        let spread = (covariance(a, a) * covariance(b, b)).squareRoot()
        return spread > 1e-12 ? covariance(a, b) / spread : nil
    }

    struct Holding {
        let symbol: String
        /// Weekly returns in PLN with dividends.
        let returns: [WeeklyReturn]
    }

    /// Every company against every other, in the given order; each pair is computed once.
    static func correlations(_ holdings: [Holding]) -> [[Double?]] {
        var table = [[Double?]](repeating: [Double?](repeating: nil, count: holdings.count), count: holdings.count)
        for row in holdings.indices {
            for column in row..<holdings.count {
                let value = correlation(holdings[row].returns, holdings[column].returns)
                table[row][column] = value
                table[column][row] = value
            }
        }
        return table
    }

    /// Companies held now, the most valuable first.
    static func largestHoldings(document: BudgetDocument, account: StockAccount?, includedIDs: Set<String>,
                                cache: MarketHistoryCache, limit: Int) -> [Holding] {
        let valued = document.performanceHoldings(account: account, histories: cache.histories)
            .compactMap { holding -> (value: Double, symbol: String, history: MarketHistory)? in
                let shares = holding.trades.reduce(0) {
                    $0 + Double($1.quantityHundredMillionthShares) * ($1.kind == .buy ? 1 : -1)
                } / 100_000_000
                guard includedIDs.contains(holding.id), shares > 0.000_000_01, let history = holding.history,
                      let price = history.prices.last,
                      let rate = TimeWeightedReturn.rate(history.currency, on: price.date, fx: cache.rates)
                else { return nil }
                return (shares * price.value * rate, holding.symbol, history)
            }
        return valued.sorted { ($0.value, $1.symbol) > ($1.value, $0.symbol) }.prefix(limit).map {
            Holding(symbol: $0.symbol,
                    returns: weeklyReturns(TimeWeightedReturn.totalReturnPLN($0.history, fx: cache.rates)))
        }
    }
}

extension BudgetDocument {
    /// Traded companies of one account, or of all accounts with nil, with their downloaded quotes.
    func performanceHoldings(account: StockAccount?, histories: [String: MarketHistory]) -> [PerformanceHolding] {
        let positions = allStockPositions.filter { account == nil || $0.account == account }
        let instruments = Dictionary(allStockInstruments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Dictionary(grouping: positions.filter { !$0.trades.isEmpty },
                          by: { $0.instrumentID ?? $0.symbol }).map { id, positions in
            let instrument = instruments[id]
            return PerformanceHolding(id: id, symbol: instrument?.symbol ?? positions[0].symbol,
                                      trades: positions.flatMap(\.trades),
                                      history: instrument.flatMap { histories[$0.historySymbol] })
        }
    }
}
