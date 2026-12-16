import Foundation
import Testing
@testable import MyWallet

private func ok(_ value: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(value, sourceLocation: sourceLocation)
}

private func shares(_ count: Int) -> Int { count * 100_000_000 }

/// Tech 15% of the stock portfolio (1 500 zł of 10 000 zł). Apple was bought at 125 zł
/// and now costs 100 zł; the bank was bought at today's price.
private func portfolio(techTarget: Int = 2_000, applePrice: Int = 1_000_000) -> BudgetDocument {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    ok(document.upsertStockInstrument(StockInstrument(id: "aapl", symbol: "AAPL", name: "Apple",
        pricePerShareTenThousandthPLN: applePrice, countryCode: "US", sector: .technology)))
    ok(document.upsertStockInstrument(StockInstrument(id: "bank", symbol: "BANK", name: "Bank",
        pricePerShareTenThousandthPLN: 1_000_000, countryCode: "PL", sector: .finance)))
    ok(document.upsertStockTrade(StockTrade(id: "a", date: "2026-01-01", kind: .buy,
        quantityHundredMillionthShares: shares(15), amountCents: 187_500), instrumentID: "aapl", account: .brokerage))
    ok(document.upsertStockTrade(StockTrade(id: "b", date: "2026-01-01", kind: .buy,
        quantityHundredMillionthShares: shares(85), amountCents: 850_000), instrumentID: "bank", account: .brokerage))
    ok(document.setPortfolioTargets([StockAllocationTarget(id: "technology", basisPoints: techTarget),
                                     StockAllocationTarget(id: "finance", basisPoints: 10_000 - techTarget)],
                                    dimension: .sector))
    ok(document.upsertPriceWatch(PriceWatch(id: "w-aapl", kind: .stock, assetID: "aapl",
                                            alertBelowAverage: true, thresholdTicks: nil)))
    return document
}

@Test func cheapStockInAnUnderweightSectorIsWorthBuying() {
    let advice = PortfolioAdvisor.advice(for: portfolio())
    #expect(advice.hasTargets)
    #expect(advice.suggestions.count == 1)
    let apple = advice.suggestions[0]
    #expect(apple.name == "AAPL" && apple.verdict == .buy)
    #expect(apple.reasons.contains { $0.contains("20,0% poniżej średniej zakupu") })
    #expect(apple.reasons.contains { $0.contains("Technologia: 15,0% przy celu 20,0%") && $0.contains(Money.format(50_000)) })
}

@Test func thePolicyStopsAdvisingPurchasesFromTheLimitLevelUp() {
    // Apple is 15% of the shares, above the 7% from which purchases are held back.
    for price in [1_000_000, 1_300_000] {
        var document = portfolio(applePrice: price)
        ok(document.setStockAllocationPolicy(.example))
        let apple = PortfolioAdvisor.advice(for: document).suggestions.first
        #expect(apple?.verdict == .hold)
        #expect(apple?.allocation?.level == .risk)
        #expect(apple?.reasons.contains { $0.contains("Weryfikacja ryzyka") && $0.contains("polityka alokacji") } == true)
    }
}

@Test func theLimitLevelItselfStopsAdvisingPurchases() {
    var document = portfolio()
    ok(document.setStockAllocationPolicy(StockAllocationPolicy(boundaryTenths: [10, 30, 50, 150, 300])))
    let apple = PortfolioAdvisor.advice(for: document).suggestions.first
    #expect(apple?.allocation?.level == .limit)
    #expect(apple?.verdict == .hold)
}

@Test func belowTheLimitThePolicyOnlyMarksTheSuggestion() {
    var document = portfolio()
    ok(document.setStockAllocationPolicy(StockAllocationPolicy(boundaryTenths: [10, 30, 50, 200, 300])))
    let apple = PortfolioAdvisor.advice(for: document).suggestions.first
    #expect(apple?.verdict == .buy)
    #expect(apple?.allocation == AllocationMark(level: .conviction, shareTenths: 150))
}

