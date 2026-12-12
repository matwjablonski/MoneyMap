import Foundation
import Testing
@testable import MyWallet

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func watch(average: Bool = true, threshold: Int? = nil) -> PriceWatch {
    PriceWatch(id: "w1", kind: .stock, assetID: "abc", alertBelowAverage: average, thresholdTicks: threshold)
}

private func ok(_ value: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(value, sourceLocation: sourceLocation)
}

private func emptyDocument() -> BudgetDocument {
    BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
}

@Test func alertFiresOnceWhenPriceCrossesBelowAverageAndRearmsAfterRecovery() {
    var item = watch()
    ok(item.evaluate(assetName: "ABC", priceTicks: 1_100_000, averageTicks: 1_000_000, now: now).isEmpty)
    let crossed = item.evaluate(assetName: "ABC", priceTicks: 900_000, averageTicks: 1_000_000, now: now)
    #expect(crossed.count == 1 && crossed[0].reason == .belowAverage)
    #expect(crossed[0].priceTicks == 900_000 && crossed[0].referenceTicks == 1_000_000)
    ok(item.evaluate(assetName: "ABC", priceTicks: 850_000, averageTicks: 1_000_000, now: now).isEmpty)
    ok(item.evaluate(assetName: "ABC", priceTicks: 1_000_000, averageTicks: 1_000_000, now: now).isEmpty)
    let again = item.evaluate(assetName: "ABC", priceTicks: 990_000, averageTicks: 1_000_000, now: now)
    #expect(again.count == 1)
    #expect(item.history.count == 2)
}

@Test func averageAndCustomThresholdAlertIndependently() {
    var item = watch(average: true, threshold: 800_000)
    let first = item.evaluate(assetName: "ABC", priceTicks: 900_000, averageTicks: 1_000_000, now: now)
    #expect(first.map(\.reason) == [.belowAverage])
    let second = item.evaluate(assetName: "ABC", priceTicks: 700_000, averageTicks: 1_000_000, now: now)
    #expect(second.map(\.reason) == [.belowThreshold])
    var thresholdOnly = watch(average: false, threshold: 800_000)
    ok(thresholdOnly.evaluate(assetName: "ABC", priceTicks: 900_000, averageTicks: 1_000_000, now: now).isEmpty)
}

@Test func missingAverageOrInvalidPriceNeverAlerts() {
    var item = watch()
    ok(item.evaluate(assetName: "ABC", priceTicks: 500_000, averageTicks: nil, now: now).isEmpty)
    ok(item.evaluate(assetName: "ABC", priceTicks: 0, averageTicks: 1_000_000, now: now).isEmpty)
    #expect(item.history.isEmpty)
}

@Test func alertHistoryIsCapped() {
    var item = watch(average: false, threshold: 1_000_000)
    for _ in 0..<(PriceWatch.maxHistory + 10) {
        _ = item.evaluate(assetName: "ABC", priceTicks: 900_000, averageTicks: nil, now: now)
        _ = item.evaluate(assetName: "ABC", priceTicks: 1_100_000, averageTicks: nil, now: now)
    }
    #expect(item.history.count == PriceWatch.maxHistory)
}

@Test func watchableAssetsReportPriceAndAverageForEveryAssetClass() {
    var document = emptyDocument()
    ok(document.upsertStockInstrument(StockInstrument(id: "abc", symbol: "ABC", name: "ABC SA",
        pricePerShareTenThousandthPLN: 800_000)))
    ok(document.upsertStockTrade(StockTrade(id: "t1", date: "2026-01-01", kind: .buy,
        quantityHundredMillionthShares: 1_000_000_000, amountCents: 100_000),
        instrumentID: "abc", account: .brokerage))
    ok(document.upsertCryptoAsset(CryptoAsset(id: "btc", symbol: "BTC", name: "Bitcoin",
        trades: [CryptoTrade(id: "c1", date: "2026-01-01", kind: .buy, quantityUnits: 100_000_000,
                             amountCents: 5_000_000)],
        holdings: [], pricePerUnitPLNUnits: 4_000_000_000_000)))
    document.gold = GoldPortfolio(purchases: [], holdings: [], pricePerOunceCents: 311_035,
        sourceDescription: nil)
    ok(document.upsertGoldPurchase(GoldPurchase(id: "g1", date: "2026-01-01",
        quantityTenThousandthGrams: 100_000, pricePerGramCents: 10_000, amountCents: 100_000)))
    let assets = Dictionary(uniqueKeysWithValues: document.watchableAssets.map { ($0.kind, $0) })
    #expect(assets[.stock]?.priceTicks == 800_000 && assets[.stock]?.averageTicks == 1_000_000)
    #expect(assets[.crypto]?.priceTicks == 400_000_000 && assets[.crypto]?.averageTicks == 500_000_000)
    #expect(assets[.gold]?.averageTicks == 1_000_000)
    #expect(assets[.gold]?.priceTicks == 1_000_000)
    #expect(assets[.silver] == nil)
}

