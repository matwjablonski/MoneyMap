import Foundation
import Testing
@testable import MyWallet

private func points(_ values: [(String, Double)]) -> [PricePoint] {
    values.map { PricePoint(date: $0.0, value: $0.1) }
}

private func history(_ prices: [(String, Double)], currency: String = "PLN",
                     dividends: [(String, Double)] = [], splits: [(String, Double)] = []) -> MarketHistory {
    MarketHistory(currency: currency, prices: points(prices), dividends: points(dividends), splits: points(splits))
}

private func trade(_ date: String, _ kind: StockTradeKind, shares: Int, zloty: Double) -> StockTrade {
    StockTrade(id: UUID().uuidString, date: date, kind: kind,
               quantityHundredMillionthShares: shares * 100_000_000,
               amountCents: Int((zloty * 100).rounded()))
}

private func performance(_ trades: [StockTrade], _ prices: MarketHistory?,
                         fx: [String: [PricePoint]] = [:]) -> PortfolioPerformance {
    TimeWeightedReturn.portfolio([PerformanceHolding(id: "A", symbol: "AAA", trades: trades, history: prices)],
                                 fx: fx)
}

private func close(_ value: Double?, _ expected: Double) -> Bool {
    value.map { abs($0 - expected) < 0.000_001 } ?? false
}

@Test func buyingAndSellingAtTheMarketPriceDoesNotChangeTheTimeWeightedReturn() {
    let prices = history([("2026-01-02", 10), ("2026-01-05", 11), ("2026-01-06", 12), ("2026-01-07", 15)])
    let result = performance([trade("2026-01-02", .buy, shares: 1, zloty: 10),
                              trade("2026-01-05", .buy, shares: 100, zloty: 1_100),
                              trade("2026-01-06", .sell, shares: 100, zloty: 1_200)], prices)
    #expect(result.index.first == PricePoint(date: "2026-01-01", value: 1))
    #expect(close(result.index.last?.value, 1.5))
}

@Test func costsAboveTheClosingPriceLowerTheReturn() {
    let result = performance([trade("2026-01-02", .buy, shares: 1, zloty: 10.5)],
                             history([("2026-01-02", 10)]))
    #expect(close(result.index.last?.value, 10 / 10.5))
}

@Test func timeWithoutSharesIsNeutral() {
    let prices = history([("2026-01-02", 10), ("2026-01-05", 20), ("2026-01-06", 5), ("2026-01-07", 6)])
    let result = performance([trade("2026-01-02", .buy, shares: 1, zloty: 10),
                              trade("2026-01-05", .sell, shares: 1, zloty: 20),
                              trade("2026-01-07", .buy, shares: 1, zloty: 6)], prices)
    #expect(close(result.index.last?.value, 2))
}

@Test func aSplitRecordedAsAFreePurchaseIsNeutral() {
    // Yahoo restates old prices after a split: 100 before a 4:1 split is reported as 25.
    let prices = history([("2026-01-02", 25), ("2026-01-05", 25), ("2026-01-06", 25)],
                         splits: [("2026-01-06", 4)])
    let recorded = performance([trade("2026-01-02", .buy, shares: 1, zloty: 100),
                                trade("2026-01-06", .buy, shares: 3, zloty: 0)], prices)
    #expect(recorded.index.allSatisfy { close($0.value, 1) })
    #expect(recorded.unrecordedSplits.isEmpty)

    let missing = performance([trade("2026-01-02", .buy, shares: 1, zloty: 100)], prices)
    #expect(missing.unrecordedSplits == ["AAA"])
    #expect(missing.index.isEmpty)
}

@Test func aReverseSplitNeedsAFreeSaleAndIsNeverShownAsAGain() {
    // Ten old shares at 10 become one share at 100.
    let prices = history([("2026-01-02", 100), ("2026-01-06", 100)], splits: [("2026-01-06", 0.1)])
    let buy = trade("2026-01-02", .buy, shares: 10, zloty: 100)
    let missing = performance([buy], prices)
    #expect(missing.unrecordedReverseSplits == ["AAA"])
    #expect(missing.index.isEmpty)
    let recorded = performance([buy, trade("2026-01-06", .sell, shares: 9, zloty: 0)], prices)
    #expect(recorded.unrecordedReverseSplits.isEmpty)
    #expect(recorded.index.allSatisfy { close($0.value, 1) })
}

