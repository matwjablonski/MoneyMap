import Foundation
import Testing
@testable import MyWallet

@Test func stockAllocationUsesOnlyOwnedPricedSharesOnSelectedAccount() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let instruments: [(String, String?, StockSector?, Int)] = [
        ("TECH-US", "US", .technology, 1_000_000),
        ("TECH-PL", "PL", .technology, 1_000_000),
        ("FIN-US", "US", .finance, 1_000_000),
        ("UNKNOWN", nil, nil, 1_000_000),
        ("NO-QUOTE", "US", .technology, 0)
    ]
    for (symbol, country, sector, price) in instruments {
        let added = document.upsertStockInstrument(StockInstrument(
            id: symbol, symbol: symbol, name: symbol, pricePerShareTenThousandthPLN: price,
            countryCode: country, sector: sector))
        #expect(added)
        let bought = document.upsertStockTrade(StockTrade(
            id: "\(symbol)-ike", date: "2026-01-01", kind: .buy,
            quantityHundredMillionthShares: 100_000_000, amountCents: 10_000),
            instrumentID: symbol, account: .ike)
        #expect(bought)
    }
    let brokerageBought = document.upsertStockTrade(StockTrade(
        id: "TECH-US-brokerage", date: "2026-01-01", kind: .buy,
        quantityHundredMillionthShares: 200_000_000, amountCents: 20_000),
        instrumentID: "TECH-US", account: .brokerage)
    #expect(brokerageBought)

    let ike = StockAllocationSnapshot(document: document, account: .ike)
    #expect(ike.ownedPositionCount == 5)
    #expect(ike.totalValueCents == 40_000)
    #expect(ike.sectorSlices.reduce(0) { $0 + $1.valueCents } == ike.totalValueCents)
    #expect(ike.countrySlices.reduce(0) { $0 + $1.valueCents } == ike.totalValueCents)
    #expect(ike.sectorSlices.first(where: { $0.id == StockSector.technology.rawValue })?.valueCents == 20_000)
    #expect(ike.sectorSlices.first(where: { $0.id == StockSector.technology.rawValue })?.companyCount == 3)
    #expect(ike.sectorSlices.first(where: { $0.id == StockSector.finance.rawValue })?.valueCents == 10_000)
    #expect(ike.sectorSlices.first(where: { $0.id == StockAllocationSnapshot.missingClassification })?.valueCents == 10_000)
    #expect(ike.countrySlices.first(where: { $0.id == "US" })?.valueCents == 20_000)
    #expect(ike.countrySlices.first(where: { $0.id == "US" })?.companyCount == 3)
    #expect(ike.countrySlices.first(where: { $0.id == "PL" })?.valueCents == 10_000)
    #expect(ike.excludedSymbols == ["NO-QUOTE"])

    let brokerage = StockAllocationSnapshot(document: document, account: .brokerage)
    #expect(brokerage.totalValueCents == 20_000)
    #expect(brokerage.sectorSlices.count == 1 && brokerage.countrySlices.count == 1)
    #expect(brokerage.sectorSlices[0].companyCount == 1)
    let ikze = StockAllocationSnapshot(document: document, account: .ikze)
    #expect(ikze.ownedPositionCount == 0 && ikze.totalValueCents == 0)
}

@Test func stockTargetsAreIndependentByAccountAndDimensionAndPersist() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    #expect(document.stockTargets(account: .ike, dimension: .sector).reduce(0) { $0 + $1.basisPoints } == 10_000)
    #expect(document.stockTargets(account: .ike, dimension: .sector).first(where: {
        $0.id == StockSector.technology.rawValue
    })?.basisPoints == 1_800)
    #expect(document.stockTargets(account: .brokerage, dimension: .sector).isEmpty)
    #expect(document.stockTargets(account: .ikze, dimension: .sector).isEmpty)
    let ikeSectors = document.setStockTargets([
        StockAllocationTarget(id: StockSector.technology.rawValue, basisPoints: 6_000),
        StockAllocationTarget(id: StockSector.finance.rawValue, basisPoints: 4_000)
    ], account: .ike, dimension: .sector)
    let brokerageSectors = document.setStockTargets([
        StockAllocationTarget(id: StockSector.technology.rawValue, basisPoints: 10_000)
    ], account: .brokerage, dimension: .sector)
    let ikeCountries = document.setStockTargets([
        StockAllocationTarget(id: "PL", basisPoints: 5_000),
        StockAllocationTarget(id: "US", basisPoints: 5_000)
    ], account: .ike, dimension: .country)
    let invalid = document.setStockTargets([
        StockAllocationTarget(id: "PL", basisPoints: 9_999)
    ], account: .ike, dimension: .country)
    #expect(ikeSectors && brokerageSectors && ikeCountries && !invalid)
    let restored = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(restored.stockTargets(account: .ike, dimension: .sector).count == 2)
    #expect(restored.stockTargets(account: .brokerage, dimension: .sector).count == 1)
    #expect(restored.stockTargets(account: .ikze, dimension: .sector).isEmpty)
    #expect(restored.stockTargets(account: .ike, dimension: .country).count == 2)
}

