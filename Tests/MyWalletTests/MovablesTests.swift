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
                             purchaseValueCents: 8_000_000, valuations: [], vin: "WVWZZZ1JZXW000001", registrationNumber: "WA 12345")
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

@Test func movableIdentifiersAreRequiredPerCategoryAndRoundTrip() throws {
    var car = MovableAsset(id: "car", name: "Auto", category: .car, purchaseDate: "2022-05-10",
                           purchaseValueCents: 8_000_000, valuations: [])
    #expect(!car.isValid)
    car.vin = "WVWZZZ1JZXW000001"
    #expect(!car.isValid)
    car.registrationNumber = "WA 12345"
    #expect(car.isValid)
    car.mileageKm = -1
    #expect(!car.isValid)
    car.mileageKm = 85_000
    #expect(car.isValid)
    var laptop = MovableAsset(id: "pc", name: "Laptop", category: .computer, purchaseDate: "2025-01-01",
                              purchaseValueCents: 1_000_000, valuations: [])
    #expect(!laptop.isValid)
    laptop.serialNumber = "  "
    #expect(!laptop.isValid)
    laptop.serialNumber = "C02XYZ"
    #expect(laptop.isValid)
    laptop.mileageKm = 10
    #expect(!laptop.isValid)
    laptop.mileageKm = nil
    let monitor = MovableAsset(id: "m", name: "Monitor", category: .other, purchaseDate: "2025-01-01",
                               purchaseValueCents: 100_000, valuations: [])
    #expect(monitor.isValid)
    var document = emptyDocument()
    let added = document.upsertMovableAsset(car)
    #expect(added)
    let saved = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(saved.allMovableAssets[0].vin == "WVWZZZ1JZXW000001")
    #expect(saved.allMovableAssets[0].registrationNumber == "WA 12345")
    #expect(saved.allMovableAssets[0].mileageKm == 85_000)
}

@Test func movableNormalizationMileageParsingAndLegacyDocuments() throws {
    #expect(MovableAsset.parseMileage("85000") == 85_000)
    #expect(MovableAsset.parseMileage("85 000 km") == 85_000)
    #expect(MovableAsset.parseMileage("85\u{00A0}000") == 85_000)
    #expect(MovableAsset.parseMileage("85.000") == 85_000)
    #expect(MovableAsset.parseMileage("0") == 0)
    #expect(MovableAsset.parseMileage("abc") == nil)
    #expect(MovableAsset.parseMileage("-5") == nil)
    #expect(MovableAsset.parseMileage("") == nil)
    var document = emptyDocument()
    let added = document.upsertMovableAsset(MovableAsset(id: "car", name: " Auto ", category: .car,
        purchaseDate: "2022-05-10", purchaseValueCents: 8_000_000, valuations: [],
        serialNumber: "ignored", vin: " wvwzzz1jzxw000001 ", registrationNumber: " wa 123 ", mileageKm: 0))
    #expect(added)
    let car = document.allMovableAssets[0]
    #expect(car.name == "Auto" && car.vin == "WVWZZZ1JZXW000001" && car.registrationNumber == "WA 123")
    #expect(car.serialNumber == nil && car.mileageKm == 0)
    let blankVin = document.upsertMovableAsset(MovableAsset(id: "c2", name: "Auto 2", category: .car,
        purchaseDate: "2022-05-10", purchaseValueCents: 1, valuations: [], vin: "  ", registrationNumber: "WA 1"))
    let otherWithMileage = document.upsertMovableAsset(MovableAsset(id: "o", name: "Monitor", category: .other,
        purchaseDate: "2022-05-10", purchaseValueCents: 1, valuations: [], mileageKm: 5))
    #expect(!blankVin)
    #expect(otherWithMileage) // mileage is dropped for non-cars during normalization
    #expect(document.allMovableAssets.first(where: { $0.id == "o" })?.mileageKm == nil)
    let legacy = Data(#"{"months":[],"entries":[],"income":{},"reserve":{},"sourceTotals":{},"movableAssets":[{"id":"a","name":"Stare","category":"car","purchaseDate":"2020-01-01","purchaseValueCents":100,"valuations":[]}]}"#.utf8)
    let decoded = try JSONDecoder().decode(BudgetDocument.self, from: legacy)
    #expect(decoded.allMovableAssets[0].vin == nil && decoded.allMovableAssets[0].mileageKm == nil)
}

@Test func movableHistoryUsesLatestValuationNotAfterDateAndReportsChange() throws {
    var document = emptyDocument()
    let added = document.upsertMovableAsset(MovableAsset(id: "car", name: "Auto", category: .car,
        purchaseDate: "2022-05-10", purchaseValueCents: 8_000_000, valuations: [], vin: "WVWZZZ1JZXW000001", registrationNumber: "WA 12345"))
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
                     valuations: [MovableValuation(id: "v", date: "2025-06-01", amountCents: 5_000_001)], vin: "WVWZZZ1JZXW000001", registrationNumber: "WA 12345"),
        MovableAsset(id: "pc", name: "Laptop", category: .computer, purchaseDate: "2025-01-01",
                     purchaseValueCents: 1_000_000, valuations: [], serialNumber: "C02XYZ")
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
