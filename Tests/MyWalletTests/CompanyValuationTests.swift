import Foundation
import Testing
@testable import MyWallet

private let day = "2024-12-01"
private let shares = [OwnershipShare(memberID: "a", basisPoints: 8_500),
                      OwnershipShare(memberID: "b", basisPoints: 200)]

private func companyFile() throws -> (MoneyMapFile, String) {
    var personal = MoneyMapFile.emptyDocument(month: "2024-12")
    personal.familyMembers = [FamilyMember(id: "a", name: "Osoba A"), FamilyMember(id: "b", name: "Osoba B")]
    var file = MoneyMapFile(personal: personal)
    let id = file.addContext(name: "Spółka", kind: .limitedCompany, month: "2024-12", companyShares: shares)
    return (file, try #require(id))
}

@Test func familyCompanyValuationAffectsBothViewsOnlyInThePersonalContext() throws {
    var (file, id) = try companyFile()
    let valuation = CompanyValuation(amountCents: 20_000_000, day: day, method: .assetBased)
    let saved = file.setCompanyValuation(valuation, contextID: id)
    #expect(saved)
    file[document: id]?.cashPositions = [
        CashPosition(id: "cash", currency: .pln, location: "Bank", purchases: [
            CashPurchase(id: "p", date: day, amountCents: 30_000_000,
                         purchaseRateTenThousandthsPLN: 10_000, costPLNCents: 30_000_000)
        ])
    ]
    file[document: id]?.householdLiabilities = [
        HouseholdLiability(id: "debt", name: "Zobowiązanie", openingBalanceCents: 10_000_000, installments: [])
    ]

    let holdings = file.familyCompanyHoldings(contextID: FinanceContext.personalID)
    let holding = try #require(holdings.first)
    #expect(holding.valuation == valuation)
    #expect(holding.familyValueCents == 17_400_000)
    let family = FamilyBalanceSnapshot(document: file.personal, companyHoldings: holdings)
    let overview = OverviewFinanceSnapshot(document: file.personal, companyHoldings: holdings)
    #expect(family.members.map(\.assetsCents) == [17_000_000, 400_000])
    #expect(family.unassignedAssetsCents == 0)
    #expect(family.netTotalCents == 17_400_000)
    #expect(overview.assetTotalCents == family.assetTotalCents)
    #expect(overview.liabilityTotalCents == 0)

    let company = try #require(file[document: id])
    let businessHoldings = file.familyCompanyHoldings(contextID: id)
    #expect(businessHoldings.isEmpty)
    let estimate = CompanyAssetEstimate(document: company)
    #expect(estimate.assetsCents == 30_000_000)
    #expect(estimate.liabilitiesCents == 10_000_000)
    #expect(estimate.netAssetsCents == 20_000_000)
    #expect(estimate.canUse)

    file[document: id]?.cashPositions = []
    let changed = CompanyAssetEstimate(document: try #require(file[document: id]))
    #expect(changed.netAssetsCents == -10_000_000)
    #expect(!changed.canUse)
    #expect(file.familyCompanyHoldings(contextID: FinanceContext.personalID).first?.valuation == valuation)
}

@Test func companyEstimateFlagsUnpricedAssetsAndAnEmptyDocument() {
    var document = MoneyMapFile.emptyDocument(month: "2024-12")
    #expect(!CompanyAssetEstimate(document: document).canUse)
    document.cashPositions = [
        CashPosition(id: "cash", currency: .eur, location: "Bank", purchases: [
            CashPurchase(id: "p", date: day, amountCents: 100,
                         purchaseRateTenThousandthsPLN: 40_000, costPLNCents: 400)
        ])
    ]
    let estimate = CompanyAssetEstimate(document: document)
    #expect(estimate.assetsCents == 0)
    #expect(estimate.missing == ["Gotówka EUR · Bank"])
    #expect(!estimate.canUse)
}

@Test func companyValuationCentRoundingIsStableAndDistinguishesZeroFromMissing() throws {
    var (file, id) = try companyFile()
    let older = try MoneyMapFile.decode(from: JSONEncoder().encode(file)).file
    #expect(older.formatVersion == 3)
    #expect(older.familyCompanyHoldings(contextID: FinanceContext.personalID).first?.familyValueCents == nil)

    let cents = CompanyValuation(amountCents: 27, day: day, method: .income)
    let stored = file.setCompanyValuation(cents, contextID: id)
    #expect(stored)
    let holding = try #require(file.familyCompanyHoldings(contextID: FinanceContext.personalID).first)
    #expect(holding.familyValueCents == 23)
    #expect(holding.amountsByMember == ["a": 23, "b": 0])
    let smallerDay = try #require(SavingsDates.date("2024-11-30"))
    #expect(file.familyCompanyHoldings(contextID: FinanceContext.personalID, asOf: smallerDay)
        .first?.familyValueCents == nil)

    let zero = CompanyValuation(amountCents: 0, day: day, method: .other)
    let storedZero = file.setCompanyValuation(zero, contextID: id)
    #expect(storedZero)
    let reopened = try MoneyMapFile.decode(from: JSONEncoder().encode(file)).file
    #expect(reopened.formatVersion == 4)
    #expect(reopened.familyCompanyHoldings(contextID: FinanceContext.personalID).first?.familyValueCents == 0)

    let removed = file.setCompanyValuation(nil, contextID: id)
    #expect(removed)
    #expect(file.familyCompanyHoldings(contextID: FinanceContext.personalID).first?.familyValueCents == nil)
    #expect(file.context(id: id)?.companyShares == shares)
}

@Test @MainActor func companyValuationCannotOverflowPersonalAssetTotals() throws {
    var (file, id) = try companyFile()
    let owner = [OwnershipShare(memberID: "a", basisPoints: 10_000)]
    let assigned = file.setCompanyShares(owner, contextID: id)
    #expect(assigned)
    file.personal.cashPositions = [
        CashPosition(id: "cash", currency: .pln, location: "Bank", purchases: [
            CashPurchase(id: "p", date: day, amountCents: 1,
                         purchaseRateTenThousandthsPLN: 10_000, costPLNCents: 1)
        ])
    ]
    let valuation = CompanyValuation(amountCents: Int.max, day: day, method: .other)

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("budget.json")
    try JSONEncoder().encode(file).write(to: url)
    let store = BudgetStore(fileURL: url, preferences: UserDefaults(suiteName: UUID().uuidString)!)
    #expect(!store.setCompanyOwnership(owner, valuation: valuation, contextID: id))
    #expect(store.file.context(id: id)?.companyValuation == nil)

    let storedEarlier = file.setCompanyValuation(valuation, contextID: id)
    #expect(storedEarlier)
    try JSONEncoder().encode(file).write(to: url)
    let reopened = BudgetStore(fileURL: url, preferences: UserDefaults(suiteName: UUID().uuidString)!)
    let holdings = reopened.familyCompanyHoldings
    #expect(holdings.first?.exceedsAssetTotalLimit == true)
    #expect(OverviewFinanceSnapshot(document: reopened.document, companyHoldings: holdings).assetTotalCents == 1)
    #expect(FamilyBalanceSnapshot(document: reopened.document, companyHoldings: holdings).assetTotalCents == 1)
}
