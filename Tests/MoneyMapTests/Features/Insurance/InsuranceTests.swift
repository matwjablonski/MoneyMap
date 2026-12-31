import Foundation
import Testing
@testable import MoneyMap

@Test func insurancePoliciesValidateBeneficiariesAndStayIndependent() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    var policy = InsurancePolicy(id: "policy-1", insuredPerson: "Piotr Nowak",
                                 insurer: "Ubezpieczyciel", policyNumber: "ABC-1",
                                 kind: "Życie", deathBenefitCents: 500_000_00,
                                 beneficiaries: [
                                    InsuranceBeneficiary(id: "a", fullName: "Anna Kowalska", shareBasisPoints: 6_666),
                                    InsuranceBeneficiary(id: "b", fullName: "Jan Kowalski", shareBasisPoints: 3_334)
                                 ])
    let added = document.upsertInsurancePolicy(policy)
    #expect(added)
    #expect(document.allInsurancePolicies.count == 1)

    policy.insuredPerson = ""
    let missingInsured = document.upsertInsurancePolicy(policy)
    #expect(!missingInsured)
    policy.insuredPerson = "Piotr Nowak"

    policy.beneficiaries[1].shareBasisPoints = 3_333
    let rejected = document.upsertInsurancePolicy(policy)
    #expect(!rejected)
    #expect(document.allInsurancePolicies[0].beneficiaries[1].shareBasisPoints == 3_334)

    policy.beneficiaries[1].shareBasisPoints = 3_334
    policy.policyNumber = "ABC-2"
    let updated = document.upsertInsurancePolicy(policy)
    #expect(updated)
    #expect(document.allInsurancePolicies.count == 1)
    #expect(document.allInsurancePolicies[0].policyNumber == "ABC-2")
    let removed = document.removeInsurancePolicy(id: policy.id)
    #expect(removed)
    #expect(document.allInsurancePolicies.isEmpty)
}

@Test @MainActor func insurancePoliciesPersistAlongsideExistingBudget() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = BudgetStore(fileURL: url)
    let existingMonthCount = store.document.months.count
    let policy = InsurancePolicy(id: "policy-1", insuredPerson: "Piotr Nowak",
                                 insurer: "Ubezpieczyciel", policyNumber: "ABC-1",
                                 kind: "Życie", deathBenefitCents: 250_000_00, beneficiaries: [])
    #expect(store.upsertInsurancePolicy(policy))
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.allInsurancePolicies == [policy])
    #expect(reloaded.document.months.count == existingMonthCount)
}

@Test func existingInsuranceKindsInferOneOfTwoTypes() {
    let life = InsurancePolicy(id: "life", insuredPerson: "Osoba A", insurer: "Firma",
        policyNumber: "L", kind: "Na życie", deathBenefitCents: 0, beneficiaries: [])
    var saving = life
    saving.kind = "Emerytura z oszczędzaniem"
    #expect(life.effectiveType == .life)
    #expect(saving.effectiveType == .investment)
    #expect(life.displayedKind == nil)
    #expect(saving.displayedKind == "Emerytura z oszczędzaniem")
    saving.type = .life
    #expect(saving.displayedKind == nil)
    #expect(saving.kind == "Emerytura z oszczędzaniem")
    saving.kind = "Inwestycyjne"
    #expect(saving.displayedKind == nil)
}

@Test func scheduleYearsKnowTheirPeriodAndWhetherTheyArePast() throws {
    let investment = InsuranceInvestment(startDate: "2024-03-01", endDate: "2029-02-28",
                                         guaranteeBasis: .policyValue, years: [])
    let april2026 = try #require(InsuranceInvestment.date("2026-04-15"))
    #expect(investment.yearPeriod(1)?.start == "2024-03-01" && investment.yearPeriod(1)?.end == "2025-02-28")
    #expect(investment.yearPeriod(3)?.start == "2026-03-01" && investment.yearPeriod(3)?.end == "2027-02-28")
    #expect(investment.yearPeriod(0) == nil)
    // Year 3 is the running one; 1 and 2 are past; 4 and 5 are still ahead.
    #expect(investment.isPastYear(1, on: april2026) && investment.isPastYear(2, on: april2026))
    #expect(!investment.isPastYear(3, on: april2026) && !investment.isPastYear(4, on: april2026))
    // Before the start nothing is past; after the end everything is.
    #expect(!investment.isPastYear(1, on: try #require(InsuranceInvestment.date("2023-12-01"))))
    let later = try #require(InsuranceInvestment.date("2030-01-01"))
    #expect(investment.hasEnded(on: later) && investment.isPastYear(5, on: later))
}

