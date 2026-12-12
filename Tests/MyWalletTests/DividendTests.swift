import Foundation
import Testing
@testable import MyWallet

private func ok(_ value: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(value, sourceLocation: sourceLocation)
}

private func day(_ text: String) -> Date { SavingsDates.date(text)! }

/// Amounts are in 1/10 000 of the quote currency; `price` is 100,00.
private func instrument(_ dates: [String], amount: Int = 10_000, price: Int? = 1_000_000,
                        fetched: Bool = true) -> StockInstrument {
    var item = StockInstrument(id: "i", symbol: "ABC", name: "ABC", pricePerShareTenThousandthPLN: 1_000_000)
    item.quotePriceTenThousandthCurrencyUnits = price
    if fetched {
        item.dividends = DividendHistory(payments: dates.map { DividendPayment(date: $0, amountTenThousandths: amount) },
                                         fetchedAt: "2026-12-12T00:00:00Z")
    }
    return item
}

private let asOf = SavingsDates.date("2026-12-12")!

@Test func neverFetchedHistoryIsUnknownAndAnEmptyOneMeansNoDividend() {
    #expect(DividendAnalyzer.summary(for: instrument([], fetched: false), asOf: asOf) == nil)
    #expect(DividendAnalyzer.summary(for: instrument([]), asOf: asOf)?.status == DividendStatus.none)
}

@Test func quarterlyPayerShowsFrequencyTrailingSumYieldAndNextDate() throws {
    let summary = try #require(DividendAnalyzer.summary(
        for: instrument(["2026-02-13", "2026-05-15", "2026-08-14", "2026-11-13"], amount: 2_500), asOf: asOf))
    #expect(summary.status == .pays)
    #expect(summary.frequency == .quarterly)
    #expect(summary.trailingTenThousandths == 10_000)
    // 1,00 per year on a price of 100,00 is 1,00%.
    #expect(summary.yieldBasisPoints == 100)
    #expect(summary.lastDate == "2026-11-13")
    #expect(summary.nextExpectedDate != nil)
}

@Test func yearlyAndSemiannualPayersAreRecognised() {
    #expect(DividendAnalyzer.summary(for: instrument(["2024-08-04", "2025-08-04", "2026-08-04"]), asOf: asOf)?.frequency == .annual)
    #expect(DividendAnalyzer.summary(for: instrument(["2025-12-01", "2026-06-01"]), asOf: asOf)?.frequency == .semiannual)
    #expect(DividendAnalyzer.summary(for: instrument(["2026-08-04"]), asOf: asOf)?.frequency == .annual)
}

@Test func oldPaymentsMeanNoDividendAndAMissedQuarterlyPaymentMeansPaused() {
    #expect(DividendAnalyzer.summary(for: instrument(["2024-06-20", "2025-06-27"]), asOf: asOf)?.status == DividendStatus.none)
    let paused = DividendAnalyzer.summary(for: instrument(["2025-12-01", "2026-03-01", "2026-06-01"]), asOf: asOf)
    #expect(paused?.status == .paused)
    #expect(paused?.nextExpectedDate == nil)
}

@Test func futureDatedOrNonPositivePaymentsAreIgnored() {
    let summary = DividendAnalyzer.summary(for: instrument(["2027-01-01"]), asOf: asOf)
    #expect(summary?.status == DividendStatus.none)
}

@Test func forecastScalesTheYieldToThePositionValueAndSkipsNonPayers() throws {
    let paying = try #require(DividendAnalyzer.summary(for: instrument(["2026-08-04"], amount: 20_000), asOf: asOf))
    #expect(paying.yieldBasisPoints == 200)
    #expect(paying.forecastCents(valueCents: 500_000) == 10_000)
    let none = try #require(DividendAnalyzer.summary(for: instrument(["2020-01-01"]), asOf: asOf))
    #expect(none.forecastCents(valueCents: 500_000) == nil)
}

