import Foundation
import Testing
@testable import MyWallet

private func protectionPolicy(id: String = "p", start: String = "2026-03-15", end: String = "2027-03-14",
                              coverages: [InsuranceCoverage]? = nil, premium: Int? = 120_000,
                              frequency: PremiumFrequency = .annual,
                              firstPayment: String? = "2026-03") -> InsurancePolicy {
    InsurancePolicy(id: id, insuredPerson: "Osoba A", insurer: "Firma", policyNumber: "N-\(id)",
                    kind: "Majątkowe", deathBenefitCents: 0, beneficiaries: [], type: .protection,
                    monthlyPremiumCents: premium, premiumStartMonth: firstPayment,
                    coverages: coverages ?? [coverage(.civilLiability, "OC w życiu prywatnym", sum: 200_000_00)],
                    coverStartDate: start, coverEndDate: end, premiumFrequency: frequency)
}

private func coverage(_ area: ProtectionArea, _ name: String, sum: Int? = nil, asset: String? = nil,
                      vehicle: VehicleCoverageKind? = nil) -> InsuranceCoverage {
    InsuranceCoverage(id: UUID().uuidString, area: area, name: name, sumCents: sum,
                      assetID: asset, vehicleKind: vehicle)
}

private func emptyDocument() -> BudgetDocument {
    BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
}

private func property(_ id: String, _ address: String) -> RealEstateProperty {
    RealEstateProperty(id: id, address: address, areaHundredthsSquareMeters: 5_000,
                       purchasePriceCents: 1, valuations: [])
}

private func car(_ id: String, _ name: String) -> MovableAsset {
    MovableAsset(id: id, name: name, category: .car, purchaseDate: "2020-01-01",
                 purchaseValueCents: 1, valuations: [], vin: "VIN", registrationNumber: "WA1")
}

private func row(_ area: ProtectionArea, _ document: BudgetDocument,
                 on day: String = "2026-12-16") -> ProtectionAreaRow {
    ProtectionMap.rows(in: document, on: day).first { $0.area == area }!
}

// MARK: Premiums

@Test(arguments: [
    (PremiumFrequency.monthly, ["2026-03", "2026-04", "2026-05", "2026-06", "2026-07", "2026-08",
                                "2026-09", "2026-10", "2026-11", "2026-12", "2027-01", "2027-02"]),
    (.quarterly, ["2026-03", "2026-06", "2026-09", "2026-12"]),
    (.semiannual, ["2026-03", "2026-09"]),
    (.annual, ["2026-03"])
]) func premiumIsDueOnScheduleWithinTheCoverPeriod(frequency: PremiumFrequency, expected: [String]) {
    let policy = protectionPolicy(frequency: frequency)
    let months = (2025...2028).flatMap { year in (1...12).map { String(format: "%04d-%02d", year, $0) } }
    #expect(months.filter { policy.premiumCents(in: $0) != nil } == expected)
}

@Test func quarterlyPremiumCrossesTheYearBoundary() {
    let policy = protectionPolicy(start: "2026-11-01", end: "2027-10-31", frequency: .quarterly,
                                  firstPayment: "2026-11")
    #expect(policy.premiumCents(in: "2027-01") == nil)
    #expect(policy.premiumCents(in: "2027-02") == 120_000)
    #expect(policy.premiumCents(in: "2027-11") == nil)
}

private func dueMonths(_ policy: InsurancePolicy) -> [String] {
    (2025...2029).flatMap { year in (1...12).map { String(format: "%04d-%02d", year, $0) } }
        .filter { policy.premiumCents(in: $0) != nil }
}

