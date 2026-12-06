import Foundation
import Testing
@testable import MyWallet

@Test func familyAllocationReconcilesAssetsLiabilitiesAndOddCents() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let purchase = MetalPurchase(id: "purchase", date: "2026-01-01",
                                 quantityTenThousandthGrams: 311_035,
                                 pricePerGramCents: 500, amountCents: 15_552)
    document.gold = MetalPortfolio(purchases: [purchase], holdings: [], pricePerOunceCents: 100_001)
    document.loans = [Loan(id: "loan", name: "Kredyt", originalPrincipal: 10_001,
                           openingBalance: 10_001, balanceDate: "2026-01-01",
                           annualRateBasisPoints: nil, monthlyInstallment: 0,
                           linkedExpenseID: nil, payments: [])]
    let addedAnna = document.upsertFamilyMember(FamilyMember(id: "a", name: "Anna"))
    let addedJan = document.upsertFamilyMember(FamilyMember(id: "b", name: "Jan"))
    let assignedGold = document.setOwnership([OwnershipShare(memberID: "a", basisPoints: 5_000),
                                              OwnershipShare(memberID: "b", basisPoints: 5_000)], for: "gold")
    let assignedLoan = document.setOwnership([OwnershipShare(memberID: "a", basisPoints: 7_000),
                                              OwnershipShare(memberID: "b", basisPoints: 3_000)], for: "loan:loan")
    #expect(addedAnna && addedJan && assignedGold && assignedLoan)
    let snapshot = FamilyBalanceSnapshot(document: document)
    #expect(snapshot.members.reduce(0) { $0 + $1.assetsCents } == OverviewFinanceSnapshot(document: document).assetTotalCents)
    #expect(snapshot.members.reduce(0) { $0 + $1.liabilitiesCents } == 10_001)
    #expect(snapshot.members.reduce(0) { $0 + $1.netCents } == snapshot.members.reduce(0) { $0 + $1.assetsCents } - 10_001)
    #expect(snapshot.unassignedAssetsCents == 0)
    #expect(snapshot.unassignedLiabilitiesCents == 0)
    #expect(snapshot.assetTotalCents == OverviewFinanceSnapshot(document: document).assetTotalCents)
    #expect(snapshot.liabilityTotalCents == OverviewFinanceSnapshot(document: document).liabilityTotalCents)
    #expect(snapshot.netTotalCents == snapshot.assetTotalCents - snapshot.liabilityTotalCents)
}

@Test func familyRejectsIncompleteOwnershipAndProtectsAssignedMember() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.loans = [Loan(id: "loan", name: "Kredyt", originalPrincipal: 100,
                           openingBalance: 100, balanceDate: "2026-01-01",
                           annualRateBasisPoints: nil, monthlyInstallment: 0,
                           linkedExpenseID: nil, payments: [])]
    let added = document.upsertFamilyMember(FamilyMember(id: "a", name: "Anna"))
    let rejected = document.setOwnership([OwnershipShare(memberID: "a", basisPoints: 9_999)], for: "loan:loan")
    let assigned = document.setOwnership([OwnershipShare(memberID: "a", basisPoints: 10_000)], for: "loan:loan")
    let blockedRemoval = document.removeFamilyMember(id: "a")
    let cleared = document.setOwnership([], for: "loan:loan")
    let removed = document.removeFamilyMember(id: "a")
    #expect(added && !rejected && assigned && !blockedRemoval && cleared && removed)
}

@Test func legacyBudgetDecodesWithoutFamilyFields() throws {
    let json = Data(#"{"months":[],"entries":[],"income":{},"reserve":{},"sourceTotals":{}}"#.utf8)
    let document = try JSONDecoder().decode(BudgetDocument.self, from: json)
    #expect(document.allFamilyMembers.isEmpty)
    #expect(FamilyBalanceSnapshot(document: document).members.isEmpty)
}

@Test func familyMembersAndSharesSurviveBudgetRoundTrip() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.loans = [Loan(id: "loan", name: "Kredyt", originalPrincipal: 1_000,
                           openingBalance: 1_000, balanceDate: "2026-01-01",
                           annualRateBasisPoints: nil, monthlyInstallment: 0,
                           linkedExpenseID: nil, payments: [])]
    let added = document.upsertFamilyMember(FamilyMember(id: "a", name: "Anna"))
    let assigned = document.setOwnership([OwnershipShare(memberID: "a", basisPoints: 10_000)], for: "loan:loan")
    #expect(added && assigned)
    let restored = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(restored.allFamilyMembers == [FamilyMember(id: "a", name: "Anna")])
    #expect(restored.ownership(for: "loan:loan") == [OwnershipShare(memberID: "a", basisPoints: 10_000)])
    #expect(FamilyBalanceSnapshot(document: restored).members[0].liabilitiesCents == 1_000)
}