@Test func documentForecastSumsOnlyHeldPayingPositionsAndLegacyFilesLoad() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    var payer = instrument(["2026-08-04"], amount: 20_000)
    payer.id = "p"; payer.symbol = "PAY"
    var other = instrument([]); other.id = "n"; other.symbol = "NON"
    ok(document.upsertStockInstrument(payer))
    ok(document.upsertStockInstrument(other))
    let decoded = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(decoded.allStockInstruments.first { $0.id == "p" }?.dividends == payer.dividends)
    // No positions held yet, so nothing is forecast.
    #expect(document.forecastAnnualDividendsCents(asOf: asOf) == 0)
    let legacy = Data(#"{"id":"x","symbol":"X","name":"X","pricePerShareTenThousandthPLN":10000}"#.utf8)
    #expect(try JSONDecoder().decode(StockInstrument.self, from: legacy).dividends == nil)
}

@Test func documentForecastUsesHeldPositionsOfPayingCompaniesOnly() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    var payer = instrument(["2026-08-04"], amount: 20_000); payer.id = "p"; payer.symbol = "PAY"
    var other = instrument([]); other.id = "n"; other.symbol = "NON"
    ok(document.upsertStockInstrument(payer))
    ok(document.upsertStockInstrument(other))
    let buy = StockTrade(id: "b", date: "2026-01-01", kind: .buy,
                         quantityHundredMillionthShares: 200_000_000, amountCents: 20_000)
    document.stockPositions = [
        StockPosition(id: "1", symbol: "PAY", name: "PAY", account: .ike, trades: [buy],
                      pricePerShareTenThousandthPLN: 1_000_000, instrumentID: "p"),
        StockPosition(id: "2", symbol: "NON", name: "NON", account: .ike, trades: [buy],
                      pricePerShareTenThousandthPLN: 1_000_000, instrumentID: "n")
    ]
    // Two shares at 100,00 zł yielding 2,00%.
    #expect(document.forecastAnnualDividendsCents(asOf: asOf) == 400)
}

private final class DividendClient: StockMarketPriceFetching, @unchecked Sendable {
    var payments: [DividendPayment]?
    var dividendCalls = 0
    let quote: StockMarketQuote
    init(quote: StockMarketQuote, payments: [DividendPayment]?) { self.quote = quote; self.payments = payments }
    func fetchQuote(symbol: String) async throws -> StockMarketQuote { quote }
    func fetchDividends(symbol: String) async throws -> [DividendPayment] {
        dividendCalls += 1
        guard let payments else { throw StockMarketPriceError.unavailable }
        return payments
    }
}

