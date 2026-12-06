import Foundation
import Testing
@testable import MyWallet

private func instrument() -> StockInstrument {
    StockInstrument(id: "abc", symbol: "ABC", name: "ABC SA",
                    pricePerShareTenThousandthPLN: 1_000_000)
}

private func trade(id: String, kind: StockTradeKind, date: String, shares: Int) -> StockTrade {
    StockTrade(id: id, date: date, kind: kind,
               quantityHundredMillionthShares: shares * 10_000, amountCents: 10_000)
}

@Test func stockClassificationIsSharedAndOlderCatalogEntriesRemainReadable() throws {
    let legacy = Data(#"{"id":"apple","symbol":"AAPL","name":"Apple","pricePerShareTenThousandthPLN":0}"#.utf8)
    let older = try JSONDecoder().decode(StockInstrument.self, from: legacy)
    #expect(older.countryCode == nil && older.sector == nil)
    #expect(StockSector.allCases.count == 14)

    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    var apple = older
    apple.countryCode = "us"
    apple.sector = .technology
    let added = document.upsertStockInstrument(apple)
    let ikeBought = document.upsertStockTrade(trade(id: "ike-buy", kind: .buy,
                                                    date: "2026-01-01", shares: 10_000),
                                              instrumentID: apple.id, account: .ike)
    let brokerageBought = document.upsertStockTrade(trade(id: "brokerage-buy", kind: .buy,
                                                          date: "2026-01-01", shares: 20_000),
                                                    instrumentID: apple.id, account: .brokerage)
    #expect(added && ikeBought && brokerageBought)
    let saved = try JSONDecoder().decode(StockInstrument.self,
                                          from: JSONEncoder().encode(document.allStockInstruments[0]))
    #expect(saved.countryCode == "US" && saved.sector == .technology)
    #expect(document.stockPosition(instrumentID: apple.id, account: .ike)?.remainingShares == 100_000_000)
    #expect(document.stockPosition(instrumentID: apple.id, account: .brokerage)?.remainingShares == 200_000_000)
    apple.countryCode = "not-a-country"
    let rejected = document.upsertStockInstrument(apple)
    #expect(!rejected)
}

@Test func oneStockInstrumentHasIndependentAmountsOnEachAccount() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let added = document.upsertStockInstrument(instrument())
    let duplicate = document.upsertStockInstrument(StockInstrument(id: "other", symbol: "ABC",
                                                                  name: "Inna", pricePerShareTenThousandthPLN: 0))
    #expect(added && !duplicate)
    #expect(document.allStockInstruments.count == 1)
    let ike = document.upsertStockTrade(trade(id: "ike-buy", kind: .buy,
                                              date: "2026-01-01", shares: 15_000),
                                        instrumentID: "abc", account: .ike)
    let ikze = document.upsertStockTrade(trade(id: "ikze-buy", kind: .buy,
                                               date: "2026-01-01", shares: 20_000),
                                         instrumentID: "abc", account: .ikze)
    let sale = document.upsertStockTrade(trade(id: "ike-sell", kind: .sell,
                                               date: "2026-02-01", shares: 5_000),
                                         instrumentID: "abc", account: .ike)
    #expect(ike && ikze && sale)
    #expect(document.stockPosition(instrumentID: "abc", account: .ike)?.remainingShares == 100_000_000)
    #expect(document.stockPosition(instrumentID: "abc", account: .ikze)?.remainingShares == 200_000_000)
    #expect(document.stockPosition(instrumentID: "abc", account: .brokerage) == nil)
    var renamed = instrument()
    renamed.name = "Nowa nazwa"
    renamed.pricePerShareTenThousandthPLN = 2_000_000
    let updated = document.upsertStockInstrument(renamed)
    #expect(updated)
    #expect(document.stockPosition(instrumentID: "abc", account: .ike)?.name == "Nowa nazwa")
    #expect(document.stockPosition(instrumentID: "abc", account: .ikze)?.name == "Nowa nazwa")
    #expect(document.stockPosition(instrumentID: "abc", account: .ike)?.valueCents == 20_000)
    #expect(document.stockPosition(instrumentID: "abc", account: .ikze)?.valueCents == 40_000)
    let snapshot = OverviewFinanceSnapshot(document: document)
    #expect(snapshot.assets.contains { $0.name == "IKE" && $0.valueCents == 20_000 })
    #expect(snapshot.assets.contains { $0.name == "IKZE" && $0.valueCents == 40_000 })
    renamed.symbol = "XYZ"
    let changedSymbol = document.upsertStockInstrument(renamed)
    #expect(changedSymbol)
    #expect(document.allStockInstruments[0].pricePerShareTenThousandthPLN == 0)
    #expect(document.stockPosition(instrumentID: "abc", account: .ike)?.symbol == "XYZ")
    #expect(document.stockPosition(instrumentID: "abc", account: .ikze)?.remainingShares == 200_000_000)
    #expect(OverviewFinanceSnapshot(document: document).assetsWithoutQuote.contains("XYZ (IKE)"))
}

