import Foundation
import Testing
@testable import MoneyMap

private func points(_ values: [(String, Double)]) -> [PricePoint] {
    values.map { PricePoint(date: $0.0, value: $0.1) }
}

private func close(_ value: Double?, _ expected: Double, _ tolerance: Double = 0.000_1) -> Bool {
    value.map { abs($0 - expected) < tolerance } ?? false
}

private func emptyDocument() -> BudgetDocument {
    BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
}

private func trade(_ date: String, _ kind: StockTradeKind, shares: Int, cents: Int, fee: Int? = nil,
                   currency: StockCurrency? = nil, plnCents: Int? = nil) -> StockTrade {
    StockTrade(id: UUID().uuidString, date: date, kind: kind,
               quantityHundredMillionthShares: shares * 100_000_000, amountCents: cents,
               currency: currency, amountPLNCents: plnCents, feeCents: fee)
}

private func dividend(_ date: String, name: String, cents: Int, tax: Int? = nil) -> InvestmentIncome {
    InvestmentIncome(id: UUID().uuidString, date: date, kind: .dividend, name: name, currency: .pln,
                     amountCents: cents, account: .ike, withheldTaxCents: tax)
}

@Test func portfolioValueFollowsSharesAndPrices() {
    let holding = PerformanceHolding(
        id: "A", symbol: "AAA",
        trades: [trade("2026-01-02", .buy, shares: 2, cents: 2_000),
                 trade("2026-01-06", .sell, shares: 1, cents: 1_500)],
        history: MarketHistory(currency: "PLN",
                               prices: points([("2026-01-02", 10), ("2026-01-05", 12), ("2026-01-06", 15)])))
    let result = TimeWeightedReturn.portfolio([holding], fx: [:])
    #expect(result.values == points([("2026-01-01", 0), ("2026-01-02", 20), ("2026-01-05", 24), ("2026-01-06", 15)]))
    #expect(result.includedIDs == ["A"])
}

@Test func netCapitalIsPurchasesMinusSalesMinusReceivedDividends() throws {
    var document = emptyDocument()
    for symbol in ["AAA", "OUT"] {
        let added = document.upsertStockInstrument(StockInstrument(
            id: symbol, symbol: symbol, name: symbol, pricePerShareTenThousandthPLN: 150_000))
        let bought = document.upsertStockTrade(trade("2026-01-02", .buy, shares: 2, cents: 2_000),
                                               instrumentID: symbol, account: .ike)
        #expect(added && bought)
    }
    let sold = document.upsertStockTrade(trade("2026-01-06", .sell, shares: 1, cents: 1_500),
                                         instrumentID: "AAA", account: .ike)
    #expect(sold)
    document.investmentIncomeEntries = [dividend("2026-01-07", name: "AAA", cents: 100),
                                        dividend("2026-01-07", name: "OUT", cents: 900)]

    // A company left out of the value is left out of the capital too.
    let flows = document.investedFlows(account: nil, instrumentIDs: ["AAA"])
    #expect(flows.map(\.amount) == [20, -15, -1])
    #expect(flows.map(\.date) == ["2026-01-02", "2026-01-06", "2026-01-07"])
    #expect(document.investedFlows(account: .ikze, instrumentIDs: ["AAA"]).isEmpty)
    #expect(PortfolioValue.capital(flows, on: "2026-01-06") == 5)
}

@Test func xirrIsTheAnnualRateThatBalancesTheFlows() {
    let single = [CashFlow(date: "2025-01-01", amount: 100)]
    #expect(close(PortfolioValue.xirr(single, value: 110, on: "2026-01-01"), 0.10))
    #expect(close(PortfolioValue.xirr(single, value: 121, on: "2027-01-01"), 0.10))
    #expect(close(PortfolioValue.xirr(single, value: 50, on: "2026-01-01"), -0.50))
    // Money added halfway has had half the time to grow.
    let two = [CashFlow(date: "2025-01-01", amount: 100), CashFlow(date: "2025-07-02", amount: 100)]
    let rate = PortfolioValue.xirr(two, value: 100 * 1.2 + 100 * pow(1.2, 183.0 / 365), on: "2026-01-01")
    #expect(close(rate, 0.20))
    #expect(PortfolioValue.xirr([], value: 10, on: "2026-01-01") == nil)
    #expect(PortfolioValue.xirr(single, value: 0, on: "2026-01-01") == nil)
    #expect(PortfolioValue.xirr(single, value: 110, on: "2025-01-01") == nil)
}

@Test func inflationRestatesFlowsAndReturns() {
    let cpi = points([("2025-01", 100), ("2026-01", 105)])
    #expect(close(PortfolioValue.inflation(cpi, from: "2025-01-15", to: "2026-01-20"), 1.05))
    // The latest published month serves days after it.
    #expect(close(PortfolioValue.inflation(cpi, from: "2025-01-15", to: "2026-03-20"), 1.05))
    #expect(PortfolioValue.inflation(cpi, from: "2024-12-31", to: "2026-01-20") == nil)
    let real = PortfolioValue.inToday([CashFlow(date: "2025-01-15", amount: 100)], on: "2026-01-20", cpi: cpi)
    #expect(close(real?.first?.amount, 105))
}

