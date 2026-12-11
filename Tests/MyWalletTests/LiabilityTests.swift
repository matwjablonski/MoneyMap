import Foundation
import Testing
@testable import MyWallet

private func sampleLiability() -> HouseholdLiability {
    HouseholdLiability(id: "debt-1", name: "Plan spłaty", openingBalanceCents: 100_000,
        installments: [LiabilityInstallment(id: "r1", name: "Rata 1", plannedAmountCents: 12_000,
            parts: [
                LiabilityPaymentPart(id: "a", name: "Część A", dueDate: "2026-11-10",
                    amountCents: 5_000, balanceReductionCents: 4_000, isPaid: false),
                LiabilityPaymentPart(id: "b", name: "Część B", dueDate: "2026-12-10",
                    amountCents: 7_000, balanceReductionCents: 6_000, isPaid: false)
            ])])
}

@Test func liabilityPartsProduceExpensesAndReduceOnlyPaidDebt() {
    var document = BudgetDocument(months: ["2026-11", "2026-12"], entries: [],
        income: [:], reserve: [:], sourceTotals: [:])
    let inserted = document.upsertHouseholdLiability(sampleLiability())
    #expect(inserted)
    #expect(document.total(in: "2026-11") == 5_000)
    #expect(document.total(in: "2026-12") == 7_000)
    #expect(document.unpaid(in: "2026-11") == 5_000)
    #expect(document.allHouseholdLiabilities[0].balanceCents == 100_000)
    let id = document.visibleEntries(in: "2026-11")[0].id
    let marked = document.markPaid(entryID: id, in: "2026-11")
    #expect(marked)
    let markedAgain = document.markPaid(entryID: id, in: "2026-11")
    #expect(!markedAgain)
    #expect(document.unpaid(in: "2026-11") == 0)
    #expect(document.allHouseholdLiabilities[0].balanceCents == 96_000)
    #expect(document.total(in: "2026-11") == 5_000)
    #expect(document.allHouseholdLiabilities[0].remainingPaymentsCents == 7_000)
    #expect(FamilyBalanceSnapshot(document: document).liabilityTotalCents == 96_000)
    #expect(OverviewFinanceSnapshot(document: document).liabilityTotalCents == 96_000)
}

@Test func liabilityProgressSeparatesPaymentsFromDebtReductionAndUsesFinalPlanDate() {
    var liability = sampleLiability()
    liability.planStartDate = "2026-01-01"
    liability.installments[0].parts[0].isPaid = true
    #expect(liability.isValid)
    #expect(liability.paidCents == 5_000)
    #expect(liability.paidReductionCents == 4_000)
    #expect(liability.balanceCents == 96_000)
    #expect(liability.remainingPaymentsCents == 7_000)
    #expect(liability.plannedReductionCents == 10_000)
    #expect(liability.unplannedReductionCents == 90_000)
    #expect(liability.debtProgress == 0.04)
    #expect(liability.paymentProgress == Double(5_000) / 12_000)
    #expect(liability.finalPlannedDueDate == "2026-12-10")
    #expect(liability.daysToFinalPlannedPayment(asOf: LoanDates.parse("2026-12-05")) == 5)
    #expect(liability.monthsToFinalPlannedPayment(asOf: LoanDates.parse("2026-12-05")) == 1)
    #expect(liability.yearsToFinalPlannedPayment(asOf: LoanDates.parse("2026-12-05"))! > 0)
    #expect(liability.timeProgress(asOf: LoanDates.parse("2026-12-05")) != nil)
    #expect(liability.recipientProgress.map(\.name) == ["Część A", "Część B"])
    #expect(liability.recipientProgress[0].paidCents == 5_000)
    #expect(liability.recipientProgress[1].remainingCents == 7_000)
    liability.planStartDate = "2026-12-11"
    #expect(!liability.isValid)
}