@Test func stockSalesCannotUseAnotherAccountsShares() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let added = document.upsertStockInstrument(instrument())
    let buy = trade(id: "buy", kind: .buy, date: "2026-03-01", shares: 10_000)
    let early = trade(id: "early", kind: .sell, date: "2026-02-01", shares: 5_000)
    let bought = document.upsertStockTrade(buy, instrumentID: "abc", account: .ike)
    let rejectedEarly = document.upsertStockTrade(early, instrumentID: "abc", account: .ike)
    let rejectedIKZE = document.upsertStockTrade(early, instrumentID: "abc", account: .ikze)
    #expect(added && bought && !rejectedEarly && !rejectedIKZE)
    let sale = trade(id: "sale", kind: .sell, date: "2026-04-01", shares: 10_000)
    let sold = document.upsertStockTrade(sale, instrumentID: "abc", account: .ike)
    let removedBuy = document.removeStockTrade(id: buy.id, instrumentID: "abc", account: .ike)
    #expect(sold && !removedBuy)
    #expect(document.stockPosition(instrumentID: "abc", account: .ike)?.remainingShares == 0)
    #expect(StockDecimal.parse("1,2345") == 12_345)
    #expect(StockDecimal.parse("1,23456") == nil)
    #expect(StockShares.parse("0,08882572") == 8_882_572)
    #expect(StockShares.format(8_882_572) == "0,08882572")
    #expect(StockShares.parse("0,088825721") == nil)
}

@Test func stockSalesUseSharesFromSelectedPlatformOnly() {
    var position = StockPosition(id: "p", symbol: "ABC", name: "ABC SA", account: .ike,
                                 trades: [], pricePerShareTenThousandthPLN: 0)
    var bossa = trade(id: "bossa", kind: .buy, date: "2026-01-01", shares: 10_000)
    bossa.platform = "Bossa"
    var xtb = trade(id: "xtb", kind: .buy, date: "2026-01-01", shares: 20_000)
    xtb.platform = "XTB"
    let bossaSaved = position.upsertTrade(bossa)
    let xtbSaved = position.upsertTrade(xtb)
    #expect(bossaSaved && xtbSaved)
    var sale = trade(id: "sale", kind: .sell, date: "2026-02-01", shares: 15_000)
    sale.platform = "Bossa"
    let rejected = position.upsertTrade(sale)
    #expect(!rejected)
    sale.platform = "XTB"
    let sold = position.upsertTrade(sale)
    #expect(sold)
    #expect(position.remainingShares == 150_000_000)
    #expect(position.platformHoldings.first(where: { $0.name == "Bossa" })?.shares == 100_000_000)
    #expect(position.platformHoldings.first(where: { $0.name == "XTB" })?.shares == 50_000_000)
    let removed = position.removeTrade(id: xtb.id)
    #expect(!removed)
}

@Test func fractionalStockPurchaseKeepsEightPlacesInValueAndSale() {
    var position = StockPosition(id: "fractional", symbol: "AAPL", name: "Apple",
                                 account: .brokerage, trades: [],
                                 pricePerShareTenThousandthPLN: 1_000_000)
    let units = StockShares.parse("0,08882572")
    #expect(units == 8_882_572)
    let purchase = StockTrade(id: "buy", date: "2024-04-02", kind: .buy,
                              quantityHundredMillionthShares: units ?? 0, amountCents: 1_500)
    let saved = position.upsertTrade(purchase)
    #expect(saved)
    #expect(position.valueCents == 888)
    let encoded = try? JSONEncoder().encode(purchase)
    let restored = encoded.flatMap { try? JSONDecoder().decode(StockTrade.self, from: $0) }
    #expect(restored?.quantityHundredMillionthShares == 8_882_572)
    #expect(StockShares.format(position.remainingShares) == "0,08882572")
}