@Test func aLaterFreePurchaseDoesNotHideAnEarlierUnrecordedSplit() {
    let prices = history([("2026-01-02", 25), ("2026-01-06", 25), ("2026-03-02", 25)],
                         splits: [("2026-01-06", 2), ("2026-03-02", 2)])
    let result = performance([trade("2026-01-02", .buy, shares: 1, zloty: 100),
                              trade("2026-03-02", .buy, shares: 1, zloty: 0)], prices)
    #expect(result.unrecordedSplits == ["AAA"])
}

@Test func theIndexStopsWhereAHeldCompanyRunsOutOfPrices() {
    let buy = [trade("2026-01-02", .buy, shares: 1, zloty: 10)]
    let result = TimeWeightedReturn.portfolio([
        PerformanceHolding(id: "A", symbol: "OLD", trades: buy,
                           history: history([("2026-01-02", 10), ("2026-01-05", 10)])),
        PerformanceHolding(id: "B", symbol: "NEW", trades: buy,
                           history: history([("2026-01-02", 10), ("2026-01-12", 11), ("2026-02-02", 12)]))
    ], fx: [:])
    #expect(result.index.last?.date == "2026-01-12")
    #expect(result.staleSymbols == ["OLD"])

    let staleRate = performance([trade("2026-01-02", .buy, shares: 1, zloty: 40)],
                                history([("2026-01-02", 10), ("2026-02-02", 10)], currency: "USD"),
                                fx: ["USD": points([("2026-01-02", 4)])])
    #expect(staleRate.index.last?.date == "2026-01-02")
    #expect(staleRate.staleSymbols == ["AAA"])
}

@Test func aSoldCompanyMayRunOutOfPrices() {
    let result = TimeWeightedReturn.portfolio([
        PerformanceHolding(id: "A", symbol: "GONE",
                           trades: [trade("2026-01-02", .buy, shares: 1, zloty: 10),
                                    trade("2026-01-05", .sell, shares: 1, zloty: 10)],
                           history: history([("2026-01-02", 10), ("2026-01-05", 10)])),
        PerformanceHolding(id: "B", symbol: "NEW", trades: [trade("2026-01-02", .buy, shares: 1, zloty: 10)],
                           history: history([("2026-01-02", 10), ("2026-02-02", 12)]))
    ], fx: [:])
    #expect(result.index.last?.date == "2026-02-02")
    #expect(result.staleSymbols.isEmpty)
}

@Test func aWIGFileWithAGapIsNeitherDrawnAcrossItNorMixed() {
    let gapped = points([("2025-02-03", 1), ("2026-01-30", 20), ("2026-02-13", 20)])
    let comparison = PerformanceComparison.build(portfolio: portfolioIndex, sources: sources, wig: gapped,
                                                 range: .yearToDate, today: "2026-02-13")
    #expect(!comparison.mixedUsesWIG)
    #expect(!comparison.lines.contains { $0.kind == .wig })
    let inside = points([("2025-12-31", 20), ("2026-01-30", 20), ("2026-02-13", 20)])
    let holed = PerformanceComparison.build(portfolio: portfolioIndex, sources: sources, wig: inside,
                                            range: .yearToDate, today: "2026-02-13")
    #expect(!holed.mixedUsesWIG)
}

@Test func onlyLinesReachingThePortfoliosLastDayAreComparable() throws {
    var short = sources
    short[.sp500] = levels(1.5, until: "2026-01-30")
    let comparison = PerformanceComparison.build(portfolio: portfolioIndex, sources: short, wig: [],
                                                 range: .yearToDate, today: "2026-02-13")
    let sp500 = try #require(comparison.lines.first { $0.kind == .sp500 })
    let world = try #require(comparison.lines.first { $0.kind == .msciWorld })
    #expect(comparison.difference(to: sp500) == nil)
    #expect(close(comparison.difference(to: world), 25 - 10))
}