@Test func stockOwnershipUsesOnePortfolioAcrossAllAccounts() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let buy = StockTrade(id: "buy", date: "2026-01-01", kind: .buy,
                         quantityHundredMillionthShares: 100_000_000, amountCents: 1_000)
    document.stockPositions = [
        StockPosition(id: "ike-stock", symbol: "AAA", name: "AAA", account: .ike,
                      trades: [buy], pricePerShareTenThousandthPLN: 100_000),
        StockPosition(id: "brokerage-stock", symbol: "BBB", name: "BBB", account: .brokerage,
                      trades: [buy], pricePerShareTenThousandthPLN: 200_000)
    ]
    let addedAnna = document.upsertFamilyMember(FamilyMember(id: "anna", name: "Anna"))
    let addedJan = document.upsertFamilyMember(FamilyMember(id: "jan", name: "Jan"))
    let assigned = document.setOwnership([OwnershipShare(memberID: "anna", basisPoints: 6_000),
                                          OwnershipShare(memberID: "jan", basisPoints: 4_000)], for: "stocks")
    #expect(addedAnna && addedJan && assigned)
    let snapshot = FamilyBalanceSnapshot(document: document)
    #expect(snapshot.items.filter { $0.id == "stocks" }.count == 1)
    #expect(snapshot.items.filter { $0.id.hasPrefix("stock:") }.isEmpty)
    #expect(snapshot.members.reduce(0) { $0 + $1.assetsCents } == OverviewFinanceSnapshot(document: document).assetTotalCents)
    #expect(snapshot.unassignedAssetsCents == 0)
}

@Test func oldPerPositionOwnershipRemainsEffectiveUntilPortfolioIsAssigned() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let buy = StockTrade(id: "buy", date: "2026-01-01", kind: .buy,
                         quantityHundredMillionthShares: 100_000_000, amountCents: 1_000)
    document.stockPositions = [
        StockPosition(id: "first", symbol: "AAA", name: "AAA", account: .ike,
                      trades: [buy], pricePerShareTenThousandthPLN: 100_000),
        StockPosition(id: "second", symbol: "BBB", name: "BBB", account: .ikze,
                      trades: [buy], pricePerShareTenThousandthPLN: 200_000)
    ]
    _ = document.upsertFamilyMember(FamilyMember(id: "anna", name: "Anna"))
    document.ownershipAssignments = [OwnershipAssignment(id: "stock:first",
        shares: [OwnershipShare(memberID: "anna", basisPoints: 10_000)])]
    let before = FamilyBalanceSnapshot(document: document)
    #expect(before.members[0].assetsCents == 1_000)
    #expect(before.unassignedAssetsCents == 2_000)
    document.pruneOwnershipAssignments()
    #expect(document.ownership(for: "stock:first").count == 1)
    let assigned = document.setOwnership([OwnershipShare(memberID: "anna", basisPoints: 10_000)], for: "stocks")
    #expect(assigned)
    #expect(document.ownership(for: "stock:first").isEmpty)
    let after = FamilyBalanceSnapshot(document: document)
    #expect(after.members[0].assetsCents == 3_000)
    #expect(after.unassignedAssetsCents == 0)
}

@Test func wholeFamilyIncludesUnassignedAssetsAndDebts() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.realEstateProperties = [RealEstateProperty(id: "home", address: "Przykładowa 1",
        areaHundredthsSquareMeters: 5_000, purchasePriceCents: 20_000,
        valuations: [PropertyValuation(id: "value", period: "2025", amountCents: 30_001)])]
    document.loans = [Loan(id: "loan", name: "Kredyt", originalPrincipal: 10_001,
                           openingBalance: 10_001, balanceDate: "2026-01-01",
                           annualRateBasisPoints: nil, monthlyInstallment: 0,
                           linkedExpenseID: nil, payments: [])]
    _ = document.upsertFamilyMember(FamilyMember(id: "anna", name: "Anna"))
    let assigned = document.setOwnership([OwnershipShare(memberID: "anna", basisPoints: 10_000)],
                                         for: "property:home")
    #expect(assigned)
    let snapshot = FamilyBalanceSnapshot(document: document)
    let overview = OverviewFinanceSnapshot(document: document)
    #expect(snapshot.members[0].assetsCents == 30_001)
    #expect(snapshot.members[0].liabilitiesCents == 0)
    #expect(snapshot.unassignedAssetsCents == 0)
    #expect(snapshot.unassignedLiabilitiesCents == 10_001)
    #expect(snapshot.assetTotalCents == overview.assetTotalCents)
    #expect(snapshot.liabilityTotalCents == overview.liabilityTotalCents)
    #expect(snapshot.netTotalCents == 20_000)
    #expect(snapshot.members.reduce(snapshot.unassignedNetCents) { $0 + $1.netCents } == snapshot.netTotalCents)
}
