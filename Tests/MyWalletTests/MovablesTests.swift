import Foundation
import Testing
@testable import MyWallet

private func movableDate(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: "\(text)T12:00:00Z")!
}

private func emptyDocument() -> BudgetDocument {
    BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
}

@Test func movableValidationRequiresNameFullDatesAndPositiveAmounts() {
    let valid = MovableAsset(id: "car", name: "Auto", category: .car, purchaseDate: "2022-05-10",
                             purchaseValueCents: 8_000_000, valuations: [])
    #expect(valid.isValid)
    var asset = valid
    asset.name = "  "
    #expect(!asset.isValid)
    asset = valid; asset.purchaseDate = "2022"
    #expect(!asset.isValid)
    asset = valid; asset.purchaseDate = "2022-02-30"
    #expect(!asset.isValid)
    asset = valid; asset.purchaseValueCents = 0
    #expect(!asset.isValid)
    asset = valid
    asset.valuations = [MovableValuation(id: "a", date: "2024-01-01", amountCents: 1),
                        MovableValuation(id: "b", date: "2024-01-01", amountCents: 2)]
    #expect(!asset.isValid)
}

@Test func movableHistoryUsesLatestValuationNotAfterDateAndReportsChange() throws {
    var document = emptyDocument()
    let added = document.upsertMovableAsset(MovableAsset(id: "car", name: "Auto", category: .car,
        purchaseDate: "2022-05-10", purchaseValueCents: 8_000_000, valuations: []))
    let first = document.upsertMovableValuation(
        MovableValuation(id: "v1", date: "2024-01-01", amountCents: 6_000_000), assetID: "car")
    let second = document.upsertMovableValuation(
        MovableValuation(id: "v2", date: "2025-06-01", amountCents: 5_000_000), assetID: "car")
    let future = document.upsertMovableValuation(
        MovableValuation(id: "v3", date: "2030-01-01", amountCents: 9_000_000), assetID: "car")
    #expect(added && first && second && future)
    let duplicateDay = document.upsertMovableValuation(
        MovableValuation(id: "v4", date: "2025-06-01", amountCents: 1), assetID: "car")
    let yearOnly = document.upsertMovableValuation(
        MovableValuation(id: "v5", date: "2025", amountCents: 1), assetID: "car")
    let unknownAsset = document.upsertMovableValuation(
        MovableValuation(id: "v6", date: "2025-07-01", amountCents: 1), assetID: "missing")
    #expect(!duplicateDay && !yearOnly && !unknownAsset)
    let saved = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    let car = saved.allMovableAssets[0]
    #expect(car.valuations.count == 3)
    #expect(car.latestValuation(on: movableDate("2023-01-01")) == nil)
    #expect(car.latestValuation(on: movableDate("2024-06-01"))?.amountCents == 6_000_000)
    #expect(car.latestValuation(on: movableDate("2026-01-01"))?.amountCents == 5_000_000)
    #expect(car.changeSincePurchaseCents(on: movableDate("2026-01-01")) == -3_000_000)
    #expect(car.changeSincePurchaseFraction(on: movableDate("2026-01-01")) == -0.375)
    #expect(car.changeSincePurchaseCents(on: movableDate("2023-01-01")) == nil)
    let removed = document.removeMovableValuation(id: "v2", assetID: "car")
    #expect(removed)
    #expect(document.allMovableAssets[0].valuations.count == 2)
}

@Test func movablesReconcileOverviewFamilyOwnershipAndLegacyDocuments() throws {
    var document = emptyDocument()
    document.movableAssets = [
        MovableAsset(id: "car", name: "Auto", category: .car, purchaseDate: "2022-05-10",
                     purchaseValueCents: 8_000_000,
                     valuations: [MovableValuation(id: "v", date: "2025-06-01", amountCents: 5_000_001)]),
        MovableAsset(id: "pc", name: "Laptop", category: .computer, purchaseDate: "2025-01-01",
                     purchaseValueCents: 1_000_000, valuations: [])
    ]
    _ = document.upsertFamilyMember(FamilyMember(id: "anna", name: "Anna"))
    _ = document.upsertFamilyMember(FamilyMember(id: "jan", name: "Jan"))
    let assigned = document.setOwnership([OwnershipShare(memberID: "anna", basisPoints: 5_000),
                                          OwnershipShare(memberID: "jan", basisPoints: 5_000)],
                                         for: "movable:car")
    #expect(assigned)
    let asOf = movableDate("2026-01-01")
    let overview = OverviewFinanceSnapshot(document: document, asOf: asOf)
    let family = FamilyBalanceSnapshot(document: document, asOf: asOf)
    #expect(overview.assets.first(where: { $0.id == "movables" })?.valueCents == 5_000_001)
    #expect(overview.movablesWithoutValuation == ["Laptop"])
    #expect(family.members.reduce(0) { $0 + $1.assetsCents } == 5_000_001)
    #expect(family.unassignedAssetsCents == 0)
    let removed = document.removeMovableAsset(id: "car")
    #expect(removed)
    document.pruneOwnershipAssignments()
    #expect(document.ownership(for: "movable:car").isEmpty)
    #expect(PortfolioAssetClass(overviewAssetID: "movables") == nil)

    let legacy = Data(#"{"months":[],"entries":[],"income":{},"reserve":{},"sourceTotals":{}}"#.utf8)
    #expect(try JSONDecoder().decode(BudgetDocument.self, from: legacy).allMovableAssets.isEmpty)
}