@Test func clearingInitialIKESectorTargetsDoesNotRestoreDefaults() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let cleared = document.setStockTargets([], account: .ike, dimension: .sector)
    #expect(cleared)
    let restored = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(restored.stockTargets(account: .ike, dimension: .sector).isEmpty)
}

@Test func stockTargetArrowsFollowDisplayedOneDecimalPercent() {
    #expect(StockTargetStatus.compare(valueCents: 1_890, totalCents: 10_000,
                                      targetBasisPoints: 1_800) == .above)
    #expect(StockTargetStatus.compare(valueCents: 1_330, totalCents: 10_000,
                                      targetBasisPoints: 1_500) == .below)
    #expect(StockTargetStatus.compare(valueCents: 904, totalCents: 10_000,
                                      targetBasisPoints: 900) == .onTarget)
    #expect(StockTargetStatus.actualTenthsPercent(valueCents: 904, totalCents: 10_000) == 90)
    #expect(StockTargetStatus.compare(valueCents: 0, totalCents: 0,
                                      targetBasisPoints: 300) == .below)
}

private func sectorDeviationDocument(_ holdings: [(String, StockSector?, Int)]) -> BudgetDocument {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    for (symbol, sector, price) in holdings {
        let added = document.upsertStockInstrument(StockInstrument(
            id: symbol, symbol: symbol, name: symbol, pricePerShareTenThousandthPLN: price,
            countryCode: "PL", sector: sector))
        #expect(added)
        let bought = document.upsertStockTrade(StockTrade(
            id: "\(symbol)-ike", date: "2026-01-01", kind: .buy,
            quantityHundredMillionthShares: 100_000_000, amountCents: 10_000),
            instrumentID: symbol, account: .ike)
        #expect(bought)
    }
    return document
}

@Test func sectorDeviationsAreActualMinusTargetFromOverweightToUnderweight() {
    let document = sectorDeviationDocument([
        ("TECH", .technology, 3_000_000), ("FIN", .finance, 1_000_000),
        ("UNKNOWN", nil, 1_000_000), ("NO-QUOTE", .media, 0)
    ])
    let deviations = StockAllocationSnapshot(document: document, account: .ike).sectorDeviations(targets: [
        StockAllocationTarget(id: StockSector.technology.rawValue, basisPoints: 5_000),
        StockAllocationTarget(id: StockSector.finance.rawValue, basisPoints: 2_000),
        StockAllocationTarget(id: StockSector.esg.rawValue, basisPoints: 3_000)
    ])
    // Held without a target counts fully as overweight; a target without shares as underweight.
    #expect(deviations == [
        StockSectorDeviation(id: StockAllocationSnapshot.missingClassification, tenthsPoints: 200),
        StockSectorDeviation(id: StockSector.technology.rawValue, tenthsPoints: 100),
        StockSectorDeviation(id: StockSector.finance.rawValue, tenthsPoints: 0),
        StockSectorDeviation(id: StockSector.esg.rawValue, tenthsPoints: -300)
    ])
}

@Test func sectorDeviationsNeedBothTargetsAndPricedShares() {
    let target = [StockAllocationTarget(id: StockSector.technology.rawValue, basisPoints: 10_000)]
    let priced = sectorDeviationDocument([("TECH", .technology, 1_000_000)])
    #expect(StockAllocationSnapshot(document: priced, account: .ike).sectorDeviations(targets: []).isEmpty)
    #expect(StockAllocationSnapshot(document: priced, account: .ikze).sectorDeviations(targets: target).isEmpty)
    let unpriced = sectorDeviationDocument([("TECH", .technology, 0)])
    #expect(StockAllocationSnapshot(document: unpriced, account: .ike).sectorDeviations(targets: target).isEmpty)
}