/// The number of payments follows from the length of the term, wherever the first one falls.
@Test(arguments: [
    ("2027-01-01", "2027-12-31", PremiumFrequency.annual, "2026-12", ["2026-12"]),
    ("2026-03-15", "2027-03-14", .annual, "2026-02", ["2026-02"]),
    ("2026-03-15", "2027-03-14", .annual, "2027-03", ["2027-03"]),
    ("2026-03-15", "2027-03-14", .semiannual, "2026-02", ["2026-02", "2026-08"]),
    ("2026-03-15", "2027-03-14", .quarterly, "2026-02", ["2026-02", "2026-05", "2026-08", "2026-11"]),
    ("2026-03-15", "2027-03-14", .monthly, "2026-04",
     ["2026-04", "2026-05", "2026-06", "2026-07", "2026-08", "2026-09",
      "2026-10", "2026-11", "2026-12", "2027-01", "2027-02", "2027-03"]),
    ("2026-03-10", "2026-03-20", .annual, "2026-03", ["2026-03"]),
    // A few days over a whole number of months is not another payment.
    ("2026-03-15", "2027-03-15", .annual, "2026-03", ["2026-03"]),
    ("2027-01-01", "2027-07-03", .semiannual, "2027-01", ["2027-01"]),
    ("2028-03-01", "2030-03-01", .annual, "2028-03", ["2028-03", "2029-03"])
]) func paymentCountFollowsTheTermLength(start: String, end: String, frequency: PremiumFrequency,
                                         first: String, expected: [String]) {
    #expect(dueMonths(protectionPolicy(start: start, end: end, frequency: frequency, firstPayment: first)) == expected)
}

@Test(arguments: PremiumFrequency.allCases, ["2026-02", "2026-03", "2026-04"])
func renewalPaymentsNeverOverlapThePreviousTerm(frequency: PremiumFrequency, first: String) throws {
    let policy = protectionPolicy(frequency: frequency, firstPayment: first)
    let renewed = try #require(policy.renewed(id: "next"))
    #expect(Set(dueMonths(policy)).isDisjoint(with: dueMonths(renewed)))
}

@Test func annualPremiumEntersExpensesInFullAndCanBePaid() {
    var document = emptyDocument()
    document.months = ["2026-03", "2026-04"]
    let added = document.upsertInsurancePolicy(protectionPolicy())
    #expect(added)
    #expect(document.total(for: "Ubezpieczenia", in: "2026-03") == 120_000)
    #expect(document.total(in: "2026-04") == 0)
    let paid = document.markPaid(entryID: InsurancePolicy.premiumExpenseID(policyID: "p", month: "2026-03"),
                                 in: "2026-03")
    #expect(paid)
    #expect(document.unpaid(in: "2026-03") == 0)
}

@Test func lifePremiumStaysMonthly() {
    var policy = InsurancePolicy(id: "l", insuredPerson: "A", insurer: "U", policyNumber: "N", kind: "Życie",
                                 deathBenefitCents: 0, beneficiaries: [], type: .life, monthlyPremiumCents: 100)
    policy.premiumFrequency = .annual
    #expect(policy.premiumCents(in: "2026-04") == 100)
}

// MARK: Validation

@Test func protectionPolicyValidation() {
    #expect(protectionPolicy().isValid)
    #expect(protectionPolicy(premium: nil, firstPayment: nil).isValid)
    #expect(!protectionPolicy(firstPayment: nil).isValid)
    #expect(!protectionPolicy(coverages: []).isValid)
    #expect(!protectionPolicy(start: "2027-03-15").isValid)
    #expect(!protectionPolicy(end: "2027-02-31").isValid)
    #expect(!protectionPolicy(coverages: [coverage(.legal, "  ")]).isValid)
    #expect(!protectionPolicy(coverages: [coverage(.legal, "Ochrona", sum: -1)]).isValid)
}

// MARK: Map

@Test func emptyDocumentShowsSixAreasWithoutPolicies() {
    let rows = ProtectionMap.rows(in: emptyDocument(), on: "2026-12-16")
    #expect(rows.map(\.area) == [.realEstate, .vehicles, .lifeHealth, .incomeLoss, .civilLiability, .legal])
    #expect(rows.allSatisfy { $0.status == .none && $0.amountCents == nil })
    #expect(rows.allSatisfy { $0.subtitle == "Brak przypisanej polisy" })
}

