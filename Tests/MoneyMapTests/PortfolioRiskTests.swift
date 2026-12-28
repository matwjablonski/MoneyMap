import Foundation
import Testing
@testable import MoneyMap

private func points(_ values: [(String, Double)]) -> [PricePoint] {
    values.map { PricePoint(date: $0.0, value: $0.1) }
}

private func close(_ value: Double?, _ expected: Double, _ tolerance: Double = 0.000_001) -> Bool {
    value.map { abs($0 - expected) < tolerance } ?? false
}

private func buy(_ date: String, shares: Int, cents: Int) -> StockTrade {
    StockTrade(id: UUID().uuidString, date: date, kind: .buy,
               quantityHundredMillionthShares: shares * 100_000_000, amountCents: cents)
}

/// The Friday of the given week, counted from 2024-01-05.
private func friday(_ week: Int) -> String {
    SavingsDates.text(SavingsDates.adding(days: 7 * week, to: SavingsDates.date("2024-01-05")!))
}

/// A series on consecutive Fridays that changes by the given fractions.
private func weekly(_ returns: [Double]) -> [PricePoint] {
    var level = 1.0
    var result = [PricePoint(date: friday(0), value: level)]
    for (number, change) in returns.enumerated() {
        level *= 1 + change
        result.append(PricePoint(date: friday(number + 1), value: level))
    }
    return result
}

private let alternating = (0..<52).map { $0 % 2 == 0 ? 0.02 : -0.01 }

@Test func drawdownIsMeasuredFromTheHighestLevelSoFar() throws {
    let drawdown = try #require(PortfolioRisk.drawdown(points([
        ("2026-01-02", 1), ("2026-01-05", 1.2), ("2026-01-06", 0.9), ("2026-01-07", 1), ("2026-01-16", 1.3)
    ])))
    #expect(drawdown.series.map(\.date).count == 5)
    #expect(close(drawdown.series[1].value, 0))
    #expect(close(drawdown.maximum, -0.25))
    #expect(drawdown.troughDate == "2026-01-06")
    #expect(drawdown.recoveredDate == "2026-01-16")
    #expect(drawdown.recoveryDays == 10)
    #expect(close(drawdown.current, 0))
}

@Test func anUnrecoveredDrawdownCountsTheDaysSinceItsBottom() throws {
    let drawdown = try #require(PortfolioRisk.drawdown(points([
        ("2026-01-02", 1), ("2026-01-05", 0.8), ("2026-01-15", 0.9)
    ])))
    #expect(close(drawdown.maximum, -0.2))
    #expect(close(drawdown.current, -0.1))
    #expect(drawdown.recoveredDate == nil)
    #expect(drawdown.recoveryDays == 10)
}

@Test func aDeeperFallAfterARecoveryIsNotRecoveredYet() throws {
    let drawdown = try #require(PortfolioRisk.drawdown(points([
        ("2026-01-02", 1), ("2026-01-05", 0.9), ("2026-01-06", 1.1), ("2026-01-07", 0.55)
    ])))
    #expect(close(drawdown.maximum, -0.5))
    #expect(drawdown.troughDate == "2026-01-07")
    #expect(drawdown.recoveredDate == nil)
    #expect(drawdown.recoveryDays == 0)
}

@Test func aCompanyWithLessThanAYearHasNoCorrelationEvenWithItself() {
    let long = PortfolioRisk.Holding(symbol: "A", returns: PortfolioRisk.weeklyReturns(weekly(alternating)))
    let short = PortfolioRisk.Holding(symbol: "B", returns: PortfolioRisk.weeklyReturns(weekly([0.1, -0.1])))
    let table = PortfolioRisk.correlations([long, short])
    #expect(close(table[0][0], 1))
    #expect(table[0][1] == nil && table[1][0] == nil && table[1][1] == nil)
}

@Test func aSeriesThatNeverFellHasNoRecovery() throws {
    let drawdown = try #require(PortfolioRisk.drawdown(points([("2026-01-02", 1), ("2026-01-05", 1.1)])))
    #expect(drawdown.maximum == 0)
    #expect(drawdown.troughDate == nil)
    #expect(drawdown.recoveryDays == nil)
    #expect(PortfolioRisk.drawdown(points([("2026-01-02", 1)])) == nil)
}

@Test func moneyAddedDuringAFallDoesNotHideTheLoss() throws {
    let holding = PerformanceHolding(
        id: "A", symbol: "AAA",
        trades: [buy("2026-01-02", shares: 1, cents: 1_000), buy("2026-01-05", shares: 10, cents: 5_000)],
        history: MarketHistory(currency: "PLN", prices: points([("2026-01-02", 10), ("2026-01-05", 5)])))
    let portfolio = TimeWeightedReturn.portfolio([holding], fx: [:])
    #expect(portfolio.values.last?.value == 55)
    let drawdown = try #require(PortfolioRisk.drawdown(portfolio.index))
    #expect(close(drawdown.maximum, -0.5))
}

@Test func weeklyReturnsUseTheLastDayOfAWeekAndSkipHoles() {
    let returns = PortfolioRisk.weeklyReturns(points([
        ("2026-01-05", 90), ("2026-01-09", 100), ("2026-01-12", 80), ("2026-01-16", 110),
        ("2026-02-06", 200), ("2026-02-13", 100)
    ]))
    #expect(returns.map(\.date) == ["2026-01-16", "2026-02-13"])
    #expect(close(returns.first?.value, 0.1))
    #expect(close(returns.last?.value, -0.5))
}

