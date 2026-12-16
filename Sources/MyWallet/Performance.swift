import Foundation

/// A value on a calendar day ("yyyy-MM-dd", so text order is date order).
struct PricePoint: Codable, Equatable {
    var date: String
    var value: Double
}

/// Daily closes of one instrument as the quote service reports them: restated after splits.
struct MarketHistory: Codable, Equatable {
    var currency: String
    var prices: [PricePoint]
    /// Gross amount per share by ex-date, restated after splits like the prices.
    var dividends: [PricePoint] = []
    /// New shares per old share by date.
    var splits: [PricePoint] = []
}

struct PerformanceHolding {
    let id: String
    let symbol: String
    let trades: [StockTrade]
    let history: MarketHistory?
}

struct PortfolioPerformance: Equatable {
    /// Time-weighted index starting at 1 on the day before the first purchase.
    var index: [PricePoint] = []
    /// Value of the included shares in PLN on the same days.
    var values: [PricePoint] = []
    var includedIDs: Set<String> = []
    var excludedSymbols: [String] = []
    /// Companies left out: split while held, with no free purchase recording the new shares.
    var unrecordedSplits: [String] = []
    /// The same for reverse splits, which a free sale records.
    var unrecordedReverseSplits: [String] = []
    /// Held companies whose prices or exchange rates end early, which ends the index there.
    var staleSymbols: [String] = []
}

/// Holidays never leave a market without a price for longer.
private let freshDays = 7

private func isFresh(_ date: String, on day: String) -> Bool {
    guard let from = SavingsDates.date(date), let to = SavingsDates.date(day) else { return false }
    return SavingsDates.days(from: from, to: to) <= freshDays
}

/// Reads a date-sorted series forwards: the last value on or before each asked day.
private struct SeriesCursor {
    let points: [PricePoint]
    private var next = 0
    private(set) var value: Double?

    init(_ points: [PricePoint]) { self.points = points }

    mutating func value(on date: String) -> Double? {
        while next < points.count, points[next].date <= date {
            value = points[next].value
            next += 1
        }
        return value
    }
}

private func lastValue(_ points: [PricePoint], onOrBefore date: String) -> Double? {
    var low = 0, high = points.count
    while low < high {
        let middle = (low + high) / 2
        if points[middle].date <= date { low = middle + 1 } else { high = middle }
    }
    return low > 0 ? points[low - 1].value : nil
}

enum TimeWeightedReturn {
    private static func currencyCode(_ currency: String) -> (code: String, divisor: Double) {
        if currency == "GBp" || currency.uppercased() == "GBX" { return ("GBP", 100) }
        return (currency.uppercased(), 1)
    }

    /// PLN for one quoted unit on the day.
    static func rate(_ currency: String, on date: String, fx: [String: [PricePoint]]) -> Double? {
        let (code, divisor) = currencyCode(currency)
        if code == "PLN" { return 1 / divisor }
        return lastValue(fx[code] ?? [], onOrBefore: date).map { $0 / divisor }
    }

    private static func previousDay(_ date: String) -> String {
        SavingsDates.date(date).map { SavingsDates.text(SavingsDates.adding(days: -1, to: $0)) } ?? date
    }

    private static func shares(_ trade: StockTrade) -> Double {
        Double(trade.quantityHundredMillionthShares) / 100_000_000 * (trade.kind == .buy ? 1 : -1)
    }

    private struct Position {
        let id: String
        let symbol: String
        /// The last day the price and, for foreign shares, the exchange rate can still be used.
        let usableUntil: String
        /// Sold out with nothing bought after the quotes ended, as after a delisting: the last price is
        /// carried to the sale, whose amount settles the result.
        let exits: Bool
        let trades: [StockTrade]
        let history: MarketHistory
        var prices: SeriesCursor
        var nextTrade = 0
        var held = 0.0
        /// Undoes the restatement, so prices and dividends match share counts of that day.
        func splitFactor(after date: String) -> Double {
            history.splits.reduce(1) { $1.date > date && $1.value > 0 ? $0 * $1.value : $0 }
        }
        func held(before date: String) -> Double {
            trades.prefix { $0.date < date }.reduce(0) { $0 + TimeWeightedReturn.shares($1) }
        }
    }

