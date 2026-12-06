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