@Test func theComparisonSaysWhenItIsShorterOrOlderThanAsked() {
    let longer = PerformanceComparison.build(portfolio: portfolioIndex, sources: sources, wig: [],
                                             range: .threeYears, today: "2026-02-13")
    #expect(longer.startDate == "2025-11-28")
    #expect(longer.notes.contains { $0.contains("2025-11-28") })
    let old = PerformanceComparison.build(portfolio: portfolioIndex, sources: sources, wig: [],
                                          range: .all, today: "2026-04-01")
    #expect(old.notes.contains { $0.contains("2026-02-13") })
}

@Test func dividendsCountForSharesHeldBeforeTheExDate() {
    let prices = history([("2026-01-02", 10), ("2026-01-05", 10), ("2026-01-06", 10)],
                         dividends: [("2026-01-05", 1)])
    let held = performance([trade("2026-01-02", .buy, shares: 2, zloty: 20)], prices)
    #expect(close(held.index.last?.value, 1.1))
    let boughtOnExDate = performance([trade("2026-01-05", .buy, shares: 2, zloty: 20)], prices)
    #expect(close(boughtOnExDate.index.last?.value, 1))
}

@Test func foreignSharesFollowTheExchangeRateAndPenceAreHundredths() {
    let fx = ["USD": points([("2026-01-02", 4), ("2026-01-05", 4.4)]),
              "GBP": points([("2026-01-02", 5)])]
    let usd = performance([trade("2026-01-02", .buy, shares: 1, zloty: 40)],
                          history([("2026-01-02", 10), ("2026-01-05", 10)], currency: "USD"), fx: fx)
    #expect(close(usd.index.last?.value, 1.1))
    let pence = performance([trade("2026-01-02", .buy, shares: 1, zloty: 10)],
                            history([("2026-01-02", 200)], currency: "GBp"), fx: fx)
    #expect(close(pence.index.last?.value, 1))
}

@Test func companiesWithoutHistoryFromTheFirstPurchaseAreLeftOut() {
    let buy = [trade("2026-01-02", .buy, shares: 1, zloty: 10)]
    for prices in [nil, history([("2026-01-05", 10)]), history([("2026-01-02", 10)], currency: "USD")] {
        let result = performance(buy, prices)
        #expect(result.excludedSymbols == ["AAA"])
        #expect(result.index.isEmpty)
    }
}

@Test func totalReturnReinvestsDistributionsAndConvertsToZloty() {
    let series = TimeWeightedReturn.totalReturnPLN(
        history([("2026-01-02", 100), ("2026-01-05", 100), ("2026-01-06", 110)], currency: "EUR",
                dividends: [("2026-01-05", 10)]),
        fx: ["EUR": points([("2026-01-02", 4), ("2026-01-06", 5)])])
    #expect(series.map(\.date) == ["2026-01-02", "2026-01-05", "2026-01-06"])
    #expect(close(series[1].value / series[0].value, 1.1))
    #expect(close(series[2].value / series[0].value, 1.1 * 1.1 * 1.25))
}

@Test func mixedBenchmarkReturnsToItsWeightsEveryMonth() {
    let rising = points([("2026-01-01", 1), ("2026-01-30", 2), ("2026-02-27", 4)])
    let flat = points([("2026-01-01", 1), ("2026-01-30", 1), ("2026-02-27", 1)])
    let mixed = TimeWeightedReturn.mixed([(rising, 0.5), (flat, 0.5)])
    #expect(mixed.map(\.value) == [1, 1.5, 2.25])
}

/// Adds a point every week, as daily data would have, without moving the month ends.
private func weekly(_ values: [(String, Double)]) -> [PricePoint] {
    var result: [PricePoint] = []
    for point in points(values) {
        while let last = result.last, let date = SavingsDates.date(last.date) {
            let next = SavingsDates.text(SavingsDates.adding(days: 7, to: date))
            guard next < point.date else { break }
            result.append(PricePoint(date: next, value: last.value))
        }
        result.append(point)
    }
    return result
}