@Test func yahooDividendResponseDecodesAmountsAndDatesAndTreatsMissingEventsAsNone() throws {
    let json = Data(#"{"chart":{"result":[{"events":{"dividends":{"1":{"amount":0.27,"date":1794493800},"0":{"amount":0.26,"date":1778506200}}}}]}}"#.utf8)
    let payments = try YahooStockMarketPriceClient.decodeDividends(json)
    #expect(payments.map(\.amountTenThousandths) == [2_600, 2_700])
    #expect(payments.map(\.date) == ["2026-05-11", "2026-11-12"])
    let none = Data(#"{"chart":{"result":[{"meta":{}}]}}"#.utf8)
    #expect(try YahooStockMarketPriceClient.decodeDividends(none).isEmpty)
    #expect(throws: StockMarketPriceError.self) {
        _ = try YahooStockMarketPriceClient.decodeDividends(Data(#"{"chart":{"result":null}}"#.utf8))
    }
    #expect(YahooStockMarketPriceClient.dividendsURL(symbol: "PKO.WA")?.absoluteString.contains("events=div") == true)
}

@Test @MainActor func priceRefreshStoresDividendsOncePerDayAndKeepsThemWhenTheDownloadFails() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let quote = StockMarketQuote(symbol: "PLN1", currency: .pln, price: 100,
                                 marketTime: Date().addingTimeInterval(-60), exchange: "WSE")
    let client = DividendClient(quote: quote,
                                payments: [DividendPayment(date: "2026-08-04", amountTenThousandths: 61_400)])
    let store = BudgetStore(fileURL: url, stockMarketPriceClient: client)
    ok(store.upsertStockInstrument(StockInstrument(id: "i", symbol: "PLN1", name: "Spółka",
                                                    pricePerShareTenThousandthPLN: 0)))
    await store.refreshStockPrice(id: "i")
    await store.waitForDividendRefreshes()
    #expect(store.document.allStockInstruments.first?.dividends?.payments.count == 1)
    #expect(client.dividendCalls == 1)
    await store.refreshStockPrice(id: "i")
    await store.waitForDividendRefreshes()
    #expect(client.dividendCalls == 1)
    // An old download is refreshed, and a failure keeps what was stored.
    var stale = try #require(store.document.allStockInstruments.first)
    stale.dividends?.fetchedAt = "2020-01-01T00:00:00Z"
    ok(store.document.upsertStockInstrument(stale))
    client.payments = nil
    await store.refreshStockPrice(id: "i")
    await store.waitForDividendRefreshes()
    #expect(client.dividendCalls == 2)
    #expect(store.document.allStockInstruments.first?.dividends?.payments.count == 1)
    // After a failure the download is not retried on every price refresh.
    await store.refreshStockPrice(id: "i")
    await store.waitForDividendRefreshes()
    #expect(client.dividendCalls == 2)
}

@Test @MainActor func degradedEmptyAnswersKeepStoredPaymentsAndFutureTimestampsCountAsStale() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let quote = StockMarketQuote(symbol: "PLN1", currency: .pln, price: 100,
                                 marketTime: Date().addingTimeInterval(-60), exchange: "WSE")
    let client = DividendClient(quote: quote, payments: [])
    let store = BudgetStore(fileURL: url, stockMarketPriceClient: client)
    var item = StockInstrument(id: "i", symbol: "PLN1", name: "Spółka", pricePerShareTenThousandthPLN: 0)
    item.dividends = DividendHistory(payments: [DividendPayment(date: "2026-08-04", amountTenThousandths: 61_400)],
                                     fetchedAt: "2999-01-01T00:00:00Z")
    ok(store.upsertStockInstrument(item))
    await store.refreshStockPrice(id: "i")
    await store.waitForDividendRefreshes()
    #expect(client.dividendCalls == 1)
    #expect(store.document.allStockInstruments.first?.dividends?.payments.count == 1)
    #expect(store.document.allStockInstruments.first?.dividends?.fetchedAt != "2999-01-01T00:00:00Z")
}

@Test func changingTheSymbolDropsTheOldCompanysDividendsButAManualPriceKeepsThem() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let original = instrument(["2026-08-04"])
    ok(document.upsertStockInstrument(original))
    var priced = try #require(document.allStockInstruments.first)
    priced.pricePerShareTenThousandthPLN = 2_000_000
    priced.clearQuoteDetails()
    ok(document.upsertStockInstrument(priced))
    #expect(document.allStockInstruments.first?.dividends != nil)
    var renamed = try #require(document.allStockInstruments.first)
    renamed.symbol = "XYZ"
    ok(document.upsertStockInstrument(renamed))
    #expect(document.allStockInstruments.first?.dividends == nil)
    var other = instrument(["2026-08-04"]); other.id = "j"; other.symbol = "QQQ"
    ok(document.upsertStockInstrument(other))
    var viaQuoteSymbol = try #require(document.allStockInstruments.first { $0.id == "j" })
    viaQuoteSymbol.quoteSymbol = "QQQ.US"
    ok(document.upsertStockInstrument(viaQuoteSymbol))
    #expect(document.allStockInstruments.first { $0.id == "j" }?.dividends == nil)
}