    /// Daily returns in two steps: the market moves yesterday's shares (with their gross dividends),
    /// then the day's trades are compared with the closing price. A trade at that price changes nothing.
    static func portfolio(_ holdings: [PerformanceHolding], fx: [String: [PricePoint]]) -> PortfolioPerformance {
        var result = PortfolioPerformance()
        var positions: [Position] = []
        for holding in holdings {
            let trades = holding.trades.sorted { $0.date < $1.date }
            guard let first = trades.first else { continue }
            guard let history = holding.history,
                  lastValue(history.prices, onOrBefore: first.date) != nil,
                  rate(history.currency, on: first.date, fx: fx) != nil else {
                result.excludedSymbols.append(holding.symbol)
                continue
            }
            let code = currencyCode(history.currency).code
            let priced = history.prices.last?.date ?? first.date
            let pricedUntil = code == "PLN" ? priced : min(priced, fx[code]?.last?.date ?? priced)
            let usableUntil = SavingsDates.date(pricedUntil).map {
                SavingsDates.text(SavingsDates.adding(days: freshDays, to: $0))
            } ?? pricedUntil
            let exits = abs(trades.reduce(0) { $0 + shares($1) }) < 0.000_000_01
                && !trades.contains { $0.kind == .buy && $0.date > usableUntil }
            let position = Position(id: holding.id, symbol: holding.symbol, usableUntil: usableUntil, exits: exits,
                                    trades: trades, history: history, prices: SeriesCursor(history.prices))
            // A wrong share count would distort the whole portfolio many times over, so leave it out.
            let splits = history.splits.sorted { $0.date < $1.date }
            var forward = false, reverse = false
            for (number, split) in splits.enumerated()
            where split.value > 0 && split.value != 1 && split.date > first.date
                && position.held(before: split.date) > 0.000_000_01 {
                let next = number + 1 < splits.count ? splits[number + 1].date : "9999"
                let kind: StockTradeKind = split.value > 1 ? .buy : .sell
                if !trades.contains(where: {
                    $0.kind == kind && $0.amountCents == 0 && $0.date >= split.date && $0.date < next
                }) {
                    if split.value > 1 { forward = true } else { reverse = true }
                }
            }
            if forward { result.unrecordedSplits.append(holding.symbol) }
            if reverse { result.unrecordedReverseSplits.append(holding.symbol) }
            if !forward && !reverse { positions.append(position) }
        }
        result.excludedSymbols.sort()
        result.unrecordedSplits.sort()
        result.unrecordedReverseSplits.sort()
        guard let start = positions.compactMap({ $0.trades.first?.date }).min() else { return result }

        let days = Set(positions.flatMap { $0.history.prices.map(\.date) })
            .filter { $0 >= start }.sorted()
        guard !days.isEmpty else { return result }
        var previous = previousDay(start)
        var previousValue = 0.0
        var level = 1.0
        result.index = [PricePoint(date: previous, value: level)]
        result.values = [PricePoint(date: previous, value: 0)]
        result.includedIDs = Set(positions.map(\.id))
        for day in days {
            let stale = positions.filter { position in
                (position.held > 0.000_000_01
                    || position.trades.dropFirst(position.nextTrade).contains { $0.date <= day })
                    && !position.exits && day > position.usableUntil
            }
            if !stale.isEmpty {
                result.staleSymbols = stale.map(\.symbol).sorted()
                break
            }
            var value = 0.0, carried = 0.0, bought = 0.0, sold = 0.0, dividends = 0.0
            for i in positions.indices {
                let history = positions[i].history
                let price = positions[i].prices.value(on: day)
                let dayRate = rate(history.currency, on: day, fx: fx)
                // Yesterday's shares at today's price, still counted in yesterday's split units.
                if positions[i].held > 0.000_000_01, let price, let dayRate {
                    carried += positions[i].held * price * positions[i].splitFactor(after: previous) * dayRate
                }
                for dividend in history.dividends where dividend.date > previous && dividend.date <= day {
                    let amount = dividend.value * positions[i].splitFactor(after: dividend.date)
                    dividends += max(positions[i].held(before: dividend.date), 0) * amount
                        * (rate(history.currency, on: dividend.date, fx: fx) ?? 0)
                }
                while positions[i].nextTrade < positions[i].trades.count,
                      positions[i].trades[positions[i].nextTrade].date <= day {
                    let trade = positions[i].trades[positions[i].nextTrade]
                    let amount = Double(trade.effectiveAmountPLNCents) / 100
                    if trade.kind == .buy { bought += amount } else { sold += amount }
                    positions[i].held += shares(trade)
                    positions[i].nextTrade += 1
                }
                guard positions[i].held > 0.000_000_01, let price, let dayRate else { continue }
                value += positions[i].held * price * positions[i].splitFactor(after: day) * dayRate
            }
            if previousValue > 0 { level *= (carried + dividends) / previousValue }
            if carried + bought > 0 { level *= (value + sold) / (carried + bought) }
            result.index.append(PricePoint(date: day, value: level))
            result.values.append(PricePoint(date: day, value: value))
            previous = day
            previousValue = value
        }
        return result
    }