@Test func liabilityPersistsConfiguredPlanStartDate() throws {
    var liability = sampleLiability()
    liability.planStartDate = "2026-01-01"
    let restored = try JSONDecoder().decode(HouseholdLiability.self,
        from: JSONEncoder().encode(liability))
    #expect(restored.planStartDate == "2026-01-01")
    #expect(restored.timeProgress(asOf: LoanDates.parse("2026-12-05")) != nil)
}

@Test func lastPlannedDateRemainsVisibleAfterDebtReachesZero() {
    var liability = sampleLiability()
    liability.openingBalanceCents = 10_000
    liability.installments[0].parts[0].isPaid = true
    liability.installments[0].parts[1].isPaid = true
    #expect(liability.isValid)
    #expect(liability.balanceCents == 0)
    #expect(liability.daysToFinalPlannedPayment(asOf: LoanDates.parse("2026-12-05")) == 5)
    #expect(liability.monthsToFinalPlannedPayment(asOf: LoanDates.parse("2026-12-05")) == 1)
}

@Test func copiedMonthDoesNotDuplicatePlanParts() {
    var document = BudgetDocument(months: ["2026-11"], entries: [],
        income: [:], reserve: [:], sourceTotals: [:])
    var liability = sampleLiability()
    liability.installments[0].parts[1].dueDate = "2026-12-10"
    let inserted = document.upsertHouseholdLiability(liability)
    #expect(inserted)
    #expect(document.addNextMonth(copyAmounts: true) == "2026-12")
    #expect(document.entries.isEmpty)
    #expect(document.visibleEntries(in: "2026-12").count == 1)
    #expect(document.total(in: "2026-12") == 7_000)
}

@Test func liabilityRejectsUnbalancedPartsAndExcessiveDebtReduction() {
    var liability = sampleLiability()
    #expect(liability.isValid)
    liability.installments[0].plannedAmountCents = 12_001
    #expect(!liability.isValid)
    liability.installments[0].plannedAmountCents = 12_000
    liability.openingBalanceCents = 9_999
    #expect(!liability.isValid)
    liability.openingBalanceCents = 100_000
    liability.installments[0].parts[0].balanceReductionCents = 5_001
    #expect(!liability.isValid)
}

@Test func monthlyPlanClampsMonthEnd() {
    let installments = HouseholdLiability.regularInstallments(firstDueDate: "2027-01-31", count: 3,
        amountCents: 10_000, balanceReductionCents: 8_000)
    #expect(installments?.flatMap(\.parts).map(\.dueDate) == ["2027-01-31", "2027-02-28", "2027-03-31"])
}