@Test func legacyStockTradesWithoutPlatformRemainReadable() throws {
    let json = Data(#"{"id":"old","date":"2026-01-01","kind":"buy","quantityTenThousandthShares":10000,"amountCents":10000}"#.utf8)
    let oldTrade = try JSONDecoder().decode(StockTrade.self, from: json)
    #expect(oldTrade.quantityHundredMillionthShares == 100_000_000)
    #expect(oldTrade.platform == nil)
    var position = StockPosition(id: "p", symbol: "ABC", name: "ABC SA", account: .ike,
                                 trades: [oldTrade], pricePerShareTenThousandthPLN: 0)
    #expect(position.platformHoldings.first?.name == "Nieokreślona")
    var sale = trade(id: "sale", kind: .sell, date: "2026-02-01", shares: 5_000)
    sale.platform = nil
    let sold = position.upsertTrade(sale)
    #expect(sold)
    #expect(position.platformHoldings.first?.shares == 50_000_000)
    #expect(oldTrade.effectiveCurrency == .pln)
    #expect(oldTrade.effectiveAmountPLNCents == oldTrade.amountCents)
}

@Test func stockProfitUsesPLNEquivalentsAndPlatformAverageCost() {
    var position = StockPosition(id: "p", symbol: "ABC", name: "ABC SA", account: .ike,
                                 trades: [], pricePerShareTenThousandthPLN: 3_000_000)
    var firstBuy = trade(id: "usd", kind: .buy, date: "2026-01-01", shares: 10_000)
    firstBuy.platform = "Bossa"
    firstBuy.currency = .usd
    firstBuy.amountCents = 10_000
    firstBuy.amountPLNCents = 40_000
    var secondBuy = trade(id: "eur", kind: .buy, date: "2026-01-02", shares: 10_000)
    secondBuy.platform = "Bossa"
    secondBuy.currency = .eur
    secondBuy.amountCents = 10_000
    secondBuy.amountPLNCents = 60_000
    var otherPlatform = trade(id: "xtb", kind: .buy, date: "2026-01-03", shares: 10_000)
    otherPlatform.platform = "XTB"
    otherPlatform.amountCents = 20_000
    var sale = trade(id: "sale", kind: .sell, date: "2026-02-01", shares: 10_000)
    sale.platform = "Bossa"
    sale.currency = .eur
    sale.amountCents = 6_000
    sale.amountPLNCents = 70_000
    let buy1Saved = position.upsertTrade(firstBuy)
    let buy2Saved = position.upsertTrade(secondBuy)
    let otherSaved = position.upsertTrade(otherPlatform)
    let saleSaved = position.upsertTrade(sale)
    #expect(buy1Saved && buy2Saved && otherSaved && saleSaved)
    #expect(position.financialResult?.remainingCostCents == 70_000)
    #expect(position.financialResult?.realizedProfitCents == 20_000)
    #expect(position.financialResult?.unrealizedProfitCents == -10_000)
    #expect(position.financialResult?.totalProfitCents == 10_000)
    #expect(position.remainingShares == 200_000_000)
    var invalidFX = trade(id: "invalid", kind: .buy, date: "2026-03-01", shares: 10_000)
    invalidFX.currency = .usd
    let rejected = position.upsertTrade(invalidFX)
    #expect(!rejected)
}

@Test @MainActor func sharedStockCatalogAndAccountTradesPersist() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = BudgetStore(fileURL: url)
    #expect(store.upsertStockInstrument(instrument()))
    var purchase = trade(id: "buy", kind: .buy, date: "2026-01-01", shares: 10_000)
    purchase.platform = "Bossa"
    purchase.currency = .usd
    purchase.amountPLNCents = 40_000
    let recorded = store.upsertStockTrade(purchase,
                                           instrumentID: "abc", account: .brokerage)
    #expect(recorded)
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.allStockInstruments.count == 1)
    #expect(reloaded.document.stockPosition(instrumentID: "abc", account: .brokerage)?.remainingShares == 100_000_000)
    #expect(reloaded.document.stockPosition(instrumentID: "abc", account: .brokerage)?.platformHoldings.first?.name == "Bossa")
    #expect(reloaded.document.stockPosition(instrumentID: "abc", account: .brokerage)?.trades.first?.effectiveCurrency == .usd)
    #expect(reloaded.document.stockPosition(instrumentID: "abc", account: .brokerage)?.financialResult?.remainingCostCents == 40_000)
    #expect(reloaded.document.stockPosition(instrumentID: "abc", account: .ike) == nil)
}