private let portfolioIndex = weekly([("2025-11-28", 1), ("2025-12-31", 1.2), ("2026-01-30", 1.32),
                                     ("2026-02-13", 1.5)])

private func levels(_ factor: Double, until end: String = "2026-02-13") -> [PricePoint] {
    weekly([("2025-11-28", 10), ("2025-12-31", 20), ("2026-01-30", 20 * factor), ("2026-02-13", 20 * factor)]
        .filter { $0.0 <= end })
}

private let sources: [BenchmarkSource: [PricePoint]] = [
    .msciWorld: levels(1.1), .sp500: levels(1.5), .wig20: levels(1.2), .stoxx600: levels(1.1), .topix: levels(1)
]

@Test func comparisonStartsEveryLineAt100AtTheStartOfTheRange() throws {
    let comparison = PerformanceComparison.build(portfolio: portfolioIndex, sources: sources, wig: [],
                                                 range: .yearToDate, today: "2026-02-13")
    let portfolio = try #require(comparison.lines.first { $0.kind == .portfolio })
    #expect(portfolio.points.map(\.date) == ["2025-12-31", "2026-01-30", "2026-02-13"])
    #expect(portfolio.points.first?.value == 100)
    #expect(close(portfolio.returnPercent, 25))
    #expect(close(comparison.lines.first { $0.kind == .sp500 }?.returnPercent, 50))
    #expect(comparison.lines.map(\.kind) == [.portfolio, .msciWorld, .sp500, .wig20, .mixed])
    // 40% WIG20TR, 40% S&P 500, 18% STOXX 600, 2% TOPIX over one month.
    #expect(close(comparison.lines.last?.returnPercent, 0.4 * 20 + 0.4 * 50 + 0.18 * 10))
}

@Test func importedWIGReplacesWIG20InTheMixOnlyWhenItCoversTheRange() {
    let full = PerformanceComparison.build(portfolio: portfolioIndex, sources: sources, wig: levels(2),
                                           range: .yearToDate, today: "2026-02-13")
    #expect(full.lines.map(\.kind) == [.portfolio, .msciWorld, .sp500, .wig20, .wig, .mixed])
    #expect(full.mixedUsesWIG)
    #expect(close(full.lines.last?.returnPercent, 0.4 * 100 + 0.4 * 50 + 0.18 * 10))

    let stale = PerformanceComparison.build(portfolio: portfolioIndex, sources: sources,
                                            wig: levels(2, until: "2026-01-30"),
                                            range: .yearToDate, today: "2026-02-13")
    #expect(!stale.mixedUsesWIG)
    #expect(stale.lines.first { $0.kind == .wig }?.points.last?.date == "2026-01-30")
    #expect(stale.notes.contains { $0.contains("WIG20TR") })
}

@Test func wholeHistoryStartsOnTheDayBeforeTheFirstPurchase() {
    let comparison = PerformanceComparison.build(portfolio: portfolioIndex, sources: sources, wig: [],
                                                 range: .all, today: "2026-02-13")
    #expect(comparison.lines.first?.points.map(\.date)
            == ["2025-11-28", "2025-12-31", "2026-01-30", "2026-02-13"])
    #expect(close(comparison.lines.first?.returnPercent, 50))
}

@Test func wigFilesFromStooqAndSemicolonExportsAreRead() {
    let stooq = "\u{feff}Data,Otwarcie,Najwyzszy,Najnizszy,Zamkniecie,Wolumen\r\n2026-01-02,1,2,0.5,101.25,7\r\n2026-01-05,1,2,0.5,102,7\r\n"
    #expect(BenchmarkCSV.parse(stooq) == points([("2026-01-02", 101.25), ("2026-01-05", 102)]))
    let semicolon = "Date;Close\n05.01.2026;102 000,50\nrubbish;1\n02.01.2026;101"
    #expect(BenchmarkCSV.parse(semicolon) == points([("2026-01-02", 101), ("2026-01-05", 102_000.5)]))
    #expect(BenchmarkCSV.parse("a,b\n1,2") == nil)
    #expect(BenchmarkCSV.parse("Data,Zamkniecie\n") == nil)
}