@Test func metricsAreAnnualisedOnlyFromAYearOfHistory() {
    let flows = [CashFlow(date: "2025-01-02", amount: 100)]
    let index = points([("2025-01-01", 1), ("2027-01-01", 1.21)])
    let long = PortfolioValue.metrics(flows: flows, values: points([("2025-01-01", 0), ("2027-01-01", 121)]),
                                      index: index, cpi: points([("2025-01", 100), ("2027-01", 110)]))
    #expect(close(long.twrTotal, 0.21))
    #expect(close(long.twrAnnual, 0.10))
    #expect(close(long.realTWRTotal, 1.21 / 1.1 - 1))
    #expect(long.xirr != nil && long.realXIRR != nil)
    #expect(long.realXIRR! < long.xirr!)

    let short = PortfolioValue.metrics(flows: flows, values: points([("2025-01-01", 0), ("2025-06-01", 110)]),
                                       index: points([("2025-01-01", 1), ("2025-06-01", 1.1)]), cpi: [])
    #expect(close(short.twrTotal, 0.1))
    #expect(short.twrAnnual == nil && short.xirr == nil && short.realTWRTotal == nil)
}

@Test func summaryAddsProfitsDividendsFeesAndTaxesInZloty() throws {
    var document = emptyDocument()
    let added = document.upsertStockInstrument(StockInstrument(
        id: "AAA", symbol: "AAA", name: "AAA", pricePerShareTenThousandthPLN: 150_000))
    // 100 USD for 400 zł with a 2 USD commission: 8 zł.
    let bought = document.upsertStockTrade(
        trade("2026-01-02", .buy, shares: 2, cents: 10_000, fee: 200, currency: .usd, plnCents: 40_000),
        instrumentID: "AAA", account: .ike)
    let sold = document.upsertStockTrade(trade("2026-01-06", .sell, shares: 1, cents: 25_000, fee: 500),
                                         instrumentID: "AAA", account: .ike)
    #expect(added && bought && sold)
    document.investmentIncomeEntries = [dividend("2026-01-07", name: "AAA", cents: 1_000, tax: 190)]

    let summary = document.investmentSummary(account: nil, instrumentIDs: ["AAA"])
    #expect(summary.realizedCents == 5_000)
    #expect(summary.unrealizedCents == -18_500)
    #expect(summary.dividendsCents == 1_000)
    #expect(summary.feesCents == 1_300)
    #expect(summary.taxesCents == 190)
    #expect(document.investmentSummary(account: .ikze, instrumentIDs: ["AAA"]).dividendsCents == 0)
    // Companies left out of the value are left out of the tiles too.
    let none = document.investmentSummary(account: nil, instrumentIDs: [])
    #expect(none.realizedCents == 0 && none.dividendsCents == 0 && none.feesCents == 0)
}

@Test func commissionAndTaxAreOptionalAndPersist() throws {
    let old = #"{"id":"t","date":"2026-01-02","kind":"buy","quantityHundredMillionthShares":100000000,"amountCents":100}"#
    #expect(try JSONDecoder().decode(StockTrade.self, from: Data(old.utf8)).feeCents == nil)
    let saved = try JSONDecoder().decode(StockTrade.self,
                                         from: JSONEncoder().encode(trade("2026-01-02", .buy, shares: 1, cents: 1, fee: 7)))
    #expect(saved.feeCents == 7)
    let entry = try JSONDecoder().decode(InvestmentIncome.self,
                                         from: JSONEncoder().encode(dividend("2026-01-07", name: "A", cents: 1, tax: 3)))
    #expect(entry.withheldTaxCents == 3)
    var negative = entry
    negative.date = "2026-01-07"
    negative.withheldTaxCents = -1
    #expect(!negative.isValid)
}

@Test func eurostatInflationIsReadByMonth() throws {
    let json = #"{"value":{"0":100.0,"2":101.5},"dimension":{"time":{"category":{"index":{"2025-01":0,"2025-02":1,"2025-03":2}}}}}"#
    #expect(try EurostatCPIClient.decode(Data(json.utf8)) == points([("2025-01", 100), ("2025-03", 101.5)]))
}

@Test func theValueChartStartsOnTheRangeStartEvenWithoutAPriceThatDay() {
    let values = points([("2025-12-12", 100), ("2025-12-30", 110), ("2026-01-30", 130)])
    let flows = [CashFlow(date: "2025-12-12", amount: 90), CashFlow(date: "2025-12-20", amount: 10)]
    // 14 December 2025 is a Sunday.
    let months = PortfolioValue.months(values: values, flows: flows, from: "2025-12-14")
    #expect(months.map(\.date) == ["2025-12-14", "2025-12-30", "2026-01-30"])
    #expect(months.first?.value == 100 && months.first?.capital == 90)
    #expect(months.last?.capital == 100)
}

@Test func aQuickSaleIsNotAnnualisedHoweverLongTheHistoryRuns() {
    let flows = [CashFlow(date: "2025-01-02", amount: 100), CashFlow(date: "2025-02-02", amount: -110)]
    let result = PortfolioValue.metrics(flows: flows, values: points([("2025-01-01", 0), ("2026-06-01", 0)]),
                                        index: points([("2025-01-01", 1), ("2026-06-01", 1.1)]), cpi: [])
    #expect(result.xirr == nil)
}

@Test func realValuesNeedInflationPublishedAfterTheFirstPurchase() {
    let flows = [CashFlow(date: "2026-10-05", amount: 100)]
    let result = PortfolioValue.metrics(flows: flows, values: points([("2026-10-04", 0), ("2026-12-01", 110)]),
                                        index: points([("2026-10-04", 1), ("2026-12-01", 1.1)]),
                                        cpi: points([("2026-09", 100), ("2026-10", 101)]))
    #expect(result.realTWRTotal == nil)
}