@Test @MainActor func gbpStockPurchaseAndSalePersistWithPLNResult() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = BudgetStore(fileURL: url)
    #expect(StockCurrency.allCases.contains(.gbp))
    #expect(store.upsertStockInstrument(instrument()))

    var purchase = trade(id: "gbp-buy", kind: .buy, date: "2026-01-01", shares: 10_000)
    purchase.platform = "Bossa"
    purchase.currency = .gbp
    purchase.amountCents = 1_500
    purchase.amountPLNCents = 7_500
    let bought = store.upsertStockTrade(purchase, instrumentID: "abc", account: .brokerage)
    var sale = trade(id: "gbp-sell", kind: .sell, date: "2026-02-01", shares: 5_000)
    sale.platform = "Bossa"
    sale.currency = .gbp
    sale.amountCents = 1_000
    sale.amountPLNCents = 5_000
    let sold = store.upsertStockTrade(sale, instrumentID: "abc", account: .brokerage)
    #expect(bought && sold)

    let position = BudgetStore(fileURL: url).document.stockPosition(instrumentID: "abc", account: .brokerage)
    #expect(position?.trades.allSatisfy { $0.effectiveCurrency == .gbp } == true)
    #expect(position?.remainingShares == 50_000_000)
    #expect(position?.financialResult?.remainingCostCents == 3_750)
    #expect(position?.financialResult?.realizedProfitCents == 1_250)
    #expect(position?.financialResult?.unrealizedProfitCents == 1_250)
}

@Test @MainActor func storedNationalGridPenceQuoteIsRepairedWithBackup() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    var nationalGrid = StockInstrument(id: "ng", symbol: "NG.L", name: "National Grid",
                                       pricePerShareTenThousandthPLN: 67_424_663)
    nationalGrid.quoteSymbol = "NG.L"
    nationalGrid.quotePriceTenThousandthCurrencyUnits = 12_675_000
    nationalGrid.quoteCurrency = .gbp
    nationalGrid.quoteExchange = "LSE"
    nationalGrid.quoteTimestamp = "2026-12-03T16:54:37Z"
    document.stockInstruments = [nationalGrid]
    document.stockPositions = [StockPosition(id: "ng-position", symbol: "NG.L",
        name: "National Grid", account: .brokerage, trades: [],
        pricePerShareTenThousandthPLN: 67_424_663, instrumentID: "ng")]
    let original = try JSONEncoder().encode(document)
    try original.write(to: url)

    let loaded = BudgetStore(fileURL: url)
    let corrected = try #require(loaded.document.allStockInstruments.first)
    #expect(corrected.pricePerShareTenThousandthPLN == 674_247)
    #expect(corrected.quoteCurrency == .gbpPence)
    #expect(corrected.quotePriceTenThousandthCurrencyUnits == 12_675_000)
    #expect(loaded.document.allStockPositions.first?.pricePerShareTenThousandthPLN == 674_247)
    let backup = url.deletingLastPathComponent().appendingPathComponent("budget-before-ng-pence-fix.json")
    #expect(try Data(contentsOf: backup) == original)
    #expect(BudgetStore(fileURL: url).document.allStockInstruments.first?.pricePerShareTenThousandthPLN == 674_247)
}

@Test func alreadyCorrectedNationalGridPenceQuoteIsNotDividedTwice() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    var instrument = StockInstrument(id: "ng", symbol: "NG.L", name: "National Grid",
                                     pricePerShareTenThousandthPLN: 674_247)
    instrument.quoteCurrency = .gbp
    instrument.quotePriceUnit = .pence
    instrument.quoteExchange = "LSE"
    instrument.quoteTimestamp = "2026-12-03T16:54:37Z"
    instrument.quotePriceTenThousandthCurrencyUnits = 12_675_000
    document.stockInstruments = [instrument]
    let migrated = document.repairNationalGridPenceQuoteIfNeeded()
    #expect(migrated)
    #expect(document.allStockInstruments.first?.pricePerShareTenThousandthPLN == 674_247)
    #expect(document.allStockInstruments.first?.quoteCurrency == .gbpPence)
    #expect(document.allStockInstruments.first?.quotePriceUnit == nil)
    let repeated = document.repairNationalGridPenceQuoteIfNeeded()
    #expect(!repeated)
}

