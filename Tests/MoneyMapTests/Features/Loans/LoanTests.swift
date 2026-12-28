import Foundation
import Testing
@testable import MoneyMap

private func sampleLoan(linkedExpenseID: String? = nil) -> Loan {
    Loan(id: UUID().uuidString, name: "Kredyt testowy", originalPrincipal: 1_000_000,
         openingBalance: 1_000_000, balanceDate: "2026-01-01",
         annualRateBasisPoints: 0, monthlyInstallment: 100_000,
         linkedExpenseID: linkedExpenseID, payments: [])
}

@Test func loanDomainRejectsNewInconsistentPayments() {
    var document = BudgetDocument(months: ["2026-12"], entries: [], income: [:],
                                  reserve: [:], sourceTotals: [:])
    let loan = sampleLoan()
    let inserted = document.upsertLoan(loan)
    #expect(inserted)
    let invalid = LoanPayment(id: UUID().uuidString, date: "2026-12-10", installment: 100_000,
                              overpayment: 0, principalPaid: 90_000, interestPaid: 20_000,
                              balanceAfter: nil)
    let invalidPaymentAccepted = document.upsertLoanPayment(invalid, for: loan.id)
    #expect(!invalidPaymentAccepted)
    var changed = loan
    changed.payments = [invalid]
    let invalidLoanAccepted = document.upsertLoan(changed)
    #expect(!invalidLoanAccepted)
    #expect(document.allLoans.first?.payments.isEmpty == true)
    var zeroPrincipal = sampleLoan()
    zeroPrincipal.originalPrincipal = 0
    let zeroPrincipalAccepted = document.upsertLoan(zeroPrincipal)
    #expect(!zeroPrincipalAccepted)
}

@Test func paymentHistoryUpdatesKnownBalanceAndProjection() {
    var loan = sampleLoan()
    #expect(loan.projection()?.months == 10)
    #expect(loan.projection()?.futureInterest == 0)
    loan.payments.append(LoanPayment(id: UUID().uuidString, date: "2026-02-12",
                                    installment: 100_000, overpayment: 50_000,
                                    principalPaid: 100_000, interestPaid: 0, balanceAfter: nil))
    #expect(loan.balanceAnalysis().lastKnownBalance == 850_000)
    #expect(loan.balanceAnalysis().isCurrent)
    #expect(loan.projection()?.months == 9)
    #expect(loan.cashPaid(in: "2026-02") == 150_000)
    loan.payments.append(LoanPayment(id: UUID().uuidString, date: "2026-03-12",
                                    installment: 100_000, overpayment: 0,
                                    principalPaid: nil, interestPaid: nil, balanceAfter: nil))
    #expect(!loan.balanceAnalysis().isCurrent)
    #expect(loan.projection() == nil)
    loan.payments.append(LoanPayment(id: UUID().uuidString, date: "2026-04-12",
                                    installment: 100_000, overpayment: 0,
                                    principalPaid: nil, interestPaid: nil, balanceAfter: 650_000))
    #expect(loan.balanceAnalysis().isCurrent)
    #expect(loan.balanceAnalysis().lastKnownBalance == 650_000)
    #expect(loan.projection()?.months == 7)
}

@Test func projectionRequiresPaymentAboveMonthlyInterest() {
    var loan = sampleLoan()
    loan.annualRateBasisPoints = nil
    #expect(loan.projection() == nil)
    loan.annualRateBasisPoints = 1_200
    loan.monthlyInstallment = 10_000
    #expect(loan.projection() == nil)
    loan.monthlyInstallment = 20_000
    #expect(loan.projection()?.months != nil)
    #expect((loan.projection()?.futureInterest ?? 0) > 0)
}

@Test @MainActor func zeroPaymentBalanceSnapshotRestoresKnownBalance() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("budget.json")
    let store = BudgetStore(fileURL: url)
    var loan = sampleLoan()
    loan.annualRateBasisPoints = nil
    store.upsertLoan(loan)
    let unknown = LoanPayment(id: UUID().uuidString, date: "2026-02-12", installment: 100_000,
                              overpayment: 0, principalPaid: nil, interestPaid: nil, balanceAfter: nil)
    store.upsertLoanPayment(unknown, for: loan.id)
    #expect(store.document.allLoans.first(where: { $0.id == loan.id })?.balanceAnalysis().isCurrent == false)
    let snapshot = LoanPayment(id: UUID().uuidString, date: "2026-03-12", installment: 0,
                               overpayment: 0, principalPaid: nil, interestPaid: nil, balanceAfter: 875_000)
    store.upsertLoanPayment(snapshot, for: loan.id)
    #expect(store.document.allLoans.first(where: { $0.id == loan.id })?.balanceAnalysis().lastKnownBalance == 875_000)
    #expect(store.document.allLoans.first(where: { $0.id == loan.id })?.balanceAnalysis().isCurrent == true)
    #expect(store.document.allLoans.first(where: { $0.id == loan.id })?.projection() == nil)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

