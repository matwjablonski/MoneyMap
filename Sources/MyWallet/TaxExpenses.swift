import Foundation

extension TaxPayment {
    static let expenseCategory = "Podatki"

    static func expenseID(paymentID: String) -> String { "planned-tax:\(paymentID)" }

    /// Shown in Wydatki only when something is actually due: a positive amount that was not remitted.
    var isExpense: Bool { amountCents > 0 && status != .remitted }
}

extension BudgetDocument {
    /// Tax payments due in `month`, as planned expenses (the month of the due date, not of the period).
    func scheduledTaxEntries(in month: String) -> [BudgetEntry] {
        guard months.contains(month) else { return [] }
        return allTaxPayments.filter { $0.isExpense && $0.dueDate.hasPrefix(month + "-") }.compactMap { payment in
            guard let tax = tax(id: payment.taxID) else { return nil }
            return BudgetEntry(id: TaxPayment.expenseID(paymentID: payment.id),
                               name: "\(tax.name) · \(payment.period.title)",
                               category: TaxPayment.expenseCategory,
                               amounts: [month: payment.amountCents],
                               paid: [month: payment.status == .paid],
                               plannedTaxPaymentID: payment.id)
        }.sorted { $0.name < $1.name }
    }

    private func scheduledTaxPaymentIndex(entryID: String, in month: String) -> Int? {
        guard months.contains(month) else { return nil }
        return allTaxPayments.firstIndex {
            TaxPayment.expenseID(paymentID: $0.id) == entryID && $0.isExpense && $0.dueDate.hasPrefix(month + "-")
        }
    }

    @discardableResult
    mutating func markPlannedTaxPaymentPaid(entryID: String, in month: String, today: String) -> Bool {
        guard let index = scheduledTaxPaymentIndex(entryID: entryID, in: month),
              taxPayments?[index].status == .due else { return false }
        taxPayments?[index].status = .paid
        if taxPayments?[index].paidDate == nil { taxPayments?[index].paidDate = today }
        return true
    }

    @discardableResult
    mutating func unmarkPlannedTaxPaymentPaid(entryID: String, in month: String) -> Bool {
        guard let index = scheduledTaxPaymentIndex(entryID: entryID, in: month),
              taxPayments?[index].status == .paid else { return false }
        taxPayments?[index].status = .due
        taxPayments?[index].paidDate = nil
        return true
    }
}
