import Foundation
import Testing
@testable import MyWallet

private func cashPosition(id: String = "cash-eur", location: String = "Sejf") -> CashPosition {
    CashPosition(id: id, currency: .eur, location: location, purchases: [
        CashPurchase(id: "purchase-1", date: "2024-04-26", amountCents: 23_500,
            purchaseRateTenThousandthsPLN: 44_000, costPLNCents: 103_400),
        CashPurchase(id: "purchase-2", date: "2024-05-01", amountCents: 5_000,
            purchaseRateTenThousandthsPLN: 46_700, costPLNCents: 23_325)
    ])
}

@Test func cashTracksQuantityCostCurrentValueAndResult() {
    let position = cashPosition()
    let quote = CashQuote(currency: .eur, rateTenThousandthsPLN: 44_400,
        effectiveDate: "2026-12-04", source: .nbp)
    #expect(position.isValid)
    #expect(position.amountCents == 28_500)
    #expect(position.costPLNCents == 126_725)
    #expect(position.valueCents(quote: quote) == 126_540)
    #expect(position.gainCents(quote: quote) == -185)
    #expect(position.valueCents(quote: nil) == nil)
    #expect(CashRate.parse("4,4400") == 44_400)
    #expect(CashRate.parse("4,44001") == nil)
}

@Test func cashPositionsAreSeparateByPlaceAndCountInNetWorth() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let first = document.upsertCashPosition(cashPosition())
    let second = document.upsertCashPosition(cashPosition(id: "cash-eur-2", location: "Revolut"))
    #expect(first && second)
    let duplicate = document.upsertCashPosition(cashPosition(id: "other", location: "sejf"))
    #expect(!duplicate)
    #expect(OverviewFinanceSnapshot(document: document).assetTotalCents == 0)
    #expect(OverviewFinanceSnapshot(document: document).assetsWithoutQuote.count == 2)
    let quoted = document.setCashQuote(CashQuote(currency: .eur,
        rateTenThousandthsPLN: 44_400, effectiveDate: "2026-12-04", source: .nbp))
    #expect(quoted)
    #expect(OverviewFinanceSnapshot(document: document).assetTotalCents == 253_080)
    #expect(FamilyBalanceSnapshot(document: document).assetTotalCents == 253_080)
    document.familyMembers = [FamilyMember(id: "person", name: "Osoba")]
    let assigned = document.setOwnership([OwnershipShare(memberID: "person", basisPoints: 10_000)],
        for: "cash:cash-eur")
    #expect(assigned)
    let family = FamilyBalanceSnapshot(document: document)
    #expect(family.members[0].assetsCents == 126_540)
    #expect(family.unassignedAssetsCents == 126_540)
}

@Test func plnCashUsesOneToOneValueAndPersistsWithoutQuote() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let position = CashPosition(id: "pln", currency: .pln, location: "Portfel", purchases: [
        CashPurchase(id: "p", date: "2026-12-05", amountCents: 12_345,
            purchaseRateTenThousandthsPLN: 10_000, costPLNCents: 12_345)
    ])
    let inserted = document.upsertCashPosition(position)
    #expect(inserted)
    #expect(position.valueCents(quote: nil) == 12_345)
    let encoded = try JSONEncoder().encode(document)
    let decoded = try JSONDecoder().decode(BudgetDocument.self, from: encoded)
    #expect(decoded.allCashPositions == [position])
    #expect(OverviewFinanceSnapshot(document: decoded).assetTotalCents == 12_345)
    let legacy = Data(#"{"months":[],"entries":[],"income":{},"reserve":{},"sourceTotals":{}}"#.utf8)
    #expect(try JSONDecoder().decode(BudgetDocument.self, from: legacy).allCashPositions.isEmpty)
}

@Test func cashWithoutCostHasUnknownResultAndEditsDeletePrecisely() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    var position = cashPosition()
    position.purchases[1].purchaseRateTenThousandthsPLN = nil
    position.purchases[1].costPLNCents = nil
    #expect(position.isValid)
    let inserted = document.upsertCashPosition(position)
    #expect(inserted)
    let quoted = document.setCashQuote(CashQuote(currency: .eur,
        rateTenThousandthsPLN: 44_400, effectiveDate: "2026-12-04", source: .manual))
    #expect(quoted)
    #expect(document.allCashPositions[0].gainCents(quote: document.cashQuote(for: .eur)) == nil)
    let deleted = document.removeCashPurchase(id: "purchase-2", from: position.id)
    #expect(deleted)
    #expect(document.allCashPositions[0].amountCents == 23_500)
    #expect(document.allCashPositions[0].gainCents(quote: document.cashQuote(for: .eur)) != nil)
}