@Test func importedWIGMergesByDateAndPersists() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.mergeWIGHistory(points([("2026-01-02", 1), ("2026-01-05", 2)]))
    document.mergeWIGHistory(points([("2026-01-05", 3), ("2026-01-06", 4)]))
    let restored = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(restored.wigHistory == points([("2026-01-02", 1), ("2026-01-05", 3), ("2026-01-06", 4)]))
}

@Test func yahooHistoryUsesExchangeDatesAndKeepsSplitsAndDividends() throws {
    // 2026-01-01 23:00 UTC is already 2 January in Tokyo (+9 h).
    let json = #"{"chart":{"result":[{"meta":{"currency":"JPY","gmtoffset":32400},"timestamp":[1767308400,1767567600],"events":{"dividends":{"a":{"amount":2.5,"date":1767567600}},"splits":{"b":{"date":1767567600,"numerator":10,"denominator":1}}},"indicators":{"quote":[{"close":[100.5,null]}]}}]}}"#
    let decoded = try YahooHistoryClient.decode(Data(json.utf8))
    #expect(decoded == history([("2026-01-02", 100.5)], currency: "JPY",
                               dividends: [("2026-01-05", 2.5)], splits: [("2026-01-05", 10)]))
    #expect(YahooHistoryClient.url(symbol: "^SP500TR", from: "2026-01-02", to: "2026-01-05")?
        .absoluteString.contains("/%5ESP500TR?") == true)
    #expect(YahooHistoryClient.url(symbol: "bad symbol", from: "2026-01-02", to: "2026-01-05") == nil)
}

@Test func nbpRatesAreRequestedInRangesOfAtMostAYear() {
    let ranges = NBPHistoryClient.ranges(from: "2024-01-01", to: "2026-01-10")
    #expect(ranges.first?.0 == "2024-01-01")
    #expect(ranges.last?.1 == "2026-01-10")
    #expect(ranges.count == 3)
    for (start, end) in ranges {
        #expect(SavingsDates.days(from: SavingsDates.date(start)!, to: SavingsDates.date(end)!) <= 366)
    }
    #expect(NBPHistoryClient.ranges(from: "2026-01-10", to: "2026-01-01").isEmpty)
}

private struct StubHistory: MarketHistoryFetching {
    let failing: Set<String>
    func fetchHistory(symbol: String, from: String, to: String) async throws -> MarketHistory {
        if failing.contains(symbol) { throw StockMarketPriceError.unavailable }
        return history([(from, 10)], currency: symbol == "XYZ" ? "USD" : "PLN")
    }
}

private struct StubRates: FXHistoryFetching {
    func fetchRates(code: String, from: String, to: String) async throws -> [PricePoint] {
        points([(from, 4)])
    }
}

private struct StubCPI: CPIFetching {
    func fetchCPI() async throws -> [PricePoint] { points([("2026-01", 100)]) }
}

private struct StubReference: ReferenceRateFetching {
    var fails = false
    func fetchReferenceRates() async throws -> [PricePoint] {
        if fails { throw StockMarketPriceError.unavailable }
        return points([("2026-03-05", 0.0375)])
    }
}