    /// An index with distributions reinvested, expressed in PLN.
    static func totalReturnPLN(_ history: MarketHistory, fx: [String: [PricePoint]]) -> [PricePoint] {
        var result: [PricePoint] = []
        var level = 1.0
        var previous: PricePoint?
        for price in history.prices where price.value > 0 {
            if let previous {
                let paid = history.dividends
                    .filter { $0.date > previous.date && $0.date <= price.date }
                    .reduce(0) { $0 + $1.value }
                level *= (price.value + paid) / previous.value
            }
            previous = price
            if let rate = rate(history.currency, on: price.date, fx: fx) {
                result.append(PricePoint(date: price.date, value: level * rate))
            }
        }
        return result
    }

    /// Weighted series brought back to the weights at every month end.
    static func mixed(_ parts: [(series: [PricePoint], weight: Double)]) -> [PricePoint] {
        guard let start = parts.compactMap({ $0.series.first?.date }).max(),
              let end = parts.compactMap({ $0.series.last?.date }).min(),
              parts.allSatisfy({ !$0.series.isEmpty }), start <= end else { return [] }
        let days = Set(parts.flatMap { $0.series.map(\.date) }).filter { $0 >= start && $0 <= end }.sorted()
        var cursors = parts.map { SeriesCursor($0.series) }
        var anchors: [Double] = []
        var anchorLevel = 1.0
        var result: [PricePoint] = []
        for (position, day) in days.enumerated() {
            let values = cursors.indices.map { cursors[$0].value(on: day) ?? 0 }
            if anchors.isEmpty { anchors = values }
            let level = anchorLevel * parts.indices.reduce(0) { $0 + parts[$1].weight * values[$1] / anchors[$1] }
            result.append(PricePoint(date: day, value: level))
            if position + 1 < days.count, days[position + 1].prefix(7) != day.prefix(7) {
                anchors = values
                anchorLevel = level
            }
        }
        return result
    }
}

/// Downloaded indices and funds standing in for indices that are not available.
enum BenchmarkSource: String, CaseIterable {
    case msciWorld, sp500, wig20, stoxx600, topix