@Test func sectorDeviationsRoundTargetsLikeTheTableArrows() {
    // 12,4% held against a 12,35% target: the table says "on target", so the chart must show zero.
    let document = sectorDeviationDocument([("TECH", .technology, 1_240_000), ("FIN", .finance, 8_760_000)])
    let deviations = StockAllocationSnapshot(document: document, account: .ike).sectorDeviations(targets: [
        StockAllocationTarget(id: StockSector.technology.rawValue, basisPoints: 1_235),
        StockAllocationTarget(id: StockSector.finance.rawValue, basisPoints: 8_765)
    ])
    #expect(deviations.first { $0.id == StockSector.technology.rawValue }?.tenthsPoints == 0)
}

@Test func combinedAllocationSumsAllAccountsAndCountsEachCompanyOnce() {
    var document = sectorDeviationDocument([("TECH", .technology, 1_000_000), ("FIN", .finance, 1_000_000)])
    for account in [StockAccount.ikze, .brokerage] {
        let bought = document.upsertStockTrade(StockTrade(
            id: "TECH-\(account.id)", date: "2026-01-01", kind: .buy,
            quantityHundredMillionthShares: 100_000_000, amountCents: 10_000),
            instrumentID: "TECH", account: account)
        #expect(bought)
    }

    let combined = StockAllocationSnapshot(document: document, account: nil)
    #expect(combined.totalValueCents == 40_000)
    let technology = combined.sectorSlices.first { $0.id == StockSector.technology.rawValue }
    #expect(technology?.valueCents == 30_000)
    #expect(technology?.companyCount == 1)
    #expect(combined.countrySlices == [StockAllocationSlice(id: "PL", valueCents: 40_000, companyCount: 2)])
}

@Test func combinedAllocationUsesPortfolioTargetsAndLeavesAccountTargetsAlone() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    // The preset IKE targets are not targets of the whole portfolio.
    #expect(document.allocationTargets(account: nil, dimension: .sector).isEmpty)

    let sectors = [StockAllocationTarget(id: StockSector.finance.rawValue, basisPoints: 10_000)]
    let countries = [StockAllocationTarget(id: "PL", basisPoints: 10_000)]
    let savedSectors = document.setAllocationTargets(sectors, account: nil, dimension: .sector)
    let savedCountries = document.setAllocationTargets(countries, account: nil, dimension: .country)
    #expect(savedSectors && savedCountries)
    #expect(document.portfolioTargets(.sector) == sectors)
    #expect(document.portfolioTargets(.country) == countries)
    #expect(document.allocationTargets(account: nil, dimension: .country) == countries)
    #expect(document.allocationTargets(account: .ike, dimension: .sector).count == 14)

    let savedOnAccount = document.setAllocationTargets(countries, account: .ikze, dimension: .country)
    #expect(savedOnAccount)
    #expect(document.stockTargets(account: .ikze, dimension: .country) == countries)
    #expect(document.portfolioTargets(.sector) == sectors)
}

@Test func countryTargetsOfTheWholePortfolioAreOfferedForRealCountriesOnly() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    for (symbol, country) in [("FUND", "EU"), ("PKO", "PL"), ("NONE", nil)] as [(String, String?)] {
        let added = document.upsertStockInstrument(StockInstrument(
            id: symbol, symbol: symbol, name: symbol, pricePerShareTenThousandthPLN: 1_000_000,
            countryCode: country, sector: .finance))
        #expect(added)
        let bought = document.upsertStockTrade(StockTrade(
            id: symbol, date: "2026-01-01", kind: .buy,
            quantityHundredMillionthShares: 100_000_000, amountCents: 10_000),
            instrumentID: symbol, account: .ike)
        #expect(bought)
    }

    #expect(StockAllocationSnapshot(document: document, account: nil).targetCountries(account: nil) == ["PL"])
    // Account targets accept regions, so the single-account editor keeps offering them.
    let ike = StockAllocationSnapshot(document: document, account: .ike).targetCountries(account: .ike)
    #expect(ike.sorted() == ["EU", "PL"])
}
