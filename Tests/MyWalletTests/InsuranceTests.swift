import Foundation
import Testing
@testable import MyWallet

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