    var symbol: String {
        switch self {
        case .msciWorld: return "IWDA.AS"
        case .sp500: return "^SP500TR"
        case .wig20: return "ETFBW20TR.WA"
        case .stoxx600: return "EXSA.DE"
        case .topix: return "1306.T"
        }
    }
}

enum PerformanceRange: String, CaseIterable, Identifiable {
    case yearToDate = "Od początku roku"
    case oneYear = "1 rok"
    case threeYears = "3 lata"
    case all = "Całość"

    var id: String { rawValue }

    /// The day whose close the range is measured from; nil for the whole history.
    func start(today: String) -> String? {
        guard let date = SavingsDates.date(today) else { return nil }
        switch self {
        case .yearToDate:
            return Int(today.prefix(4)).map { String(format: "%04d-12-31", $0 - 1) }
        case .oneYear: return SavingsDates.text(SavingsDates.adding(months: -12, to: date))
        case .threeYears: return SavingsDates.text(SavingsDates.adding(months: -36, to: date))
        case .all: return nil
        }
    }
}

struct PerformanceComparison {
    enum Kind: String, CaseIterable {
        case portfolio, msciWorld, sp500, wig20, wig, mixed

        var title: String {
            switch self {
            case .portfolio: return "Mój portfel"
            case .msciWorld: return "MSCI World (ETF)"
            case .sp500: return "S&P 500 TR"
            case .wig20: return "WIG20TR (ETF)"
            case .wig: return "WIG"
            case .mixed: return "Mieszany"
            }
        }
    }

    struct Line: Identifiable {
        let kind: Kind
        /// Rebased to 100 at the start of the range.
        let points: [PricePoint]
        var id: String { kind.rawValue }
        var returnPercent: Double { (points.last?.value ?? 100) - 100 }
    }

    var lines: [Line] = []
    var notes: [String] = []
    var mixedUsesWIG = false
    /// The day whose close every line starts from.
    var startDate: String? = nil

    /// Portfolio minus the line in percentage points; nil unless both end on the same day.
    func difference(to line: Line) -> Double? {
        guard let own = lines.first(where: { $0.kind == .portfolio }), line.kind != .portfolio,
              own.points.last?.date == line.points.last?.date else { return nil }
        return own.returnPercent - line.returnPercent
    }

    /// The last of the sorted days in every month.
    static func monthEnds(_ days: [String]) -> [String] {
        days.indices.filter { $0 == days.count - 1 || days[$0].prefix(7) != days[$0 + 1].prefix(7) }
            .map { days[$0] }
    }