@Test func weeksWithoutAnySharesDoNotCalmTheVolatility() {
    let index = points([("2026-01-09", 1), ("2026-01-16", 1.1), ("2026-01-23", 1.1), ("2026-01-30", 1.1)])
    let values = points([("2026-01-09", 10), ("2026-01-16", 0), ("2026-01-23", 0), ("2026-01-30", 0)])
    #expect(PortfolioRisk.weeklyReturns(index, values: values).map(\.date) == ["2026-01-16"])
}

@Test func volatilitySharpeAndSortinoAreAnnualisedFromWeeklyReturns() {
    let returns = PortfolioRisk.weeklyReturns(weekly(alternating))
    #expect(returns.count == 52)
    let deviation = (52 * 0.015 * 0.015 / 51).squareRoot()
    #expect(close(PortfolioRisk.volatility(returns), deviation * 52.0.squareRoot()))
    // 5.2% a year is 0.1% a week: the excess returns are 1.9% and -1.1%.
    let rates = points([("2020-01-01", 0.052)])
    #expect(close(PortfolioRisk.sharpe(returns, rates: rates), 0.004 / deviation * 52.0.squareRoot()))
    #expect(close(PortfolioRisk.sortino(returns, rates: rates),
                  0.004 / (0.011 * 0.011 / 2).squareRoot() * 52.0.squareRoot()))
    #expect(PortfolioRisk.sharpe(returns, rates: []) == nil)
    #expect(PortfolioRisk.sortino(returns, rates: []) == nil)
}

@Test func yearlyFiguresNeedAYearOfWeeks() {
    let returns = PortfolioRisk.weeklyReturns(weekly(Array(alternating.dropLast())))
    let rates = points([("2020-01-01", 0.05)])
    #expect(PortfolioRisk.volatility(returns) == nil)
    #expect(PortfolioRisk.sharpe(returns, rates: rates) == nil)
    #expect(PortfolioRisk.sortino(returns, rates: rates) == nil)
    #expect(PortfolioRisk.beta(returns, benchmark: returns) == nil)
    #expect(PortfolioRisk.correlation(returns, returns) == nil)
}

@Test func betaAndCorrelationCompareTheSameWeeks() {
    let benchmark = PortfolioRisk.weeklyReturns(weekly(alternating))
    let doubled = PortfolioRisk.weeklyReturns(weekly(alternating.map { $0 * 2 }))
    let opposite = PortfolioRisk.weeklyReturns(weekly(alternating.map { -$0 }))
    #expect(close(PortfolioRisk.beta(doubled, benchmark: benchmark), 2))
    #expect(close(PortfolioRisk.correlation(doubled, benchmark), 1))
    #expect(close(PortfolioRisk.correlation(opposite, benchmark), -1))
    let flat = PortfolioRisk.weeklyReturns(weekly(Array(repeating: 0, count: 52)))
    #expect(PortfolioRisk.beta(benchmark, benchmark: flat) == nil)
    #expect(PortfolioRisk.correlation(flat, benchmark) == nil)
}

@Test func referenceRatesAreReadFromTheNBPArchive() throws {
    let xml = """
    <?xml version="1.0" encoding="utf-8"?>
    <stopy_procentowe_archiwum>
      <pozycje obowiazuje_od="2026-03-05">
        <pozycja id="ref" oprocentowanie="3,75" />
        <pozycja id="lom" oprocentowanie="4,25" />
      </pozycje>
      <pozycje obowiazuje_od="1998-02-26"><pozycja id="ref" oprocentowanie="24,00" /></pozycje>
    </stopy_procentowe_archiwum>
    """
    #expect(try NBPReferenceRateClient.decode(Data(xml.utf8))
            == points([("1998-02-26", 0.24), ("2026-03-05", 0.0375)]))
    #expect(throws: (any Error).self) { try NBPReferenceRateClient.decode(Data("<html></html>".utf8)) }
}

@MainActor @Test func theLargestHeldCompaniesAreComparedWithEachOther() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    var cache = MarketHistoryCache()
    for (symbol, shares, price) in [("SMALL", 1, 10.0), ("BIG", 2, 100.0), ("SOLD", 1, 500.0)] {
        _ = document.upsertStockInstrument(StockInstrument(
            id: symbol, symbol: symbol, name: symbol, pricePerShareTenThousandthPLN: 1))
        _ = document.upsertStockTrade(buy("2026-01-02", shares: shares, cents: 100),
                                      instrumentID: symbol, account: .ike)
        cache.histories[symbol] = MarketHistory(currency: "PLN", prices: points([("2026-01-02", price)]))
    }
    _ = document.upsertStockTrade(StockTrade(id: "sale", date: "2026-01-03", kind: .sell,
                                             quantityHundredMillionthShares: 100_000_000, amountCents: 100,
                                             platform: StockPosition.platformKey(nil)),
                                  instrumentID: "SOLD", account: .ike)
    let largest = PortfolioRisk.largestHoldings(
        document: document, account: nil, includedIDs: ["SMALL", "BIG", "SOLD"], cache: cache, limit: 10)
    #expect(largest.map(\.symbol) == ["BIG", "SMALL"])
    #expect(PortfolioRisk.largestHoldings(
        document: document, account: nil, includedIDs: ["SMALL", "BIG"], cache: cache, limit: 1)
        .map(\.symbol) == ["BIG"])
    #expect(PortfolioRisk.largestHoldings(
        document: document, account: .ikze, includedIDs: ["SMALL", "BIG"], cache: cache, limit: 10).isEmpty)
}
