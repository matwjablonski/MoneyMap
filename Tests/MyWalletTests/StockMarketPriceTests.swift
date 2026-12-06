import Foundation
import Testing
@testable import MyWallet

private struct FixedStockPriceClient: StockMarketPriceFetching {
    let quote: StockMarketQuote
    func fetchQuote(symbol: String) async throws -> StockMarketQuote {
        guard symbol == quote.symbol else { throw StockMarketPriceError.unavailable }
        return quote
    }
}

private struct FixedStockFXClient: StockFXRateFetching {
    let quote: StockFXQuote
    func fetchRate(currency: StockCurrency, on date: Date) async throws -> StockFXQuote {
        guard currency == quote.currency else { throw StockFXError.invalidResponse }
        return quote
    }
}

@Test func yahooStockQuoteDecodesCurrencyAndRejectsMismatchedSymbol() throws {
    let timestamp = Int(Date().timeIntervalSince1970) - 60
    let response = Data("""
    {"chart":{"result":[{"meta":{"symbol":"AAPL","currency":"USD","regularMarketPrice":200.1234,"regularMarketTime":\(timestamp),"exchangeName":"NMS"}}]}}
    """.utf8)
    let quote = try YahooStockMarketPriceClient.decode(response, requestedSymbol: "AAPL")
    #expect(quote.currency == .usd)
    #expect(quote.exchange == "NMS")
    #expect(quote.priceUnitsPLN(exchangeRate: Decimal(string: "4.0009")!) == 8_006_737)
    #expect(YahooStockMarketPriceClient.url(symbol: "CDR.WA")?.host == "query1.finance.yahoo.com")
    #expect(throws: StockMarketPriceError.self) {
        try YahooStockMarketPriceClient.decode(response, requestedSymbol: "MSFT")
    }
}

@Test func yahooStockQuoteAcceptsGBPForPLNConversion() throws {
    let timestamp = Int(Date().timeIntervalSince1970) - 60
    let response = Data("""
    {"chart":{"result":[{"meta":{"symbol":"LSE.L","currency":"GBP","regularMarketPrice":1.25,"regularMarketTime":\(timestamp),"exchangeName":"LSE"}}]}}
    """.utf8)
    let quote = try YahooStockMarketPriceClient.decode(response, requestedSymbol: "LSE.L")
    #expect(quote.currency == .gbp)
    #expect(quote.priceUnitsPLN(exchangeRate: Decimal(string: "5.0241")!) == 62_801)
}

@Test func nationalGridYahooPriceInPenceConvertsToPoundsBeforePLN() throws {
    let timestamp = Int(Date().timeIntervalSince1970) - 60
    let response = Data("""
    {"chart":{"result":[{"meta":{"symbol":"NG.L","currency":"GBP","regularMarketPrice":1267.5,"regularMarketTime":\(timestamp),"exchangeName":"LSE"}}]}}
    """.utf8)
    let quote = try YahooStockMarketPriceClient.decode(response, requestedSymbol: "NG.L")
    #expect(quote.currency == .gbpPence)
    #expect(quote.originalPriceUnits == 12_675_000)
    #expect(quote.priceUnitsPLN(exchangeRate: Decimal(string: "5.3195")!) == 674_247)

    let explicitPence = Data("""
    {"chart":{"result":[{"meta":{"symbol":"OTHER.L","currency":"GBp","regularMarketPrice":500,"regularMarketTime":\(timestamp),"exchangeName":"LSE"}}]}}
    """.utf8)
    let other = try YahooStockMarketPriceClient.decode(explicitPence, requestedSymbol: "OTHER.L")
    #expect(other.currency == .gbpPence)
    #expect(other.priceUnitsPLN(exchangeRate: Decimal(string: "5.3195")!) == 265_975)
}

@Test @MainActor func nationalGridRefreshStoresPenceUnitAndCorrectPLNPrice() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let quote = StockMarketQuote(symbol: "NG.L", currency: .gbpPence, price: 1267.5,
                                 marketTime: Date().addingTimeInterval(-60), exchange: "LSE")
    let fx = StockFXQuote(currency: .gbpPence, effectiveDate: LoanDates.format(Date()),
                          plnPerUnit: Decimal(string: "5.3195")!)
    let store = BudgetStore(fileURL: url, stockMarketPriceClient: FixedStockPriceClient(quote: quote),
                            stockFXRateClient: FixedStockFXClient(quote: fx))
    let instrument = StockInstrument(id: "ng", symbol: "NG.L", name: "National Grid",
                                     pricePerShareTenThousandthPLN: 0)
    #expect(store.upsertStockInstrument(instrument))
    await store.refreshStockPrices()
    let saved = try #require(store.document.allStockInstruments.first)
    #expect(saved.pricePerShareTenThousandthPLN == 674_247)
    #expect(saved.quotePriceTenThousandthCurrencyUnits == 12_675_000)
    #expect(saved.quoteCurrency == .gbpPence)
    #expect(BudgetStore(fileURL: url).document.allStockInstruments.first?.quoteCurrency == .gbpPence)
}

@Test @MainActor func bulkStockRefreshPersistsPLNPriceAndKeepsFailedTicker() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let quote = StockMarketQuote(symbol: "AAPL", currency: .usd, price: 200,
                                 marketTime: Date().addingTimeInterval(-60), exchange: "NMS")
    let fx = StockFXQuote(currency: .usd, effectiveDate: LoanDates.format(Date()), plnPerUnit: 4)
    let store = BudgetStore(fileURL: url, stockMarketPriceClient: FixedStockPriceClient(quote: quote),
                            stockFXRateClient: FixedStockFXClient(quote: fx))
    let apple = StockInstrument(id: "apple", symbol: "AAPL", name: "Apple",
                                pricePerShareTenThousandthPLN: 0)
    let missing = StockInstrument(id: "missing", symbol: "MISSING", name: "Missing",
                                  pricePerShareTenThousandthPLN: 1_000_000)
    #expect(store.upsertStockInstrument(apple))
    #expect(store.upsertStockInstrument(missing))
    await store.refreshStockPrices()
    #expect(store.document.allStockInstruments.first(where: { $0.id == "apple" })?.pricePerShareTenThousandthPLN == 8_000_000)
    #expect(store.document.allStockInstruments.first(where: { $0.id == "apple" })?.quoteCurrency == .usd)
    #expect(store.document.allStockInstruments.first(where: { $0.id == "apple" })?.exchangeRateDate == fx.effectiveDate)
    #expect(store.document.allStockInstruments.first(where: { $0.id == "missing" })?.pricePerShareTenThousandthPLN == 1_000_000)
    #expect(store.stockPriceErrors["missing"] != nil)
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.allStockInstruments.first(where: { $0.id == "apple" })?.pricePerShareTenThousandthPLN == 8_000_000)
    #expect(reloaded.document.allStockInstruments.first(where: { $0.id == "apple" })?.quoteTimestamp != nil)
}
