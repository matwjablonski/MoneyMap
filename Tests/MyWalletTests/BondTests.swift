import Foundation
import Testing
@testable import MyWallet

private func ok(_ value: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(value, sourceLocation: sourceLocation)
}

private func bond(kind: BondKind = .treasury, valueDate: String = "2026-12-12") -> BondPosition {
    BondPosition(id: "b", name: "EDO0634", kind: kind, units: 10, costCents: 100_000,
                 currentValueCents: 107_140, valueDate: valueDate, maturityDate: "2034-06-01",
                 rateDescription: "5,95% w pierwszym roku")
}

@Test func bondShowsGainAndGoesStaleAfterThirtyDays() {
    let item = bond()
    #expect(item.gainCents == 7_140)
    #expect(item.ageInDays(asOf: SavingsDates.date("2026-12-12")!) == 0)
    #expect(!item.isStale(asOf: SavingsDates.date("2027-01-11")!))
    #expect(item.isStale(asOf: SavingsDates.date("2027-01-12")!))
    #expect(item.ageInDays(asOf: SavingsDates.date("2026-12-01")!) == 0)
}

@Test func bondMaturityIsOptionalAndDetected() {
    var item = bond()
    #expect(!item.isMatured(on: SavingsDates.date("2034-05-31")!))
    #expect(item.isMatured(on: SavingsDates.date("2034-06-01")!))
    item.maturityDate = nil
    #expect(!item.isMatured(on: SavingsDates.date("2040-01-01")!))
}

@Test func bondValidationAndRepeatedPurchasesOfTheSameSeries() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    ok(document.upsertBondPosition(bond()))
    var sameNameOtherKind = bond(kind: .fund); sameNameOtherKind.id = "c"
    ok(document.upsertBondPosition(sameNameOtherKind))
    var secondPurchase = bond(); secondPurchase.id = "d"
    ok(document.upsertBondPosition(secondPurchase))
    #expect(document.allBondPositions.count == 3)
    var bad = bond(); bad.units = 0
    #expect(!bad.isValid)
    bad = bond(); bad.valueDate = "yesterday"
    #expect(!bad.isValid)
    bad = bond(); bad.maturityDate = "2034-13-01"
    #expect(!bad.isValid)
    bad = bond(); bad.currentValueCents = -1
    #expect(!bad.isValid)
    ok(document.removeBondPosition(id: "b"))
    #expect(document.allBondPositions.count == 2)
}

@Test func bondsRoundTripThroughJsonAndOlderDocumentsStillLoad() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    ok(document.upsertBondPosition(bond()))
    let decoded = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(decoded.allBondPositions == document.allBondPositions)
    let legacy = Data(#"{"months":[],"entries":[],"income":{},"reserve":{},"sourceTotals":{}}"#.utf8)
    #expect(try JSONDecoder().decode(BudgetDocument.self, from: legacy).allBondPositions.isEmpty)
}

@Test func dirtyPricePerUnitDrivesTheValueAndIsConvertedToPln() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    var item = bond()
    item.currency = .usd
    item.dirtyPriceTicks = 1_071_400
    item.currentValueCents = BondPosition.valueCents(units: 10, priceTicks: 1_071_400)
    #expect(item.currentValueCents == 107_140)
    #expect(item.isValid)
    #expect(item.pricePLNTicks(in: document) == nil)
    ok(document.setCashQuote(CashQuote(currency: .usd, rateTenThousandthsPLN: 40_250,
        effectiveDate: "2026-03-01", source: .manual)))
    #expect(item.pricePLNTicks(in: document) == 4_312_385)
    #expect(item.valuePLNCents(in: document) == 431_239)
    item.currentValueCents += 1
    #expect(!item.isValid)
}

@Test func olderBondsDeriveTheirPriceFromTheManualValue() {
    let item = bond()
    #expect(item.dirtyPriceTicks == nil)
    #expect(item.effectivePriceTicks == 1_071_400)
    #expect(SavingsCurrency.formatPrice(1_071_400, .pln).hasSuffix("zł"))
    #expect(SavingsCurrency.formatPrice(1_071_400, .eur).hasSuffix("EUR"))
    #expect(BondPosition.valueCents(units: 3, priceTicks: 1_000_050) == 30_002)
}