@Test func liabilityPersistsInLegacyCompatibleDocument() throws {
    var document = BudgetDocument(months: ["2026-11"], entries: [],
        income: [:], reserve: [:], sourceTotals: [:])
    let inserted = document.upsertHouseholdLiability(sampleLiability())
    #expect(inserted)
    let encoded = try JSONEncoder().encode(document)
    let decoded = try JSONDecoder().decode(BudgetDocument.self, from: encoded)
    #expect(decoded.allHouseholdLiabilities == [sampleLiability()])
    let legacy = Data(#"{"months":["2026-11"],"entries":[],"income":{},"reserve":{},"sourceTotals":{}}"#.utf8)
    #expect(try JSONDecoder().decode(BudgetDocument.self, from: legacy).allHouseholdLiabilities.isEmpty)
}

@Test func liabilityCategoriesAggregateDebtAndPaymentsWithoutChangingBudgetTotals() throws {
    var document = BudgetDocument(months: ["2026-11", "2026-12"], entries: [],
        income: [:], reserve: [:], sourceTotals: [:])
    var first = sampleLiability()
    first.categoryName = "  Rodzina  "
    first.installments[0].parts[0].isPaid = true
    var second = sampleLiability()
    second.id = "debt-2"
    second.name = "Drugi plan"
    second.openingBalanceCents = 200_000
    second.categoryName = "rodzina"
    second.installments[0].parts[1].isPaid = true
    var unassigned = sampleLiability()
    unassigned.id = "debt-3"
    unassigned.name = "Bez planu"
    unassigned.openingBalanceCents = 30_000
    unassigned.installments = []

    let firstAdded = document.upsertHouseholdLiability(first)
    let secondAdded = document.upsertHouseholdLiability(second)
    let unassignedAdded = document.upsertHouseholdLiability(unassigned)
    #expect(firstAdded && secondAdded && unassignedAdded)
    #expect(document.liabilityCategoryNames == ["Rodzina"])
    let grouped = try #require(document.liabilityCategoryProgress.first { $0.name == "Rodzina" })
    #expect(grouped.liabilities.count == 2)
    #expect(grouped.openingBalanceCents == 300_000)
    #expect(grouped.paidReductionCents == 10_000)
    #expect(grouped.balanceCents == 290_000)
    #expect(grouped.debtProgress == Double(10_000) / 300_000)
    #expect(document.liabilityCategoryProgress.last?.title == "Bez kategorii")
    #expect(document.total(in: "2026-11") == 10_000)
    #expect(document.visibleEntries(in: "2026-11").allSatisfy { $0.category == "Zobowiązania" })
    #expect(OverviewFinanceSnapshot(document: document).liabilityTotalCents == 320_000)

    let reloaded = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(reloaded.liabilityCategoryProgress.first?.name == "Rodzina")
    #expect(reloaded.allHouseholdLiabilities.first?.categoryName == "Rodzina")
    #expect(reloaded.allHouseholdLiabilities.last?.categoryName == nil)
}

@Test func repaidLiabilitiesStayInStatisticsButLeaveOverviewLists() throws {
    var document = BudgetDocument(months: ["2026-11", "2026-12"], entries: [],
        income: [:], reserve: [:], sourceTotals: [:])
    var repaid = sampleLiability()
    repaid.categoryName = "Dom"
    repaid.openingBalanceCents = 10_000
    repaid.installments[0].parts[0].isPaid = true
    repaid.installments[0].parts[1].isPaid = true
    var almostRepaid = repaid
    almostRepaid.id = "debt-2"
    almostRepaid.name = "Został grosz"
    almostRepaid.openingBalanceCents = 10_001

    let repaidAdded = document.upsertHouseholdLiability(repaid)
    let almostRepaidAdded = document.upsertHouseholdLiability(almostRepaid)
    #expect(repaidAdded && almostRepaidAdded)
    let category = try #require(document.liabilityCategoryProgress.first)
    #expect(category.liabilities.count == 2)
    #expect(category.outstandingLiabilities.map(\.id) == ["debt-2"])
    #expect(category.openingBalanceCents == 20_001)
    #expect(category.paidReductionCents == 20_000)
    #expect(category.balanceCents == 1)

    let overview = OverviewFinanceSnapshot(document: document)
    #expect(overview.liabilities.count == 2)
    #expect(overview.outstandingLiabilities.map(\.id) == ["liability:debt-2"])
    #expect(overview.liabilityStartingTotalCents == 20_001)
    #expect(overview.liabilityPaidTotalCents == 20_000)
    #expect(overview.liabilityTotalCents == 1)
}

@Test func movingLiabilityUpdatesCategoryGroupsWithoutChangingItsPlan() {
    var document = BudgetDocument(months: ["2026-11", "2026-12"], entries: [],
        income: [:], reserve: [:], sourceTotals: [:])
    var liability = sampleLiability()
    liability.categoryName = "Dom"
    let added = document.upsertHouseholdLiability(liability)
    #expect(added)
    let expenseBefore = document.total(in: "2026-11")

    liability.categoryName = "Inne"
    let moved = document.upsertHouseholdLiability(liability)
    #expect(moved)
    #expect(document.liabilityCategoryNames == ["Inne"])
    #expect(document.liabilityCategoryProgress[0].liabilities.map(\.id) == ["debt-1"])
    #expect(document.total(in: "2026-11") == expenseBefore)

    let removed = document.removeHouseholdLiability(id: liability.id)
    #expect(removed)
    #expect(document.liabilityCategoryProgress.isEmpty)
}

@Test func namedCategoryCannotBeConfusedWithUnassignedGroup() {
    var document = BudgetDocument(months: ["2026-11"], entries: [],
        income: [:], reserve: [:], sourceTotals: [:])
    var named = sampleLiability()
    named.categoryName = "Bez kategorii"
    var unassigned = sampleLiability()
    unassigned.id = "debt-2"
    let namedAdded = document.upsertHouseholdLiability(named)
    let unassignedAdded = document.upsertHouseholdLiability(unassigned)
    #expect(namedAdded && unassignedAdded)
    #expect(document.liabilityCategoryProgress.map(\.title) ==
        ["Kategoria: Bez kategorii", "Bez kategorii"])
}