@Test func existingLifeAndInvestmentPoliciesFillLifeAndHealth() {
    var document = emptyDocument()
    let life = InsurancePolicy(id: "l", insuredPerson: "A", insurer: "U", policyNumber: "1", kind: "Życie",
                               deathBenefitCents: 300_000_00, beneficiaries: [])
    var investment = life
    investment.id = "i"
    investment.type = .investment
    investment.deathBenefitCents = 200_000_00
    investment.investment = InsuranceInvestment(startDate: "2020-01-01", endDate: "2030-12-31",
                                                guaranteeBasis: .manual, years: [])
    document.insurancePolicies = [life, investment]
    let result = row(.lifeHealth, document)
    #expect(result.status == .active)
    #expect(result.amountCents == 500_000_00)
    #expect(result.subtitle == "2 aktywne polisy")
    #expect(row(.lifeHealth, document, on: "2031-01-01").amountCents == 300_000_00)
}

@Test func coverageCountsOnlyInsideItsDates() {
    var document = emptyDocument()
    document.insurancePolicies = [protectionPolicy()]
    #expect(row(.civilLiability, document, on: "2026-03-14").status == .none)
    #expect(row(.civilLiability, document, on: "2026-03-15").status == .active)
    #expect(row(.civilLiability, document, on: "2027-03-14").status == .active)
    #expect(row(.civilLiability, document, on: "2027-03-15").status == .none)
    #expect(row(.civilLiability, document).amountCents == 200_000_00)
    #expect(row(.civilLiability, document).subtitle == "OC w życiu prywatnym")
}

@Test func uninsuredPropertyMakesTheAreaPartialAndIsNamed() {
    var document = emptyDocument()
    document.realEstateProperties = [property("a", "Długa 1"), property("b", "Krótka 2")]
    document.insurancePolicies = [protectionPolicy(coverages: [coverage(.realEstate, "Mury", sum: 800_000_00, asset: "a")])]
    let result = row(.realEstate, document)
    #expect(result.status == .partial)
    #expect(result.amountCents == 800_000_00)
    #expect(result.subtitle == "Bez polisy: Krótka 2")
}

@Test func acceptingTheRiskOfOneAssetRemovesThePartialStatus() {
    var document = emptyDocument()
    document.realEstateProperties = [property("a", "Długa 1"), property("b", "Krótka 2")]
    document.insurancePolicies = [protectionPolicy(coverages: [coverage(.realEstate, "Mury", asset: "a")])]
    let accepted = document.setAcceptedRisk(area: .realEstate, assetID: "b", note: "Pokryję z oszczędności")
    #expect(accepted)
    #expect(row(.realEstate, document).status == .active)
    #expect(row(.realEstate, document).subtitle == "Mury · ryzyko akceptowane: Krótka 2")
    let cleared = document.setAcceptedRisk(area: .realEstate, assetID: "b", note: nil)
    #expect(cleared)
    #expect(row(.realEstate, document).status == .partial)
}

@Test func acceptedAreaWithoutPolicyIsNeutralAndPolicyWinsOverIt() {
    var document = emptyDocument()
    let accepted = document.setAcceptedRisk(area: .civilLiability, assetID: nil, note: "  Kapitał  ")
    #expect(accepted)
    #expect(row(.civilLiability, document).status == .accepted)
    #expect(row(.civilLiability, document).subtitle == "Kapitał")
    document.insurancePolicies = [protectionPolicy()]
    #expect(row(.civilLiability, document).status == .active)
}

@Test func acceptingEveryUninsuredAssetAcceptsTheArea() {
    var document = emptyDocument()
    document.movableAssets = [car("c", "Octavia")]
    _ = document.setAcceptedRisk(area: .vehicles, assetID: "c", note: "")
    #expect(row(.vehicles, document).status == .accepted)
}

@Test func areaAcceptanceCoversRemainingAssets() {
    var document = emptyDocument()
    document.realEstateProperties = [property("a", "Długa 1"), property("b", "Krótka 2")]
    document.insurancePolicies = [protectionPolicy(coverages: [coverage(.realEstate, "Mury", asset: "a")])]
    _ = document.setAcceptedRisk(area: .realEstate, assetID: nil, note: "")
    #expect(row(.realEstate, document).status == .active)
    #expect(row(.realEstate, document).subtitle == "Mury · ryzyko akceptowane: Krótka 2")
}

