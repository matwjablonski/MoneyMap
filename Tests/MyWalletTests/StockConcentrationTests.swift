import Foundation
import Testing
@testable import MyWallet

/// One share of each company, priced so that it is worth the given number of złoty.
private func concentrationDocument(_ values: [Int], account: StockAccount = .ike) -> BudgetDocument {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    for (index, value) in values.enumerated() {
        let symbol = String(format: "C%02d", index)
        let added = document.upsertStockInstrument(StockInstrument(
            id: symbol, symbol: symbol, name: symbol, pricePerShareTenThousandthPLN: value * 10_000,
            countryCode: "PL", sector: .finance))
        #expect(added)
        let bought = document.upsertStockTrade(StockTrade(
            id: symbol, date: "2026-01-01", kind: .buy,
            quantityHundredMillionthShares: 100_000_000, amountCents: 10_000),
            instrumentID: symbol, account: account)
        #expect(bought)
    }
    return document
}

private func concentration(_ values: [Int]) -> StockConcentration {
    StockAllocationSnapshot(document: concentrationDocument(values), account: .ike).concentration
}

@Test func concentrationMeasuresTheLargestCompanies() {
    // 100 zł in total, so every value is also its percentage.
    let result = concentration([5, 30, 4, 20, 6, 10, 8, 3, 7, 2, 1, 4])
    #expect(result.companyCount == 12)
    #expect(result.holdings.map(\.valueCents).prefix(3) == [3_000, 2_000, 1_000])
    #expect(result.holdings.first?.symbol == "C01")
    #expect(result.topShareTenths(1) == 300)
    #expect(result.topShareTenths(5) == 750)
    #expect(result.topShareTenths(10) == 970)
}

@Test func concentrationSegmentsShowFiveCompaniesThenTwoGroups() {
    let segments = concentration([30, 20, 10, 8, 7, 6, 5, 4, 4, 3, 2, 1]).segments
    #expect(segments.map(\.kind) == [.company, .company, .company, .company, .company, .nextFive, .rest])
    #expect(segments.map(\.valueCents) == [3_000, 2_000, 1_000, 800, 700, 2_200, 300])
    #expect(segments[5].symbols == ["C05", "C06", "C07", "C08", "C09"])
    #expect(segments[6].symbols == ["C10", "C11"])

    #expect(concentration([3, 1]).segments.map(\.kind) == [.company, .company])
    #expect(concentration([1, 1, 1, 1, 1, 1]).segments.last?.symbols == ["C05"])
}

@Test func concentrationComputesMedianHHIAndEffectiveCount() {
    let equal = concentration([25, 25, 25, 25])
    #expect(equal.herfindahlIndex == 2_500)
    #expect(equal.effectiveCompanyCount == 4)
    #expect(equal.medianCents == 2_500)

    let uneven = concentration([60, 30, 10])
    #expect(uneven.herfindahlIndex == 4_600)
    #expect(abs(uneven.effectiveCompanyCount - 1 / 0.46) < 0.000_001)
    #expect(uneven.medianCents == 3_000)

    #expect(concentration([1, 2, 4, 9]).medianCents == 300)
}

@Test func concentrationWithoutPricedSharesIsEmpty() {
    let result = concentration([0])
    #expect(result.companyCount == 0 && result.segments.isEmpty)
    #expect(result.topShareTenths(5) == 0 && result.medianCents == 0)
    #expect(result.herfindahlIndex == 0 && result.effectiveCompanyCount == 0)
}

@Test func combinedConcentrationTreatsOneCompanyOnSeveralAccountsAsOne() {
    var document = concentrationDocument([10, 30])
    let bought = document.upsertStockTrade(StockTrade(
        id: "C00-ikze", date: "2026-01-01", kind: .buy,
        quantityHundredMillionthShares: 500_000_000, amountCents: 10_000),
        instrumentID: "C00", account: .ikze)
    #expect(bought)

    let combined = StockAllocationSnapshot(document: document, account: nil).concentration
    #expect(combined.holdings == [StockConcentration.Holding(id: "C00", symbol: "C00", valueCents: 6_000),
                                  StockConcentration.Holding(id: "C01", symbol: "C01", valueCents: 3_000)])
}