@Test func lifePolicyPremiumAppearsInBudgetWithinItsPeriodAndCanBePaid() {
    var document = BudgetDocument(months: ["2026-01", "2026-02", "2026-03"], entries: [], income: [:],
                                  reserve: [:], sourceTotals: [:])
    let policy = InsurancePolicy(id: "p1", insuredPerson: "A", insurer: "Ubez", policyNumber: "N1",
                                 kind: "Życie", deathBenefitCents: 0, beneficiaries: [], type: .life,
                                 monthlyPremiumCents: 12_000, premiumStartMonth: "2026-02")
    let added = document.upsertInsurancePolicy(policy)
    #expect(added)
    #expect(document.total(in: "2026-01") == 0)
    #expect(document.total(in: "2026-02") == 12_000)
    #expect(document.total(for: "Ubezpieczenia", in: "2026-03") == 12_000)
    #expect(document.categories.contains("Ubezpieczenia"))
    #expect(document.unpaid(in: "2026-02") == 12_000)

    let id = InsurancePolicy.premiumExpenseID(policyID: "p1", month: "2026-02")
    let paid = document.markPaid(entryID: id, in: "2026-02")
    #expect(paid)
    #expect(document.unpaid(in: "2026-02") == 0)
    #expect(document.unpaid(in: "2026-03") == 12_000)
    let paidAgain = document.markPaid(entryID: id, in: "2026-02")
    #expect(!paidAgain)
}

@Test func investmentPolicyPremiumFollowsYearTableAndTerm() {
    var document = BudgetDocument(months: ["2026-01", "2026-12", "2027-01", "2031-01"], entries: [],
                                  income: [:], reserve: [:], sourceTotals: [:])
    let terms = [
        InsuranceYearTerms(year: 1, baseSurrenderCents: 0, monthlyIncreaseCents: 0, bonusShareBasisPoints: 0,
                           monthlyContributionCents: 50_000),
        InsuranceYearTerms(year: 2, baseSurrenderCents: 0, monthlyIncreaseCents: 0, bonusShareBasisPoints: 0,
                           monthlyContributionCents: 60_000)
    ]
    let investment = InsuranceInvestment(startDate: "2026-01-01", endDate: "2027-12-31",
                                         guaranteeBasis: .manual, years: terms)
    let policy = InsurancePolicy(id: "p2", insuredPerson: "A", insurer: "Ubez", policyNumber: "N2",
                                 kind: "Inwestycyjna", deathBenefitCents: 0, beneficiaries: [],
                                 type: .investment, investment: investment)
    let added = document.upsertInsurancePolicy(policy)
    #expect(added)
    #expect(document.total(in: "2026-01") == 50_000)
    #expect(document.total(in: "2026-12") == 50_000)
    #expect(document.total(in: "2027-01") == 60_000)
    #expect(document.total(in: "2031-01") == 0)
}

@Test func invalidPremiumPeriodRejectsPolicy() {
    var policy = InsurancePolicy(id: "p3", insuredPerson: "A", insurer: "U", policyNumber: "N3",
                                 kind: "Życie", deathBenefitCents: 0, beneficiaries: [], type: .life,
                                 monthlyPremiumCents: 100, premiumStartMonth: "2026-05", premiumEndMonth: "2026-03")
    #expect(!policy.isValid)
    policy.premiumEndMonth = "2026-13"
    #expect(!policy.isValid)
    policy.premiumEndMonth = "2026-05"
    #expect(policy.isValid)
}