    static func build(portfolio: [PricePoint], sources: [BenchmarkSource: [PricePoint]], wig: [PricePoint],
                      range: PerformanceRange, today: String) -> PerformanceComparison {
        var comparison = PerformanceComparison()
        guard let first = portfolio.first?.date, let end = portfolio.last?.date else { return comparison }
        let base = max(range.start(today: today) ?? first, first)
        guard base < end else { return comparison }
        // One point per month, so that all lines share their dates.
        let dates = [base] + monthEnds(portfolio.map(\.date).filter { $0 > base })

        comparison.startDate = base
        if let asked = range.start(today: today), asked < first {
            comparison.notes.append("Historia portfela zaczyna się \(first), więc zakres jest krótszy niż „\(range.rawValue)”.")
        }
        if !isFresh(end, on: today) {
            comparison.notes.append("Wynik portfela kończy się \(end). Pobierz historię notowań ponownie.")
        }

        /// The value on the day, unless the series has not been published around it.
        func value(_ series: [PricePoint], on date: String) -> Double? {
            var low = 0, high = series.count
            while low < high {
                let middle = (low + high) / 2
                if series[middle].date <= date { low = middle + 1 } else { high = middle }
            }
            return low > 0 && isFresh(series[low - 1].date, on: date) ? series[low - 1].value : nil
        }
        /// The last day reached from the base without a hole, so nothing is carried across missing months.
        /// One pass over the series: the whole history is re-read on every redraw.
        func reach(_ series: [PricePoint]) -> String? {
            guard value(series, on: base) != nil else { return nil }
            var last: String?
            for point in series {
                if point.date > base, let last, !isFresh(last, on: point.date) { break }
                last = point.date
            }
            return last
        }
        func add(_ kind: Kind, _ series: [PricePoint]) {
            var points: [PricePoint] = []
            if let reach = reach(series), let start = value(series, on: base), start > 0 {
                // The line ends at the first hole.
                points = dates.prefix { isFresh(reach, on: $0) }.compactMap { date in
                    value(series, on: date).map {
                        PricePoint(date: date, value: date == base ? 100 : $0 / start * 100)
                    }
                }
            }
            // A single point is not a line.
            guard points.count > 1 else {
                if !series.isEmpty || kind != .wig {
                    comparison.notes.append("\(kind.title): brak danych z początku zakresu.")
                }
                return
            }
            comparison.lines.append(Line(kind: kind, points: points))
        }

        add(.portfolio, portfolio)
        add(.msciWorld, sources[.msciWorld] ?? [])
        add(.sp500, sources[.sp500] ?? [])
        add(.wig20, sources[.wig20] ?? [])
        add(.wig, wig)

        comparison.mixedUsesWIG = reach(wig).map { isFresh($0, on: end) } ?? false
        if !wig.isEmpty && !comparison.mixedUsesWIG {
            comparison.notes.append("Plik WIG nie obejmuje całego zakresu, więc benchmark mieszany używa WIG20TR.")
        }
        add(.mixed, TimeWeightedReturn.mixed([
            (comparison.mixedUsesWIG ? wig : sources[.wig20] ?? [], 0.40),
            (sources[.sp500] ?? [], 0.40),
            (sources[.stoxx600] ?? [], 0.18),
            (sources[.topix] ?? [], 0.02)
        ]))
        return comparison
    }
}

/// Daily WIG closes exported to CSV, for example from Stooq.
enum BenchmarkCSV {
    static func parse(_ text: String) -> [PricePoint]? {
        var lines = text.replacingOccurrences(of: "\u{feff}", with: "")
            .components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        let header = lines.removeFirst()
        let separator: Character = header.contains(";") ? ";" : header.contains("\t") ? "\t" : ","
        let names = header.split(separator: separator, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"<>")).lowercased() }
        guard let dateColumn = names.firstIndex(where: { $0 == "data" || $0 == "date" }),
              let closeColumn = names.firstIndex(where: {
                  ["zamkniecie", "zamknięcie", "close"].contains($0)
              }) else { return nil }
        var byDate: [String: Double] = [:]
        for line in lines {
            let fields = line.split(separator: separator, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"")) }
            guard fields.count > max(dateColumn, closeColumn) else { continue }
            var date = fields[dateColumn]
            let parts = date.split(separator: ".")
            if parts.count == 3 && parts[2].count == 4 { date = "\(parts[2])-\(parts[1])-\(parts[0])" }
            var number = fields[closeColumn].replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "\u{00a0}", with: "")
            if separator != "," { number = number.replacingOccurrences(of: ",", with: ".") }
            guard SavingsDates.date(date) != nil, let value = Double(number), value > 0, value.isFinite
            else { continue }
            byDate[date] = value
        }
        return byDate.isEmpty ? nil : byDate.keys.sorted().map { PricePoint(date: $0, value: byDate[$0]!) }
    }
}

extension BudgetDocument {
    mutating func mergeWIGHistory(_ points: [PricePoint]) {
        var byDate = Dictionary((wigHistory ?? []).map { ($0.date, $0.value) }, uniquingKeysWith: { _, last in last })
        for point in points { byDate[point.date] = point.value }
        wigHistory = byDate.isEmpty ? nil : byDate.keys.sorted().map { PricePoint(date: $0, value: byDate[$0]!) }
    }
}