@Test func fullySoldAssetsAreNotWatchable() {
    var document = emptyDocument()
    ok(document.upsertCryptoAsset(CryptoAsset(id: "btc", symbol: "BTC", name: "Bitcoin",
        trades: [CryptoTrade(id: "c1", date: "2026-01-01", kind: .buy, quantityUnits: 100, amountCents: 100),
                 CryptoTrade(id: "c2", date: "2026-02-01", kind: .sell, quantityUnits: 100, amountCents: 100)],
        holdings: [], pricePerUnitPLNUnits: 1)))
    #expect(document.watchableAssets.isEmpty)
}

@Test func upsertRejectsUnknownAssetsMissingConditionsAndDuplicates() {
    var document = emptyDocument()
    ok(document.upsertCryptoAsset(CryptoAsset(id: "btc", symbol: "BTC", name: "Bitcoin",
        trades: [CryptoTrade(id: "c1", date: "2026-01-01", kind: .buy, quantityUnits: 100_000_000,
                             amountCents: 100)],
        holdings: [], pricePerUnitPLNUnits: 1)))
    let valid = PriceWatch(id: "w", kind: .crypto, assetID: "btc", alertBelowAverage: true, thresholdTicks: nil)
    var unknown = valid; unknown.assetID = "missing"
    var noCondition = valid; noCondition.alertBelowAverage = false
    var badThreshold = valid; badThreshold.thresholdTicks = 0
    var duplicate = valid; duplicate.id = "other"
    ok(!document.upsertPriceWatch(unknown))
    ok(!document.upsertPriceWatch(noCondition))
    ok(!document.upsertPriceWatch(badThreshold))
    ok(document.upsertPriceWatch(valid))
    ok(!document.upsertPriceWatch(duplicate))
    #expect(document.allPriceWatches.count == 1)
}

@Test func changingAConditionRearmsItAndOlderDocumentsStillLoad() throws {
    var document = emptyDocument()
    ok(document.upsertCryptoAsset(CryptoAsset(id: "btc", symbol: "BTC", name: "Bitcoin",
        trades: [CryptoTrade(id: "c1", date: "2026-01-01", kind: .buy, quantityUnits: 100_000_000,
                             amountCents: 100)],
        holdings: [], pricePerUnitPLNUnits: 1)))
    var item = PriceWatch(id: "w", kind: .crypto, assetID: "btc", alertBelowAverage: false,
                          thresholdTicks: 100, thresholdAlertActive: true)
    ok(document.upsertPriceWatch(item))
    item.thresholdTicks = 200
    ok(document.upsertPriceWatch(item))
    #expect(document.allPriceWatches[0].thresholdAlertActive == false)

    let encoded = try JSONEncoder().encode(document)
    #expect(try JSONDecoder().decode(BudgetDocument.self, from: encoded).allPriceWatches == document.allPriceWatches)
    let legacy = Data(#"{"months":[],"entries":[],"income":{},"reserve":{},"sourceTotals":{}}"#.utf8)
    #expect(try JSONDecoder().decode(BudgetDocument.self, from: legacy).allPriceWatches.isEmpty)
}

@Test func typedPricesParseToTicks() {
    #expect(PriceTicks.parse("12,50") == 125_000)
    #expect(PriceTicks.parse("0.0001") == 1)
    #expect(PriceTicks.parse("0") == nil)
    #expect(PriceTicks.parse("abc") == nil)
    #expect(PriceTicks.parse("-3") == nil)
}