@Test func cheapStockInAnOverweightSectorIsHeldBack() {
    let advice = PortfolioAdvisor.advice(for: portfolio(techTarget: 1_000))
    #expect(advice.suggestions.first?.verdict == .hold)
    #expect(advice.suggestions.first?.reasons.contains { $0.contains("powyżej celu") } == true)
}

@Test func underweightWithoutAPriceSignalIsOnlyMarkedUnderweight() {
    let advice = PortfolioAdvisor.advice(for: portfolio(applePrice: 1_300_000))
    #expect(advice.suggestions.map(\.verdict) == [.underweight])
}

@Test func withoutTargetsThereAreNoSuggestions() {
    var document = portfolio()
    ok(document.setPortfolioTargets([], dimension: .sector))
    let advice = PortfolioAdvisor.advice(for: document)
    #expect(!advice.hasTargets && advice.suggestions.isEmpty)
    #expect(document.portfolioTargets == nil)
}

@Test func customThresholdCountsAsAPriceSignalEvenWhenPriceIsAboveAverage() {
    var document = portfolio(applePrice: 1_300_000)
    ok(document.upsertPriceWatch(PriceWatch(id: "w-aapl", kind: .stock, assetID: "aapl",
                                            alertBelowAverage: false, thresholdTicks: 1_400_000)))
    let apple = PortfolioAdvisor.advice(for: document).suggestions.first
    #expect(apple?.verdict == .buy)
    #expect(apple?.reasons.contains { $0.contains("własnego progu") } == true)
}

@Test func assetClassTargetsDriveSuggestionsForNonStockAssets() {
    var document = portfolio()
    document.gold = GoldPortfolio(purchases: [], holdings: [], pricePerOunceCents: 311_035, sourceDescription: nil)
    ok(document.upsertGoldPurchase(GoldPurchase(id: "g", date: "2026-01-01",
        quantityTenThousandthGrams: 100_000, pricePerGramCents: 20_000, amountCents: 200_000)))
    ok(document.setPortfolioTargets([StockAllocationTarget(id: "stocks", basisPoints: 5_000),
                                     StockAllocationTarget(id: "gold", basisPoints: 5_000)],
                                    dimension: .assetClass))
    ok(document.upsertPriceWatch(PriceWatch(id: "w-gold", kind: .gold, assetID: "gold",
                                            alertBelowAverage: true, thresholdTicks: nil)))
    let gold = PortfolioAdvisor.advice(for: document).suggestions.first { $0.kind == .gold }
    #expect(gold?.verdict == .buy)
    #expect(gold?.reasons.contains { $0.contains("Złoto") && $0.contains("przy celu 50,0%") } == true)
    let classRows = PortfolioAdvisor.advice(for: document).rows[.assetClass] ?? []
    #expect(Set(classRows.compactMap(\.targetBasisPoints)) == [5_000])
}

@Test func countryGapsAndAccountTargetsAreReported() {
    var document = portfolio()
    ok(document.setPortfolioTargets([StockAllocationTarget(id: "US", basisPoints: 4_000),
                                     StockAllocationTarget(id: "PL", basisPoints: 6_000)], dimension: .country))
    ok(document.setStockTargets([StockAllocationTarget(id: "technology", basisPoints: 3_000),
                                 StockAllocationTarget(id: "finance", basisPoints: 7_000)],
                                account: .brokerage, dimension: .sector))
    let apple = PortfolioAdvisor.advice(for: document).suggestions[0]
    #expect(apple.reasons.contains { $0.contains("Stany Zjednoczone") || $0.contains("USA") })
    #expect(apple.accountNotes.contains { $0.contains("Rachunek zwykły") && $0.contains("przy celu 30,0%") })
}