@Test func paidPremiumCanBeUndoneAndOldPolicyJSONStillDecodes() throws {
    var document = BudgetDocument(months: ["2026-01"], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let added = document.upsertInsurancePolicy(InsurancePolicy(
        id: "p1", insuredPerson: "A", insurer: "U", policyNumber: "N", kind: "Życie", deathBenefitCents: 0,
        beneficiaries: [], type: .life, monthlyPremiumCents: 5_000))
    #expect(added)
    let id = InsurancePolicy.premiumExpenseID(policyID: "p1", month: "2026-01")
    let paid = document.markPaid(entryID: id, in: "2026-01")
    #expect(paid)
    let unmarked = document.unmarkPlannedInsurancePremiumPaid(entryID: id, in: "2026-01")
    #expect(unmarked)
    #expect(document.unpaid(in: "2026-01") == 5_000)
    let unmarkedAgain = document.unmarkPlannedInsurancePremiumPaid(entryID: id, in: "2026-01")
    #expect(!unmarkedAgain)

    let legacy = #"{"id":"x","insuredPerson":"A","insurer":"U","policyNumber":"1","kind":"Życie","deathBenefitCents":0,"beneficiaries":[]}"#
    let decoded = try JSONDecoder().decode(InsurancePolicy.self, from: Data(legacy.utf8))
    #expect(decoded.monthlyPremiumCents == nil && decoded.paidPremiumMonths == nil)
}

@Test func investmentPolicyIgnoresStaleLifePremium() {
    let policy = InsurancePolicy(id: "p", insuredPerson: "A", insurer: "U", policyNumber: "N", kind: "Inw",
                                 deathBenefitCents: 0, beneficiaries: [], type: .investment,
                                 monthlyPremiumCents: 9_900)
    #expect(policy.premiumCents(in: "2026-01") == nil)
    #expect(!policy.hasPremium)
}

@Test func terminationBenefitAddsLastKnownNonGuaranteedProfitWithoutAccumulating() {
    func terms(_ year: Int, profit: Int?) -> InsuranceYearTerms {
        InsuranceYearTerms(year: year, baseSurrenderCents: 1_000_000, monthlyIncreaseCents: 0,
                           bonusShareBasisPoints: 0, nonGuaranteedProfitCents: profit)
    }
    let years = [terms(4, profit: 0), terms(2, profit: 150_000), terms(1, profit: 100_000),
                 terms(3, profit: nil), terms(5, profit: nil)]
    let investment = InsuranceInvestment(startDate: "2026-01-01", endDate: "2030-12-31",
                                         guaranteeBasis: .policyValue, years: years)
    let expected = [1: 1_100_000, 2: 1_150_000, 3: 1_150_000, 4: 1_000_000, 5: 1_000_000]
    for row in years {
        #expect(investment.terminationBenefitCents(for: row, monthsElapsed: 0) == expected[row.year])
    }

    var unknown = investment
    unknown.years = [terms(1, profit: nil), terms(2, profit: 150_000)]
    #expect(unknown.terminationBenefitCents(for: unknown.years[0], monthsElapsed: 0) == 1_000_000)
}

private func contract(start: String = "2020-01-01", end: String = "2029-12-31", confirmed: String? = nil,
                      years: [Int] = [1]) -> InsuranceInvestment {
    InsuranceInvestment(startDate: start, endDate: end, guaranteeBasis: .manual,
                        confirmedGuaranteedSurrenderCents: confirmed == nil ? nil : 100_00,
                        confirmedValueDate: confirmed,
                        years: years.map {
                            InsuranceYearTerms(year: $0, baseSurrenderCents: 0, monthlyIncreaseCents: 0,
                                               bonusShareBasisPoints: 0)
                        })
}

private func policy(_ type: InsurancePolicyType?, _ investment: InsuranceInvestment) -> InsurancePolicy {
    InsurancePolicy(id: "p", insuredPerson: "Osoba Testowa", insurer: "Test", policyNumber: "1", kind: "",
                    deathBenefitCents: 0, beneficiaries: [], type: type, investment: investment)
}

@Test func unusedContractWithUnreadableDatesDoesNotBlockSaving() {
    let broken = contract(start: "nie-data")
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let saved = document.upsertInsurancePolicy(policy(.life, broken))
    #expect(saved)
    #expect(document.allInsurancePolicies.first?.investment == broken)
}

@Test func investmentPolicyStillNeedsAValidContract() {
    #expect(!policy(.investment, contract(start: "nie-data")).isValid)
    #expect(!policy(nil, contract(start: "nie-data")).isValid)
    #expect(policy(.investment, contract()).isValid)
}

@Test func contractWithUnusableDatesHasNoScheduleYearsAndNamesTheDates() {
    for broken in [contract(start: "nie-data"), contract(end: ""), contract(end: "2029-06-30"),
                   contract(start: "2030-01-01")] {
        #expect(broken.scheduleYears == nil)
        #expect(!broken.hasUsableDates)
        #expect(broken.problem?.contains("daty") == true)
    }
    let unreadableConfirmation = contract(confirmed: "nie-data")
    #expect(!unreadableConfirmation.hasUsableDates)
    #expect(unreadableConfirmation.problem?.contains("daty") == true)
}

@Test func repeatedYearIsCorrectedWithoutLosingTheOtherRow() {
    var investment = contract(years: [1, 1])
    investment.years[1].baseSurrenderCents = 500_00
    let (first, second) = (investment.years[0], investment.years[1])
    #expect(investment.hasUsableDates && investment.hasScheduleErrors)
    #expect(investment.problem?.contains("Harmonogram") == true)

    var removed = investment
    removed.removeYear(first)
    #expect(removed.years == [second])
    #expect(removed.isValid)

    var renumbered = first
    renumbered.year = 2
    let saved = investment.saveYear(renumbered, replacing: first)
    #expect(saved)
    #expect(investment.years == [second, renumbered])
    #expect(investment.isValid)
    let repeated = investment.saveYear(second, replacing: renumbered)
    #expect(!repeated)
    #expect(investment.years == [second, renumbered])
}

@Test func contractWithBadDatesAndScheduleDoesNotPromiseARepair() {
    let broken = contract(start: "nie-data", years: [1, 1])
    #expect(broken.problem?.contains("nie da się jej poprawić") == true)
}

@Test func confirmedAmountWithoutADateIsReportedAsADateProblem() {
    var investment = contract(confirmed: "2025-01-01")
    #expect(investment.problem == nil)
    investment.confirmedValueDate = nil
    #expect(!investment.hasUsableDates)
    #expect(investment.problem?.contains("daty") == true)
}

@Test func scheduleYearsStartAfterTheOpeningBalance() {
    var investment = contract(years: [])
    #expect(investment.problem == nil)
    investment.openingBalanceThroughYear = 4
    #expect(investment.scheduleYears == 5...10)
    investment.openingBalanceThroughYear = 10
    #expect(investment.scheduleYears == nil)
    #expect(investment.problem == nil)
}