@Test @MainActor func loanLinkOverwritesExpenseWithoutDoubleCounting() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("budget.json")
    let store = BudgetStore(fileURL: url)
    store.document.months = ["2026-10", "2026-11"]
    let expense = BudgetEntry(id: UUID().uuidString, name: "Sample installment", category: "Loans",
                              amounts: ["2026-10": 100_000, "2026-11": 100_000], paid: [:])
    store.document.entries.append(expense)
    let oldNovember = expense.amount(in: "2026-11")!
    let oldOctober = expense.amount(in: "2026-10")!
    let novemberBefore = store.document.total(in: "2026-11")
    let octoberBefore = store.document.total(in: "2026-10")
    var loan = sampleLoan(linkedExpenseID: expense.id)
    loan.monthlyInstallment = 200_000
    store.upsertLoan(loan)
    #expect(store.document.proposedExpenseAmount(for: loan.id, in: "2026-11") == 200_000)
    store.syncLoanExpense(for: loan.id, in: "2026-11")
    #expect(store.document.entries.first { $0.id == expense.id }?.amount(in: "2026-11") == 200_000)
    #expect(store.document.total(in: "2026-11") == novemberBefore - oldNovember + 200_000)
    #expect(store.document.total(in: "2026-10") == octoberBefore)

    let payment = LoanPayment(id: UUID().uuidString, date: "2026-11-12", installment: 180_000,
                              overpayment: 100_000, principalPaid: nil, interestPaid: nil, balanceAfter: nil)
    store.upsertLoanPayment(payment, for: loan.id)
    #expect(store.document.proposedExpenseAmount(for: loan.id, in: "2026-11") == 280_000)
    store.syncLoanExpense(for: loan.id, in: "2026-11")
    #expect(store.document.total(in: "2026-11") == novemberBefore - oldNovember + 280_000)
    let zeroPayment = LoanPayment(id: UUID().uuidString, date: "2026-10-12", installment: 0,
                                  overpayment: 0, principalPaid: nil, interestPaid: nil, balanceAfter: 500_000)
    store.upsertLoanPayment(zeroPayment, for: loan.id)
    #expect(store.document.proposedExpenseAmount(for: loan.id, in: "2026-10") == 0)
    store.syncLoanExpense(for: loan.id, in: "2026-10")
    #expect(store.document.entries.first { $0.id == expense.id }?.amount(in: "2026-10") == 0)
    #expect(store.document.total(in: "2026-10") == octoberBefore - oldOctober)
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.allLoans.first(where: { $0.id == loan.id })?.payments.count == 2)
    #expect(reloaded.document.entries.first { $0.id == expense.id }?.amount(in: "2026-11") == 280_000)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

@Test @MainActor func oneExpenseCannotBeLinkedToTwoLoans() {
    let store = BudgetStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let expenseID = UUID().uuidString
    store.document.entries.append(BudgetEntry(id: expenseID, name: "Sample installment", category: "Loans",
                                              amounts: [:], paid: [:]))
    let initialCount = store.document.allLoans.count
    let first = sampleLoan(linkedExpenseID: expenseID)
    let second = sampleLoan(linkedExpenseID: expenseID)
    let firstAccepted = store.document.upsertLoan(first)
    #expect(firstAccepted)
    let duplicateAccepted = store.document.upsertLoan(second)
    #expect(!duplicateAccepted)
    #expect(store.document.allLoans.count == initialCount + 1)
}

@Test func annualOverpaymentAllowanceResetsAtConfiguredDate() {
    var loan = sampleLoan()
    loan.freeOverpaymentLimit = 2_920_000
    loan.overpaymentFeeBasisPoints = 200
    loan.loanYearStartMonth = 9
    loan.loanYearStartDay = 5
    loan.payments = [
        LoanPayment(id: UUID().uuidString, date: "2025-09-10", installment: 0, overpayment: 640_000,
                    principalPaid: nil, interestPaid: nil, balanceAfter: nil),
        LoanPayment(id: UUID().uuidString, date: "2026-09-04", installment: 0, overpayment: 100_000,
                    principalPaid: nil, interestPaid: nil, balanceAfter: nil),
        LoanPayment(id: UUID().uuidString, date: "2026-09-05", installment: 0, overpayment: 500_000,
                    principalPaid: nil, interestPaid: nil, balanceAfter: nil)
    ]
    #expect(loan.overpaymentAllowance(in: "2026-08")?.used == 640_000)
    #expect(loan.overpaymentAllowance(in: "2026-09")?.periodStart == "2026-09-05")
    #expect(loan.overpaymentAllowance(in: "2026-09")?.used == 500_000)
    #expect(loan.overpaymentAllowance(in: "2026-09")?.remaining == 2_420_000)
    #expect(loan.estimatedOverpaymentFee(for: 2_500_000, in: "2026-09") == 1_600)
}

@Test func loanDateFormatterKeepsLocalCalendarDay() throws {
    let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 12)))
    #expect(LoanDates.format(date) == "2026-10-12")
    #expect(LoanDates.format(LoanDates.parse("2026-10-12")!) == "2026-10-12")
}
