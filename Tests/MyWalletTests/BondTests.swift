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

@Test func bondValidationAndUniquenessPerKind() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    ok(document.upsertBondPosition(bond()))
    var sameNameOtherKind = bond(kind: .fund); sameNameOtherKind.id = "c"
    ok(document.upsertBondPosition(sameNameOtherKind))
    var duplicate = bond(); duplicate.id = "d"; duplicate.name = "edo0634"
    ok(!document.upsertBondPosition(duplicate))
    var bad = bond(); bad.units = 0
    #expect(!bad.isValid)
    bad = bond(); bad.valueDate = "yesterday"
    #expect(!bad.isValid)
    bad = bond(); bad.maturityDate = "2034-13-01"
    #expect(!bad.isValid)
    bad = bond(); bad.currentValueCents = -1
    #expect(!bad.isValid)
    ok(document.removeBondPosition(id: "b"))
    #expect(document.allBondPositions.count == 1)
}

@Test func bondsRoundTripThroughJsonAndOlderDocumentsStillLoad() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    ok(document.upsertBondPosition(bond()))
    let decoded = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(decoded.allBondPositions == document.allBondPositions)
    let legacy = Data(#"{"months":[],"entries":[],"income":{},"reserve":{},"sourceTotals":{}}"#.utf8)
    #expect(try JSONDecoder().decode(BudgetDocument.self, from: legacy).allBondPositions.isEmpty)
}