@Test func liabilityCanBeSplitBetweenFamilyMembers() {
    var document = BudgetDocument(months: ["2026-11"], entries: [],
        income: [:], reserve: [:], sourceTotals: [:])
    document.familyMembers = [FamilyMember(id: "one", name: "Osoba 1"),
                              FamilyMember(id: "two", name: "Osoba 2")]
    let inserted = document.upsertHouseholdLiability(sampleLiability())
    #expect(inserted)
    let assigned = document.setOwnership([
        OwnershipShare(memberID: "one", basisPoints: 6_000),
        OwnershipShare(memberID: "two", basisPoints: 4_000)
    ], for: "liability:debt-1")
    #expect(assigned)
    let snapshot = FamilyBalanceSnapshot(document: document)
    #expect(snapshot.liabilityTotalCents == 100_000)
    #expect(snapshot.members.map(\.liabilitiesCents) == [60_000, 40_000])
    #expect(snapshot.unassignedLiabilitiesCents == 0)
}

@Test func repeatsSplitInstallmentMonthlyThroughInclusiveEnd() {
    var liability = sampleLiability()
    liability.installments[0].parts[0].dueDate = "2024-09-01"
    liability.installments[0].parts[1].dueDate = "2024-09-05"
    liability.installments[0].parts[0].isPaid = true
    let copies = liability.repeatedInstallments(from: "r1", through: "2024-12-05",
        every: 1, unit: .month)
    #expect(copies?.count == 3)
    #expect(copies?.map(\.name) == ["Rata 2", "Rata 3", "Rata 4"])
    #expect(copies?.flatMap { $0.parts.map(\.dueDate) } == [
        "2024-10-01", "2024-10-05", "2024-11-01", "2024-11-05",
        "2024-12-01", "2024-12-05"
    ])
    #expect(copies?.allSatisfy { $0.parts.allSatisfy { !$0.isPaid } } == true)
    #expect(copies?.first?.parts.map(\.amountCents) == [5_000, 7_000])
    #expect(copies?.first?.parts.map(\.balanceReductionCents) == [4_000, 6_000])
    #expect(copies?.flatMap(\.parts).count == Set(copies?.flatMap(\.parts).map(\.id) ?? []).count)
    liability.installments.append(contentsOf: copies ?? [])
    #expect(liability.isValid)
    var document = BudgetDocument(months: ["2024-09", "2024-10", "2024-11", "2024-12"],
        entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let inserted = document.upsertHouseholdLiability(liability)
    #expect(inserted)
    #expect(document.visibleEntries(in: "2024-10").count == 2)
    #expect(document.total(in: "2024-10") == 12_000)
    #expect(document.unpaid(in: "2024-10") == 12_000)
    #expect(liability.repeatedInstallments(from: "r1", through: "2024-12-05", every: 1, unit: .month) == nil)
}

