import Foundation
import Testing
@testable import MyWallet

private func ok(_ value: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(value, sourceLocation: sourceLocation)
}

private func emptyDocument() -> BudgetDocument {
    BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
}

/// A company held with the given number of shares at 1 zł each; no shares means only in the catalogue.
private func add(_ id: String, shares: Int, account: StockAccount = .ike, price: Int = 10_000,
                 to document: inout BudgetDocument) {
    _ = document.upsertStockInstrument(StockInstrument(
        id: id, symbol: id, name: id, pricePerShareTenThousandthPLN: price))
    guard shares > 0 else { return }
    let added = document.upsertStockTrade(StockTrade(id: UUID().uuidString, date: "2026-01-01", kind: .buy,
        quantityHundredMillionthShares: shares * 100_000_000, amountCents: 100), instrumentID: id, account: account)
    #expect(added)
}

@Test func sharesFallIntoTheSixLevelsOfThePolicy() {
    let policy = StockAllocationPolicy.example
    let levels = [0, 9, 10, 29, 30, 49, 50, 69, 70, 100, 101, 1_000].map(policy.level(shareTenths:))
    #expect(levels == [.review, .review, .standard, .standard, .significant, .significant,
                       .conviction, .conviction, .limit, .limit, .risk, .risk])
}

@Test func levelsHaveTheAskedColours() {
    #expect(AllocationLevel.allCases.map(\.tint) == [.red, .green, .green, .blue, .yellow, .red])
}

@Test func thresholdsMustGrowAndStayWithinTheWhole() {
    var document = emptyDocument()
    ok(!document.setStockAllocationPolicy(StockAllocationPolicy(boundaryTenths: [10, 30, 30, 70, 100])))
    ok(!document.setStockAllocationPolicy(StockAllocationPolicy(boundaryTenths: [0, 30, 50, 70, 100])))
    ok(!document.setStockAllocationPolicy(StockAllocationPolicy(boundaryTenths: [10, 30, 50, 70, 1_001])))
    ok(!document.setStockAllocationPolicy(StockAllocationPolicy(boundaryTenths: [10, 30, 50, 70])))
    #expect(document.stockAllocationPolicy == nil)
    ok(document.setStockAllocationPolicy(.example))
    #expect(document.stockAllocationPolicy == .example)
    ok(document.setStockAllocationPolicy(nil))
    #expect(document.stockAllocationPolicy == nil)
}

@Test func thePolicyIsSavedWithTheBudget() throws {
    var document = emptyDocument()
    ok(document.setStockAllocationPolicy(StockAllocationPolicy(boundaryTenths: [5, 20, 40, 60, 90])))
    let reopened = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(reopened.stockAllocationPolicy?.boundaryTenths == [5, 20, 40, 60, 90])
}

@Test func companiesAreMarkedByTheirShareOfAllAccountsTogether() {
    var document = emptyDocument()
    add("BIG", shares: 90, to: &document)
    add("MID", shares: 4, account: .ike, to: &document)
    add("MID", shares: 4, account: .brokerage, to: &document)
    add("TINY", shares: 2, to: &document)
    add("WATCHED", shares: 0, to: &document)
    add("UNPRICED", shares: 5, price: 0, to: &document)
    #expect(document.stockAllocationMarks().isEmpty)
    ok(document.setStockAllocationPolicy(.example))
    let marks = document.stockAllocationMarks()
    #expect(marks["BIG"] == AllocationMark(level: .risk, shareTenths: 900))
    #expect(marks["MID"] == AllocationMark(level: .limit, shareTenths: 80))
    #expect(marks["TINY"] == AllocationMark(level: .standard, shareTenths: 20))
    #expect(marks["WATCHED"] == nil && marks["UNPRICED"] == nil)
}
