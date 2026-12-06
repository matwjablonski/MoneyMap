import Foundation
import Testing
@testable import MyWallet

private func propertyDate(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: "\(text)T12:00:00Z")!
}

@Test func propertyHistoryKeepsEveryValueAndUsesLatestKnownOnDate() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let property = RealEstateProperty(id: "home", address: "Przykładowa 1", areaHundredthsSquareMeters: 7_500,
                                      purchasePriceCents: 32_500_000, valuations: [])
    let added = document.upsertRealEstateProperty(property)
    let first = document.upsertPropertyValuation(PropertyValuation(id: "v1", period: "2025", amountCents: 75_000_000),
                                                 propertyID: "home")
    let second = document.upsertPropertyValuation(PropertyValuation(id: "v2", period: "2026-03-01", amountCents: 80_000_000),
                                                  propertyID: "home")
    let future = document.upsertPropertyValuation(PropertyValuation(id: "v3", period: "2027", amountCents: 90_000_000),
                                                  propertyID: "home")
    #expect(added && first && second && future)
    let saved = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(saved.allRealEstateProperties[0].valuations.count == 3)
    #expect(saved.allRealEstateProperties[0].purchasePricePerSquareMeterCents == 433_333)
    #expect(saved.allRealEstateProperties[0].latestValuation(on: propertyDate("2025-12-01"))?.amountCents == 75_000_000)
    #expect(saved.allRealEstateProperties[0].latestValuation(on: propertyDate("2026-06-01"))?.amountCents == 80_000_000)
    #expect(saved.allRealEstateProperties[0].latestValuation(on: propertyDate("2027-06-01"))?.amountCents == 90_000_000)
    let duplicate = document.upsertPropertyValuation(PropertyValuation(id: "v4", period: "2026-03-01", amountCents: 1),
                                                     propertyID: "home")
    #expect(!duplicate)
    let updated = document.upsertPropertyValuation(PropertyValuation(id: "v2", period: "2026-03-01",
                                                                      amountCents: 81_000_000), propertyID: "home")
    #expect(updated)
    #expect(document.allRealEstateProperties[0].valuations.count == 3)
    #expect(document.allRealEstateProperties[0].latestValuation(on: propertyDate("2026-06-01"))?.amountCents == 81_000_000)
}

@Test func propertyValueReconcilesOverviewAndFamilyOwnership() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.realEstateProperties = [
        RealEstateProperty(id: "first", address: "Przykładowa 1", areaHundredthsSquareMeters: 5_000,
                           purchasePriceCents: 10_000_000,
                           valuations: [PropertyValuation(id: "value", period: "2025", amountCents: 20_000_001)]),
        RealEstateProperty(id: "second", address: "Przykładowa 2", areaHundredthsSquareMeters: 6_000,
                           purchasePriceCents: 10_000_000, valuations: [])
    ]
    _ = document.upsertFamilyMember(FamilyMember(id: "anna", name: "Anna"))
    _ = document.upsertFamilyMember(FamilyMember(id: "jan", name: "Jan"))
    let assigned = document.setOwnership([OwnershipShare(memberID: "anna", basisPoints: 5_000),
                                          OwnershipShare(memberID: "jan", basisPoints: 5_000)],
                                         for: "property:first")
    #expect(assigned)
    let overview = OverviewFinanceSnapshot(document: document, asOf: propertyDate("2026-06-01"))
    let family = FamilyBalanceSnapshot(document: document, asOf: propertyDate("2026-06-01"))
    #expect(overview.assets.first(where: { $0.id == "real-estate" })?.valueCents == 20_000_001)
    #expect(overview.propertiesWithoutValuation == ["Przykładowa 2"])
    #expect(family.members.reduce(0) { $0 + $1.assetsCents } == 20_000_001)
    #expect(family.unassignedAssetsCents == 0)
    let removed = document.removeRealEstateProperty(id: "first")
    #expect(removed)
    document.pruneOwnershipAssignments()
    #expect(document.ownership(for: "property:first").isEmpty)
}

@Test func propertyPeriodsRejectInvalidDates() {
    #expect(PropertyPeriod.isValid("2025"))
    #expect(PropertyPeriod.isValid("2024-02-29"))
    #expect(!PropertyPeriod.isValid("2025-02-29"))
    #expect(!PropertyPeriod.isValid("2025-13-01"))
    #expect(!PropertyPeriod.isValid("2025-1-01"))
}