@Test func driftingPaymentDatesAreNotCountedTwiceAndLateAnnualPayersStillHaveAYield() throws {
    // 363 days apart: both fall in the last year, but only one is a year's dividend.
    let drift = try #require(DividendAnalyzer.summary(
        for: instrument(["2025-12-14", "2026-12-12"], amount: 10_000), asOf: asOf))
    #expect(drift.frequency == .annual)
    #expect(drift.trailingTenThousandths == 10_000)
    // Last annual payment 380 days ago: still a payer, and the yield is not zero.
    let late = try #require(DividendAnalyzer.summary(
        for: instrument(["2024-11-27", "2025-11-27"], amount: 10_000), asOf: asOf))
    #expect(late.status == .pays)
    #expect(late.trailingTenThousandths == 10_000)
    #expect(late.yieldBasisPoints == 100)
    // A fifth quarterly payment inside the window is not added to the four of a year.
    let quarterly = try #require(DividendAnalyzer.summary(
        for: instrument(["2025-11-20", "2026-02-20", "2026-05-20", "2026-08-20", "2026-11-20"], amount: 10_000),
        asOf: asOf))
    #expect(quarterly.trailingTenThousandths == 40_000)
}

@Test func theDividendNoteExplainsWhatThePercentageIs() throws {
    let summary = try #require(DividendAnalyzer.summary(for: instrument(["2026-08-04"], amount: 20_000), asOf: asOf))
    let text = DividendFormat.detail(summary, instrument: instrument(["2026-08-04"], amount: 20_000), heldValueCents: 100_000)
    #expect(text.contains("stopa dywidendy 2,0% rocznie, brutto"))
    #expect(text.contains("dzień ex-dywidendy"))
    #expect(summary.badgeText.contains("stopa 2,0%"))
    #expect(DividendFormat.amount(27_000, currency: .gbpPence) == "2,70 GBp")
}

private func income(_ id: String, _ date: String, _ name: String, cents: Int,
                    account: StockAccount = .ike, kind: InvestmentIncomeKind = .dividend,
                    currency: CashCurrency = .pln) -> InvestmentIncome {
    InvestmentIncome(id: id, date: date, kind: kind, name: name, currency: currency, amountCents: cents,
                     amountPLNCents: nil, account: account, platform: nil)
}

private func reportDocument() -> BudgetDocument {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    var arh = StockInstrument(id: "arh", symbol: "ARH", name: "Archicom", pricePerShareTenThousandthPLN: 526_000)
    arh.quoteCurrency = .pln
    arh.quotePriceTenThousandthCurrencyUnits = 526_000
    arh.dividends = DividendHistory(payments: [
        DividendPayment(date: "2024-11-20", amountTenThousandths: 12_000),
        DividendPayment(date: "2025-05-20", amountTenThousandths: 16_300),
        DividendPayment(date: "2025-11-20", amountTenThousandths: 16_300)], fetchedAt: "2026-12-12T00:00:00Z",
        isComplete: true)
    _ = document.upsertStockInstrument(arh)
    return document
}

@Test func dividendReportJoinsBookedEntriesWithThePerShareHistoryByYear() throws {
    var document = reportDocument()
    document.investmentIncomeEntries = [income("1", "2025-05-25", "ARH", cents: 8_150),
                  income("2", "2025-11-25", "arh ", cents: 8_150),
                  income("3", "2024-06-25", "Archicom", cents: 6_000),
                  income("4", "2025-05-25", "ARH", cents: 99_999, account: .brokerage),
                  income("5", "2025-03-01", "ARH", cents: 1_000, kind: .interest)]
    let arh = try #require(document.allStockInstruments.first)
    let report = document.dividendReport(for: arh, account: .ike)
    #expect(report.rows.map(\.year) == ["2025", "2024"])
    #expect(report.rows[0].receivedPLNCents == 16_300)
    #expect(report.rows[0].perShareTenThousandths == 32_600)
    #expect(report.rows[1].receivedPLNCents == 6_000)
    #expect(report.totalReceivedPLNCents == 22_300)
    #expect(report.totalPerShareTenThousandths == 44_600)
    // All accounts include the brokerage entry; interest is never a dividend.
    #expect(document.dividendReport(for: arh).totalReceivedPLNCents == 22_300 + 99_999)
}