@Test func repeatingKeepsCalendarAnchorsAndChecksBalance() {
    var liability = sampleLiability()
    liability.installments[0].parts = [LiabilityPaymentPart(id: "a", name: "Całość", dueDate: "2024-01-31",
        amountCents: 12_000, balanceReductionCents: 10_000, isPaid: false)]
    let monthly = liability.repeatedInstallments(from: "r1", through: "2024-03-31", every: 1, unit: .month)
    #expect(monthly?.flatMap(\.parts).map(\.dueDate) == ["2024-02-29", "2024-03-31"])
    let quarterly = liability.repeatedInstallments(from: "r1", through: "2024-08-31", every: 3, unit: .month)
    #expect(quarterly?.flatMap(\.parts).map(\.dueDate) == ["2024-04-30", "2024-07-31"])
    liability.openingBalanceCents = 19_999
    #expect(liability.repeatedInstallments(from: "r1", through: "2024-02-29", every: 1, unit: .month) == nil)
}

@Test func repeatingCanUseWeeklyInterval() {
    var liability = sampleLiability()
    liability.installments[0].parts[0].dueDate = "2024-09-01"
    liability.installments[0].parts[1].dueDate = "2024-09-01"
    let copies = liability.repeatedInstallments(from: "r1", through: "2024-09-15", every: 1, unit: .week)
    #expect(copies?.flatMap(\.parts).map(\.dueDate) == [
        "2024-09-08", "2024-09-08", "2024-09-15", "2024-09-15"
    ])
}

@Test func paymentPlanDisplaysChronologicallyWithoutReorderingStoredData() {
    var liability = sampleLiability()
    liability.installments[0].parts[0].dueDate = "2026-12-10"
    liability.installments[0].parts[1].dueDate = "2026-11-10"
    let later = LiabilityInstallment(id: "later", name: "Późniejsza", plannedAmountCents: 2_000,
        parts: [LiabilityPaymentPart(id: "later-part", name: "Część", dueDate: "2027-01-10",
            amountCents: 2_000, balanceReductionCents: 1_000, isPaid: false)])
    let sameDay = LiabilityInstallment(id: "same", name: "Ten sam dzień", plannedAmountCents: 2_000,
        parts: [LiabilityPaymentPart(id: "same-part", name: "Część", dueDate: "2026-11-10",
            amountCents: 2_000, balanceReductionCents: 1_000, isPaid: false)])
    liability.installments.insert(later, at: 0)
    liability.installments.append(sameDay)
    #expect(liability.isValid)
    #expect(liability.installments.map(\.id) == ["later", "r1", "same"])
    #expect(liability.installmentsByDueDate.map(\.id) == ["r1", "same", "later"])
    #expect(liability.installmentsByDueDate[0].partsByDueDate.map(\.id) == ["b", "a"])
    #expect(liability.installments.map(\.id) == ["later", "r1", "same"])
}

@Test func installmentsGroupByYearOfEarliestDueDateAndReportFullyPaidYears() {
    func installment(_ id: String, _ parts: [(String, Bool)]) -> LiabilityInstallment {
        LiabilityInstallment(id: id, name: id, plannedAmountCents: 100 * parts.count,
            parts: parts.enumerated().map { index, part in
                LiabilityPaymentPart(id: "\(id)-\(index)", name: "Część", dueDate: part.0,
                    amountCents: 100, balanceReductionCents: 100, isPaid: part.1)
            })
    }
    let liability = HouseholdLiability(id: "debt", name: "Dług", openingBalanceCents: 1_000, installments: [
        installment("next", [("2027-01-10", false)]),
        installment("split", [("2027-01-05", true), ("2026-12-20", true)]),
        installment("old", [("2025-03-10", true)]),
        installment("open", [("2026-02-10", true), ("2026-03-10", false)])
    ])

    let years = liability.installmentsByYear

    #expect(years.map(\.year) == ["2025", "2026", "2027"])
    #expect(years.map { $0.installments.map(\.id) } == [["old"], ["open", "split"], ["next"]])
    #expect(years.map(\.paidCount) == [1, 1, 0])
    #expect(years.map(\.isPaid) == [true, false, false])
    #expect(years.map(\.plannedCents) == [100, 400, 100])
}
