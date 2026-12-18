import Foundation
import Testing
@testable import MyWallet

private func companyDocument(status: TaxPaymentStatus = .due, amount: Int = 180_000,
                             paid: String? = nil) -> BudgetDocument {
    var document = MoneyMapFile.emptyDocument(month: "2026-11")
    document.months.append("2026-12")
    document.taxes = [TaxObligation.make(kind: .zus, contextKind: .limitedCompany, startPeriod: "2026-01", id: "zus")]
    document.taxPayments = [TaxPayment(id: "p", taxID: "zus", periodStart: "2026-11", periodEnd: "2026-11",
                                       amountCents: amount, dueDate: "2026-12-15", status: status, paidDate: paid)]
    return document
}

@Test func taxPaymentsAppearInTheMonthOfTheirDueDate() throws {
    let document = companyDocument()
    #expect(document.scheduledTaxEntries(in: "2026-11").isEmpty)
    let entry = try #require(document.scheduledTaxEntries(in: "2026-12").first)
    #expect(entry.id == "planned-tax:p")
    #expect(entry.name == "ZUS · 11.2026")
    #expect(entry.category == "Podatki")
    #expect(entry.plannedTaxPaymentID == "p")
    #expect(entry.amount(in: "2026-12") == 180_000)
    #expect(document.visibleEntries(in: "2026-12").map(\.id) == ["planned-tax:p"])
    #expect(document.total(in: "2026-12") == 180_000)
    #expect(document.unpaid(in: "2026-12") == 180_000)
    #expect(document.categories.contains("Podatki"))
    #expect(document.scheduledTaxEntries(in: "2027-01").isEmpty)
}

@Test func zeroAndRemittedPaymentsStayOutOfExpenses() {
    #expect(companyDocument(amount: 0).scheduledTaxEntries(in: "2026-12").isEmpty)
    #expect(companyDocument(status: .remitted).scheduledTaxEntries(in: "2026-12").isEmpty)
}

@Test func markingPaidInExpensesRoundTrips() {
    var document = companyDocument()
    let marked = document.markPlannedTaxPaymentPaid(entryID: "planned-tax:p", in: "2026-12", today: "2026-12-18")
    #expect(marked)
    #expect(document.allTaxPayments.first?.status == .paid)
    #expect(document.allTaxPayments.first?.paidDate == "2026-12-18")
    #expect(document.scheduledTaxEntries(in: "2026-12").first?.isPaid(in: "2026-12") == true)
    #expect(document.unpaid(in: "2026-12") == 0)
    let again = document.markPlannedTaxPaymentPaid(entryID: "planned-tax:p", in: "2026-12", today: "2026-12-19")
    #expect(!again)

    let unmarked = document.unmarkPlannedTaxPaymentPaid(entryID: "planned-tax:p", in: "2026-12")
    #expect(unmarked)
    #expect(document.allTaxPayments.first?.status == .due)
    #expect(document.allTaxPayments.first?.paidDate == nil)

    let viaBudget = document.markPaid(entryID: "planned-tax:p", in: "2026-12")
    #expect(viaBudget)
    #expect(document.allTaxPayments.first?.status == .paid)
    #expect(document.allTaxPayments.first?.paidDate != nil)

    let wrongMonth = document.unmarkPlannedTaxPaymentPaid(entryID: "planned-tax:p", in: "2026-11")
    #expect(!wrongMonth)
}

@Test func markingPaidKeepsAnEnteredPaidDate() {
    var document = companyDocument()
    document.taxPayments?[0].paidDate = nil
    document.taxPayments?[0].status = .due
    var payment = document.allTaxPayments[0]
    payment.status = .paid
    payment.paidDate = "2026-12-10"
    let saved = document.upsertTaxPayment(payment)
    #expect(saved)
    let unmarked = document.unmarkPlannedTaxPaymentPaid(entryID: "planned-tax:p", in: "2026-12")
    #expect(unmarked)
    #expect(document.allTaxPayments[0].paidDate == nil)
}

@Test func taxEntriesStayInTheirContext() {
    var file = MoneyMapFile(personal: MoneyMapFile.emptyDocument(month: "2026-12"))
    let added = file.addContext(name: "Spółka", kind: .limitedCompany, month: "2026-12")
    guard let id = added else { Issue.record("no context"); return }
    file[document: id] = companyDocument()
    #expect(file.personal.visibleEntries(in: "2026-12").isEmpty)
    #expect(file[document: id]?.visibleEntries(in: "2026-12").count == 1)
}