@MainActor @Test func historyIsDownloadedOnceAndSurvivesLaterFailures() async throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let added = document.upsertStockInstrument(StockInstrument(
        id: "XYZ", symbol: "XYZ", name: "XYZ", pricePerShareTenThousandthPLN: 1))
    let bought = document.upsertStockTrade(trade("2026-03-10", .buy, shares: 1, zloty: 1),
                                           instrumentID: "XYZ", account: .ike)
    #expect(added && bought)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }

    let model = PerformanceModel(cacheURL: url, history: StubHistory(failing: []), rates: StubRates(), prices: StubCPI(),
                                 references: StubReference())
    await model.refresh(document: document)
    #expect(model.errors.isEmpty)
    #expect(model.cache.histories["XYZ"]?.currency == "USD")
    #expect(model.cache.histories["^SP500TR"] != nil)
    // A margin before the first purchase gives the first day a price to start from.
    #expect(model.cache.histories["XYZ"]?.prices.first?.date == "2026-02-24")
    #expect(model.cache.rates["USD"]?.isEmpty == false)
    #expect(model.cache.cpi == points([("2026-01", 100)]))
    #expect(model.cache.referenceRates == points([("2026-03-05", 0.0375)]))

    let reopened = PerformanceModel(cacheURL: url, history: StubHistory(failing: ["XYZ"]), rates: StubRates(), prices: StubCPI(),
                                 references: StubReference())
    #expect(reopened.cache == model.cache)
    #expect(reopened.errors.isEmpty)
    await reopened.refresh(document: document)
    #expect(reopened.errors.contains { $0.hasPrefix("XYZ") })
    #expect(reopened.cache.histories["XYZ"] != nil)
    let withoutRates = PerformanceModel(cacheURL: url, history: StubHistory(failing: []), rates: StubRates(),
                                        prices: StubCPI(), references: StubReference(fails: true))
    await withoutRates.refresh(document: document)
    #expect(withoutRates.cache.referenceRates == points([("2026-03-05", 0.0375)]))
    #expect(withoutRates.errors.contains { $0.hasPrefix("Stopa NBP:") })
    await reopened.refresh(document: document)
    let afterRestart = PerformanceModel(cacheURL: url, history: StubHistory(failing: []), rates: StubRates(), prices: StubCPI(),
                                 references: StubReference())
    #expect(afterRestart.errors == reopened.errors)
}

@Test func shortTenfoldGlitchesInDownloadedPricesAreDropped() {
    let dates = (1...20).map { String(format: "2026-01-%02d", $0) }
    func series(_ values: [Double]) -> [PricePoint] { zip(dates, values).map { PricePoint(date: $0, value: $1) } }
    let glitch = series([380, 38, 37, 390])
    #expect(YahooHistoryClient.withoutGlitches(glitch).map(\.value) == [380, 390])
    // A level that stays is a real change, even a very large one.
    let lasting = series([100] + Array(repeating: 1_000, count: 15))
    #expect(YahooHistoryClient.withoutGlitches(lasting).count == 16)
    #expect(YahooHistoryClient.withoutGlitches(series([100, 160, 90])).count == 3)
    // A collapse in the latest sessions has not bounced back, so it is kept.
    #expect(YahooHistoryClient.withoutGlitches(series([100, 10, 9])).count == 3)
}

@Test func aWIGHoleRightAfterTheStartOfTheRangeIsDetected() {
    // An old export followed by a recent one: nothing between the start of the range and February.
    let holed = weekly([("2025-11-28", 10), ("2025-12-31", 20)])
        + weekly([("2026-02-06", 40), ("2026-02-13", 40)])
    let comparison = PerformanceComparison.build(portfolio: portfolioIndex, sources: sources, wig: holed,
                                                 range: .yearToDate, today: "2026-02-13")
    #expect(!comparison.mixedUsesWIG)
    // A single point is not a line, and must not read as a 0% return.
    #expect(!comparison.lines.contains { $0.kind == .wig })
    #expect(comparison.notes.contains { $0.hasPrefix("WIG:") })
}

@Test func aCompanySoldAfterItsQuotesEndedDoesNotCutTheHistory() {
    // Suspended before a squeeze-out: no prices for weeks, then the shares are bought from the holder.
    let gone = PerformanceHolding(id: "A", symbol: "GONE",
                                  trades: [trade("2026-01-02", .buy, shares: 1, zloty: 10),
                                           trade("2026-02-02", .sell, shares: 1, zloty: 12)],
                                  history: history([("2026-01-02", 10), ("2026-01-05", 10)]))
    let other = PerformanceHolding(id: "B", symbol: "NEW", trades: [trade("2026-01-02", .buy, shares: 1, zloty: 10)],
                                   history: history([("2026-01-02", 10), ("2026-02-02", 10), ("2026-02-03", 10)]))
    let result = TimeWeightedReturn.portfolio([gone, other], fx: [:])
    #expect(result.staleSymbols.isEmpty)
    #expect(result.index.last?.date == "2026-02-03")
    #expect(close(result.index.last?.value, 1.1))
}