@Test func stockPurchaseInGBpKeepsEnteredUnitAndPLNCost() throws {
    var position = StockPosition(id: "ng", symbol: "NG.L", name: "National Grid",
                                 account: .brokerage, trades: [], pricePerShareTenThousandthPLN: 674_247)
    var purchase = trade(id: "pence-buy", kind: .buy, date: "2026-01-01", shares: 10_000)
    purchase.platform = "Bossa"
    purchase.currency = .gbpPence
    purchase.amountCents = 126_750 // 1267,50 GBp
    purchase.amountPLNCents = 6_742
    let saved = position.upsertTrade(purchase)
    #expect(saved)
    let restored = try JSONDecoder().decode(StockPosition.self, from: JSONEncoder().encode(position))
    #expect(restored.trades.first?.effectiveCurrency == .gbpPence)
    #expect(restored.trades.first?.amountCents == 126_750)
    #expect(restored.financialResult?.remainingCostCents == 6_742)
}

@Test @MainActor func legacyStockPositionsMigrateIntoSharedCatalogWithBackup() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let initial = BudgetStore(fileURL: url)
    let oldTrade = trade(id: "buy", kind: .buy, date: "2026-01-01", shares: 10_000)
    initial.document.stockInstruments = nil
    initial.document.stockPositions = [
        StockPosition(id: "old-ike", symbol: "ABC", name: "ABC SA", account: .ike,
                      trades: [oldTrade], pricePerShareTenThousandthPLN: 1_000_000),
        StockPosition(id: "old-ikze", symbol: "ABC", name: "ABC SA", account: .ikze,
                      trades: [oldTrade], pricePerShareTenThousandthPLN: 1_000_000)
    ]
    initial.save()
    let before = try Data(contentsOf: url)
    let migrated = BudgetStore(fileURL: url)
    let shared = try #require(migrated.document.allStockInstruments.first)
    #expect(migrated.document.allStockInstruments.count == 1)
    #expect(migrated.document.stockPosition(instrumentID: shared.id, account: .ike)?.trades == [oldTrade])
    #expect(migrated.document.stockPosition(instrumentID: shared.id, account: .ikze)?.trades == [oldTrade])
    let backup = url.deletingLastPathComponent().appendingPathComponent("budget-before-stock-catalog.json")
    #expect(try Data(contentsOf: backup) == before)
    #expect(BudgetStore(fileURL: url).document.allStockInstruments == migrated.document.allStockInstruments)
}

@Test @MainActor func oldStockQuantityPrecisionMigratesWithBackup() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let initial = BudgetStore(fileURL: url)
    #expect(initial.upsertStockInstrument(instrument()))
    let purchase = trade(id: "old-buy", kind: .buy, date: "2024-04-02", shares: 10_000)
    #expect(initial.upsertStockTrade(purchase, instrumentID: "abc", account: .ike))
    let current = try String(contentsOf: url, encoding: .utf8)
    let legacy = current.replacingOccurrences(of: "\"quantityHundredMillionthShares\":100000000",
                                               with: "\"quantityTenThousandthShares\":10000")
    #expect(legacy != current)
    try Data(legacy.utf8).write(to: url, options: .atomic)
    let migrated = BudgetStore(fileURL: url)
    #expect(migrated.document.stockPosition(instrumentID: "abc", account: .ike)?.remainingShares == 100_000_000)
    #expect(migrated.document.stockPosition(instrumentID: "abc", account: .ike)?.valueCents == 10_000)
    let backup = url.deletingLastPathComponent().appendingPathComponent("budget-before-stock-quantity-precision.json")
    #expect(try Data(contentsOf: backup) == Data(legacy.utf8))
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.stockPosition(instrumentID: "abc", account: .ike)?.remainingShares == 100_000_000)
}