@Test func cashCalculationsMatchEURSpreadsheetExample() {
    let rows: [(String, Int, Int, Int)] = [
        ("2023-04-05", 73_500, 44_000, 323_400),
        ("2023-05-06", 5_000, 46_700, 23_325),
        ("2023-07-01", 5_000, 45_300, 22_650),
        ("2023-08-02", 5_000, 45_400, 22_700),
        ("2023-10-21", 11_500, 44_600, 51_290),
        ("2023-12-24", 10_000, 43_300, 43_300),
        ("2024-02-02", 10_000, 44_100, 44_100),
        ("2024-03-23", 10_000, 43_200, 43_200),
        ("2024-04-26", 23_500, 44_000, 103_400)
    ]
    let purchases = rows.enumerated().map { index, row in
        CashPurchase(id: "\(index)", date: row.0, amountCents: row.1,
            purchaseRateTenThousandthsPLN: row.2, costPLNCents: row.3)
    }
    let position = CashPosition(id: "example", currency: .eur, location: "Przykład", purchases: purchases)
    let quote = CashQuote(currency: .eur, rateTenThousandthsPLN: 44_406,
        effectiveDate: "2026-12-04", source: .manual)
    #expect(position.isValid)
    #expect(position.amountCents == 153_500)
    #expect(position.costPLNCents == 677_365)
    #expect(position.averagePurchaseRateTenThousandthsPLN == 44_511)
    #expect(position.averagePurchaseCostCents == 75_263)
    #expect(position.valueCents(quote: quote) == 681_632)
    #expect(position.gainCents(quote: quote) == 4_267)
}

@Test func cashSupportsCHFNBPQuoteWithoutPenceConversion() {
    let date = LoanDates.parse("2026-12-04")
    #expect(NBPStockFXClient.url(currency: .chf, on: date)?.absoluteString.contains("/chf/") == true)
    let quote = StockFXQuote(currency: .chf, effectiveDate: "2026-12-04",
        plnPerUnit: Decimal(string: "4.9876")!)
    #expect(CashRate.units(from: quote) == 49_876)
    #expect(quote.convertedCents(10_000) == 49_876)
}

@Test func cashWithdrawalReducesValueAndRemainingAverageCost() throws {
    var position = cashPosition()
    position.withdrawals = [CashWithdrawal(id: "withdraw-1", date: "2024-05-02", amountCents: 10_000)]
    #expect(position.isValid)
    #expect(position.purchasedAmountCents == 28_500)
    #expect(position.withdrawnAmountCents == 10_000)
    #expect(position.amountCents == 18_500)
    #expect(position.costPLNCents == 82_260)
    #expect(position.averagePurchaseCostCents == 63_363)
    let quote = CashQuote(currency: .eur, rateTenThousandthsPLN: 44_400,
        effectiveDate: "2026-12-04", source: .manual)
    #expect(position.valueCents(quote: quote) == 82_140)
    #expect(position.gainCents(quote: quote) == -120)
    let decoded = try JSONDecoder().decode(CashPosition.self, from: JSONEncoder().encode(position))
    #expect(decoded == position)
}

@Test func cashRejectsFuturePurchasesAndHistoricalOverdrafts() {
    var position = cashPosition()
    position.purchases[1].date = "9999-12-31"
    #expect(!position.isValid)
    position = cashPosition()
    position.withdrawals = [CashWithdrawal(id: "early", date: "2024-04-25", amountCents: 1_000)]
    #expect(!position.isValid)
    position.withdrawals = [CashWithdrawal(id: "too-much", date: "2024-04-27", amountCents: 30_000)]
    #expect(!position.isValid)
    position.withdrawals = [CashWithdrawal(id: "valid", date: "2024-04-27", amountCents: 10_000)]
    #expect(position.isValid)
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let inserted = document.upsertCashPosition(position)
    #expect(inserted)
    let removed = document.removeCashPurchase(id: "purchase-1", from: position.id)
    #expect(!removed)
    #expect(document.allCashPositions[0].purchases.count == 2)
}

@Test func unknownPurchaseCostDoesNotPoisonLaterFullyReplacedCash() {
    let position = CashPosition(id: "cash", currency: .eur, location: "Sejf", purchases: [
        CashPurchase(id: "unknown", date: "2024-01-01", amountCents: 10_000,
            purchaseRateTenThousandthsPLN: nil, costPLNCents: nil),
        CashPurchase(id: "known", date: "2024-01-03", amountCents: 10_000,
            purchaseRateTenThousandthsPLN: 40_000, costPLNCents: 40_000)
    ], withdrawals: [CashWithdrawal(id: "spent", date: "2024-01-02", amountCents: 10_000)])
    #expect(position.isValid)
    #expect(position.amountCents == 10_000)
    #expect(position.costPLNCents == 40_000)
    let quote = CashQuote(currency: .eur, rateTenThousandthsPLN: 45_000,
        effectiveDate: "2026-12-04", source: .manual)
    #expect(position.gainCents(quote: quote) == 5_000)
}