@Test func vehicleAmountIsTheCascoSumOnly() {
    var document = emptyDocument()
    document.movableAssets = [car("c", "Octavia")]
    document.insurancePolicies = [protectionPolicy(coverages: [
        coverage(.vehicles, "OC", sum: 29_000_000_00, asset: "c", vehicle: .liability),
        coverage(.vehicles, "AC", sum: 100_000_00, asset: "c", vehicle: .casco)
    ])]
    let result = row(.vehicles, document)
    #expect(result.status == .active)
    #expect(result.amountCents == 100_000_00)
    #expect(result.amountIsCasco)
    #expect(result.subtitle == "OC + AC")
}

@Test func coverageOfADeletedAssetDoesNotHideAnUninsuredOne() {
    var document = emptyDocument()
    document.realEstateProperties = [property("b", "Krótka 2")]
    document.insurancePolicies = [protectionPolicy(coverages: [coverage(.realEstate, "Mury", asset: "gone")])]
    #expect(row(.realEstate, document).status == .partial)
}

// MARK: Renewal

@Test func renewalStartsTheDayAfterAndShiftsTheFirstPayment() throws {
    var policy = protectionPolicy()
    policy.paidPremiumMonths = ["2026-03"]
    let renewed = try #require(policy.renewed(id: "next"))
    #expect(renewed.id == "next")
    #expect(renewed.coverStartDate == "2027-03-15")
    #expect(renewed.coverEndDate == "2028-03-14")
    #expect(renewed.premiumStartMonth == "2027-03")
    #expect(renewed.paidPremiumMonths == nil)
    #expect(renewed.coverages?.map(\.name) == policy.coverages?.map(\.name))
    #expect(renewed.isValid)
}

@Test func renewalOfAShorterPolicyKeepsItsLengthInDays() throws {
    let renewed = try #require(protectionPolicy(start: "2026-03-10", end: "2026-03-20").renewed(id: "n"))
    #expect(renewed.coverStartDate == "2026-03-21")
    #expect(renewed.coverEndDate == "2026-03-31")
}

@Test(arguments: [
    ("2026-07-01", "2026-12-31", "2027-01-01", "2027-06-30"),
    ("2026-03-01", "2028-02-29", "2028-03-01", "2030-02-28"),
    ("2026-03-15", "2027-03-15", "2027-03-16", "2028-03-16")
]) func renewalKeepsWholeCalendarMonths(start: String, end: String, newStart: String, newEnd: String) throws {
    let renewed = try #require(protectionPolicy(start: start, end: end).renewed(id: "n"))
    #expect(renewed.coverStartDate == newStart)
    #expect(renewed.coverEndDate == newEnd)
}

@Test func renewalOfASameDateTermDoesNotShareAPaymentMonth() throws {
    let policy = protectionPolicy(end: "2027-03-15")
    let renewed = try #require(policy.renewed(id: "next"))
    #expect(Set(dueMonths(policy)).isDisjoint(with: dueMonths(renewed)))
}

@Test func lifePolicyCannotBeRenewed() {
    let life = InsurancePolicy(id: "l", insuredPerson: "A", insurer: "U", policyNumber: "1", kind: "Życie",
                               deathBenefitCents: 0, beneficiaries: [])
    #expect(life.renewed(id: "n") == nil)
}

// MARK: Persistence

@Test @MainActor func protectionDataRoundTripsThroughTheBudgetFile() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = BudgetStore(fileURL: url)
    let policy = protectionPolicy()
    #expect(store.upsertInsurancePolicy(policy))
    store.setAcceptedRisk(area: .legal, assetID: nil, note: "Kapitał")
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.allInsurancePolicies == [policy])
    #expect(reloaded.document.acceptedRisks == [AcceptedRisk(area: .legal, assetID: nil, note: "Kapitał")])
}

@Test func budgetWrittenBeforeThisFeatureStillDecodes() throws {
    let json = #"{"months":[],"entries":[],"income":{},"reserve":{},"sourceTotals":{},"insurancePolicies":[{"id":"x","insuredPerson":"A","insurer":"U","policyNumber":"1","kind":"Życie","deathBenefitCents":0,"beneficiaries":[]}]}"#
    let document = try JSONDecoder().decode(BudgetDocument.self, from: Data(json.utf8))
    #expect(document.acceptedRisks == nil)
    #expect(row(.lifeHealth, document).status == .active)
}