@Test func reportKeepsYearsWithOnlyOneSideAndCountsForeignEntriesWithoutARate() throws {
    var document = reportDocument()
    document.investmentIncomeEntries = [income("u", "2026-02-02", "ARH", cents: 5_000, currency: .usd)]
    let arh = try #require(document.allStockInstruments.first)
    let report = document.dividendReport(for: arh, account: .ike)
    #expect(report.rows.map(\.year) == ["2026", "2025", "2024"])
    #expect(report.rows[0].receivedMissingCount == 1 && report.rows[0].receivedPLNCents == 0)
    #expect(report.rows[0].perShareTenThousandths == nil)
    #expect(report.rows[1].entryCount == 0 && report.rows[1].perShareTenThousandths == 32_600)
    #expect(report.totalMissingCount == 1)
}

@Test func companyReportsGroupByCompanyAndKeepCompaniesOutsideTheStockBase() {
    var document = reportDocument()
    document.investmentIncomeEntries = [
        income("1", "2025-05-25", "ARH", cents: 8_150), income("2", "2024-06-25", "ARH", cents: 6_000),
        income("3", "2023-04-01", "Stara spółka", cents: 30_000), income("4", "2023-05-01", "STARA SPÓŁKA", cents: 1_000)]
    let rows = document.dividendReportsByCompany(asOf: SavingsDates.date("2026-12-12")!)
    #expect(rows.map(\.name) == ["Stara spółka", "ARH"])
    #expect(rows[0].report.totalReceivedPLNCents == 31_000 && rows[0].forecastCents == nil)
    #expect(rows[1].report.totalReceivedPLNCents == 14_150)
}

@Test func companyForecastUsesTheHeldValueOfPayingCompanies() throws {
    var document = reportDocument()
    document.investmentIncomeEntries = [income("1", "2025-05-25", "ARH", cents: 8_150)]
    let buy = StockTrade(id: "b", date: "2024-10-02", kind: .buy,
                         quantityHundredMillionthShares: 500_000_000, amountCents: 15_750)
    document.stockPositions = [StockPosition(id: "p", symbol: "ARH", name: "Archicom", account: .ike,
        trades: [buy], pricePerShareTenThousandthPLN: 526_000, instrumentID: "arh")]
    let row = try #require(document.dividendReportsByCompany(asOf: day("2026-01-20")).first)
    // Two 1,63 payments in the last year on a price of 52,60 = 6,2%; five shares are worth 263,00 zł.
    #expect(row.forecastCents == 1_631)
}

@Test func anOldPartialHistoryIsDownloadedAgainAndMarkedComplete() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let quote = StockMarketQuote(symbol: "PLN1", currency: .pln, price: 100,
                                 marketTime: Date().addingTimeInterval(-60), exchange: "WSE")
    let client = DividendClient(quote: quote, payments: [DividendPayment(date: "2018-06-04", amountTenThousandths: 14_400)])
    let store = await BudgetStore(fileURL: url, stockMarketPriceClient: client)
    var item = StockInstrument(id: "i", symbol: "PLN1", name: "Spółka", pricePerShareTenThousandthPLN: 0)
    // Fetched a minute ago, but only the first three years: it must be refreshed once.
    item.dividends = DividendHistory(payments: [DividendPayment(date: "2026-08-04", amountTenThousandths: 61_400)],
                                     fetchedAt: ISO8601DateFormatter().string(from: Date()))
    await MainActor.run { ok(store.upsertStockInstrument(item)) }
    await store.refreshStockPrice(id: "i")
    await store.waitForDividendRefreshes()
    let saved = await store.document.allStockInstruments.first?.dividends
    #expect(saved?.isComplete == true)
    #expect(saved?.payments.map(\.date) == ["2018-06-04"])
}