@Test func unclassifiedStocksAreReportedAndTargetsAreValidated() {
    var document = portfolio()
    ok(document.upsertStockInstrument(StockInstrument(id: "x", symbol: "XYZ", name: "X",
        pricePerShareTenThousandthPLN: 1_000_000)))
    ok(document.upsertStockTrade(StockTrade(id: "x1", date: "2026-01-01", kind: .buy,
        quantityHundredMillionthShares: shares(1), amountCents: 10_000), instrumentID: "x", account: .ike))
    #expect(PortfolioAdvisor.advice(for: document).notes.contains { $0.contains("XYZ") })
    let before = document.portfolioTargets
    ok(!document.setPortfolioTargets([StockAllocationTarget(id: "technology", basisPoints: 5_000)], dimension: .sector))
    ok(!document.setPortfolioTargets([StockAllocationTarget(id: "bogus", basisPoints: 10_000)], dimension: .assetClass))
    ok(!document.setPortfolioTargets([StockAllocationTarget(id: "ZZZ", basisPoints: 10_000)], dimension: .country))
    #expect(document.portfolioTargets == before)
}

@Test func portfolioTargetsRoundTripAndOlderDocumentsStillLoad() throws {
    let document = portfolio()
    let decoded = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(decoded.portfolioTargets == document.portfolioTargets)
    let legacy = Data(#"{"months":[],"entries":[],"income":{},"reserve":{},"sourceTotals":{}}"#.utf8)
    #expect(try JSONDecoder().decode(BudgetDocument.self, from: legacy).portfolioTargets == nil)
}

@Test func duplicateTargetIdsLoadedFromJsonDoNotCrashTheAdvisor() throws {
    let json = Data(#"""
    {"months":[],"entries":[],"income":{},"reserve":{},"sourceTotals":{},
     "portfolioTargets":{"assetClasses":[{"id":"stocks","basisPoints":5000},{"id":"stocks","basisPoints":5000}],
       "sectors":[{"id":"technology","basisPoints":10000},{"id":"technology","basisPoints":1}],
       "countries":[{"id":"US","basisPoints":10000},{"id":"US","basisPoints":1}]}}
    """#.utf8)
    let document = try JSONDecoder().decode(BudgetDocument.self, from: json)
    let advice = PortfolioAdvisor.advice(for: document)
    #expect(advice.hasTargets)
}

@Test func classShareUsesOnlyClassesWithATargetAsTheBase() {
    var document = portfolio()
    document.gold = GoldPortfolio(purchases: [], holdings: [], pricePerOunceCents: 311_035, sourceDescription: nil)
    ok(document.upsertGoldPurchase(GoldPurchase(id: "g", date: "2026-01-01",
        quantityTenThousandthGrams: 100_000, pricePerGramCents: 10_000, amountCents: 100_000)))
    // Gold is worth 1 000 zł (10 g at 100 zł), stocks 10 000 zł. Only stocks and gold have targets.
    ok(document.setPortfolioTargets([StockAllocationTarget(id: "stocks", basisPoints: 8_000),
                                     StockAllocationTarget(id: "gold", basisPoints: 2_000)],
                                    dimension: .assetClass))
    let rows = PortfolioAdvisor.advice(for: document).rows[.assetClass] ?? []
    #expect(rows.first { $0.rawID == "gold" }?.actualBasisPoints == 909)
    #expect(rows.first { $0.rawID == "stocks" }?.actualBasisPoints == 9_091)
    #expect(rows.first { $0.rawID == "stocks" }?.baseCents == 1_100_000)
}

@Test func stockHeldInTwoAccountsIsOneCandidateWithValuesFromBoth() {
    var document = portfolio()
    ok(document.upsertStockTrade(StockTrade(id: "a2", date: "2026-02-01", kind: .buy,
        quantityHundredMillionthShares: shares(3), amountCents: 37_500), instrumentID: "aapl", account: .ike))
    ok(document.setStockTargets([StockAllocationTarget(id: "technology", basisPoints: 3_000),
                                 StockAllocationTarget(id: "finance", basisPoints: 7_000)],
                                account: .brokerage, dimension: .sector))
    let advice = PortfolioAdvisor.advice(for: document)
    #expect(advice.suggestions.filter { $0.name == "AAPL" }.count == 1)
    let tech = advice.rows[.sector]?.first { $0.rawID == "technology" }
    #expect(tech?.valueCents == 180_000)
    #expect((advice.suggestions.first?.accountNotes.count ?? 0) >= 2)
}

@Test func mixedUnderAndOverweightWithoutAPriceSignalProducesNoSuggestion() {
    var document = portfolio(applePrice: 1_300_000)
    ok(document.setPortfolioTargets([StockAllocationTarget(id: "US", basisPoints: 1_000),
                                     StockAllocationTarget(id: "PL", basisPoints: 9_000)], dimension: .country))
    #expect(PortfolioAdvisor.advice(for: document).suggestions.isEmpty)
}

@Test func lowercaseInstrumentCountryMatchesAnUppercaseTarget() {
    var document = portfolio()
    ok(document.setPortfolioTargets([], dimension: .sector))
    var apple = document.allStockInstruments.first { $0.id == "aapl" }!
    apple.countryCode = "us"
    ok(document.upsertStockInstrument(apple))
    ok(document.setPortfolioTargets([StockAllocationTarget(id: "US", basisPoints: 4_000),
                                     StockAllocationTarget(id: "PL", basisPoints: 6_000)], dimension: .country))
    #expect(PortfolioAdvisor.advice(for: document).suggestions.first?.verdict == .buy)
}

@Test func countryChoicesExcludeMacroRegionsAndNotesNeedSectorOrCountryTargets() {
    #expect(PortfolioCountries.isCountry("PL") && PortfolioCountries.isCountry("US"))
    #expect(!PortfolioCountries.isCountry("EU") && !PortfolioCountries.isCountry("001"))
    var document = portfolio()
    ok(document.upsertStockInstrument(StockInstrument(id: "x", symbol: "XYZ", name: "X",
        pricePerShareTenThousandthPLN: 1_000_000)))
    ok(document.upsertStockTrade(StockTrade(id: "x1", date: "2026-01-01", kind: .buy,
        quantityHundredMillionthShares: shares(1), amountCents: 10_000), instrumentID: "x", account: .ike))
    ok(document.setPortfolioTargets([], dimension: .sector))
    ok(document.setPortfolioTargets([StockAllocationTarget(id: "stocks", basisPoints: 10_000)], dimension: .assetClass))
    #expect(PortfolioAdvisor.advice(for: document).notes.isEmpty)
}

@Test func assetsThatAreNotWatchedNeverAppearAndWithoutWatchesNothingIsSuggested() {
    var document = portfolio()
    #expect(PortfolioAdvisor.advice(for: document).watchedCount == 1)
    document.removePriceWatch(id: "w-aapl")
    let advice = PortfolioAdvisor.advice(for: document)
    #expect(advice.suggestions.isEmpty && advice.watchedCount == 0)
    // Totals still use the whole portfolio, including unwatched holdings.
    #expect(advice.rows[.sector]?.first { $0.rawID == "technology" }?.valueCents == 150_000)
}

@Test func suggestionsCarryTheDividendInformationButItDoesNotChangeTheVerdict() throws {
    var document = portfolio()
    let withoutData = PortfolioAdvisor.advice(for: document).suggestions[0]
    #expect(withoutData.dividendNote?.contains("brak danych") == true)
    var apple = try #require(document.allStockInstruments.first { $0.id == "aapl" })
    apple.quotePriceTenThousandthCurrencyUnits = 1_000_000
    let recent = SavingsDates.text(SavingsDates.adding(days: -30, to: SavingsDates.today()))
    apple.dividends = DividendHistory(payments: [DividendPayment(date: recent, amountTenThousandths: 20_000)],
                                      fetchedAt: "2026-12-12T00:00:00Z")
    ok(document.upsertStockInstrument(apple))
    let withData = PortfolioAdvisor.advice(for: document).suggestions[0]
    #expect(withData.verdict == withoutData.verdict && withData.score == withoutData.score)
    #expect(withData.dividendNote?.contains("stopa dywidendy 2,0% rocznie, brutto") == true)
    #expect(withData.dividendNote?.contains("prognoza ok.") == true)
    apple.dividends = DividendHistory(payments: [], fetchedAt: "2026-12-12T00:00:00Z")
    ok(document.upsertStockInstrument(apple))
    #expect(PortfolioAdvisor.advice(for: document).suggestions[0].dividendNote?.contains("Nie wypłaca") == true)
}