@Test func olderHistoryDoesNotChangeTheCurrentRhythm() throws {
    // Long gaps in 2017-2022 must not turn a company that now pays twice a year into a yearly payer.
    let summary = try #require(DividendAnalyzer.summary(for: instrument(
        ["2017-05-31", "2018-06-04", "2019-06-28", "2022-06-01",
         "2024-11-20", "2025-05-20", "2025-11-20", "2026-05-20", "2026-11-20"], amount: 16_300), asOf: asOf))
    #expect(summary.frequency == .semiannual)
    #expect(summary.trailingTenThousandths == 32_600)
}

@Test func anEntryBelongsToOneCompanyEvenWhenTwoShareAName() throws {
    var document = reportDocument()
    var second = StockInstrument(id: "arh2", symbol: "ARH.DE", name: "Archicom", pricePerShareTenThousandthPLN: 100_000)
    second.quoteCurrency = .eur
    ok(document.upsertStockInstrument(second))
    document.investmentIncomeEntries = [income("1", "2025-05-25", "Archicom", cents: 8_150),
                                        income("2", "2025-05-26", "ARH.DE", cents: 5_000)]
    let rows = document.dividendReportsByCompany(asOf: asOf)
    #expect(rows.reduce(0) { $0 + $1.report.totalReceivedPLNCents } == 13_150)
    #expect(rows.first { $0.id == "arh" }?.report.totalReceivedPLNCents == 8_150)
    #expect(rows.first { $0.id == "arh2" }?.report.totalReceivedPLNCents == 5_000)
}

@Test func entriesMatchTheSymbolWithoutItsExchangeSuffix() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    ok(document.upsertStockInstrument(StockInstrument(id: "pko", symbol: "PKO.WA", name: "PKO BP",
                                                       pricePerShareTenThousandthPLN: 800_000)))
    document.investmentIncomeEntries = [income("1", "2026-08-10", "PKO", cents: 3_070)]
    let instrument = try #require(document.allStockInstruments.first)
    #expect(document.dividendReport(for: instrument).totalReceivedPLNCents == 3_070)
}

@Test func yearsWithBookedDividendsStayVisibleBeyondTheHistoryCap() throws {
    var document = reportDocument()
    var apple = StockInstrument(id: "a", symbol: "AAPL", name: "Apple", pricePerShareTenThousandthPLN: 1_000_000)
    apple.dividends = DividendHistory(payments: (1990...2026).map {
        DividendPayment(date: "\($0)-05-10", amountTenThousandths: 100) }, fetchedAt: "2026-12-12T00:00:00Z", isComplete: true)
    ok(document.upsertStockInstrument(apple))
    document.investmentIncomeEntries = [income("1", "1995-05-20", "AAPL", cents: 700)]
    let report = document.dividendReport(for: try #require(document.allStockInstruments.first { $0.id == "a" }))
    #expect(report.rows.count == 37)
    #expect(report.rows.contains { $0.year == "1995" && $0.receivedPLNCents == 700 })
}

@Test func aDecemberPaymentBookedInJanuaryLandsInDifferentYearsPerColumn() throws {
    var document = reportDocument()
    var us = StockInstrument(id: "u", symbol: "USX", name: "UsCo", pricePerShareTenThousandthPLN: 1_000_000)
    us.dividends = DividendHistory(payments: [DividendPayment(date: "2025-12-15", amountTenThousandths: 2_000)],
                                   fetchedAt: "2026-12-12T00:00:00Z", isComplete: true)
    ok(document.upsertStockInstrument(us))
    document.investmentIncomeEntries = [income("1", "2026-01-10", "USX", cents: 4_000)]
    let report = document.dividendReport(for: try #require(document.allStockInstruments.first { $0.id == "u" }))
    #expect(report.rows.first { $0.year == "2025" }?.perShareTenThousandths == 2_000)
    #expect(report.rows.first { $0.year == "2025" }?.entryCount == 0)
    #expect(report.rows.first { $0.year == "2026" }?.receivedPLNCents == 4_000)
}
