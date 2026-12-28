import Foundation

struct LoanPayment: Identifiable, Codable, Equatable {
    var id: String
    var date: String
    var installment: Int
    var overpayment: Int
    var principalPaid: Int?
    var interestPaid: Int?
    var balanceAfter: Int?
    var sourceReportedAmount: Int? = nil
    var sourceNote: String? = nil

    var cashPaid: Int { installment + overpayment }
    var month: String { String(date.prefix(7)) }

    var isValidRecordedPayment: Bool {
        guard !id.isEmpty, date.count == 10, PropertyPeriod.isValid(date),
              installment >= 0, overpayment >= 0, installment <= Int.max - overpayment,
              (principalPaid ?? 0) >= 0, (interestPaid ?? 0) >= 0,
              (balanceAfter ?? 0) >= 0, (principalPaid ?? 0) <= installment else { return false }
        return (interestPaid ?? 0) <= installment - (principalPaid ?? 0)
    }

}

struct Loan: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var originalPrincipal: Int
    var openingBalance: Int
    var balanceDate: String
    var annualRateBasisPoints: Int?
    var monthlyInstallment: Int
    var linkedExpenseID: String?
    var payments: [LoanPayment]
    var freeOverpaymentLimit: Int? = nil
    var overpaymentFeeBasisPoints: Int? = nil
    var loanYearStartMonth: Int? = nil
    var loanYearStartDay: Int? = nil
    var sourceDescription: String? = nil
    var scheduledPayments: [LoanPayment]? = nil

    var hasValidConfiguration: Bool {
        !id.isEmpty && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            originalPrincipal > 0 && openingBalance >= 0 && monthlyInstallment >= 0 &&
            balanceDate.count == 10 && PropertyPeriod.isValid(balanceDate) &&
            (annualRateBasisPoints ?? 0) >= 0 && (annualRateBasisPoints ?? 0) <= 10_000 &&
            (freeOverpaymentLimit ?? 0) >= 0 &&
            (overpaymentFeeBasisPoints ?? 0) >= 0 && (overpaymentFeeBasisPoints ?? 0) <= 10_000
    }

    var sortedPayments: [LoanPayment] {
        payments.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
    }

    var sortedScheduledPayments: [LoanPayment] {
        (scheduledPayments ?? []).sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
    }

    func scheduledCash(in month: String) -> Int? {
        let matches = (scheduledPayments ?? []).filter { $0.month == month }
        return matches.isEmpty ? nil : matches.reduce(0) { $0 + $1.cashPaid }
    }

    var totalRecordedCash: Int { payments.reduce(0) { $0 + $1.cashPaid } }
    var totalRecordedOverpayments: Int { payments.reduce(0) { $0 + $1.overpayment } }
    var totalRecordedInterest: Int { payments.reduce(0) { $0 + ($1.interestPaid ?? 0) } }

    func cashPaid(in month: String) -> Int {
        payments.filter { $0.month == month }.reduce(0) { $0 + $1.cashPaid }
    }

    func overpaymentAllowance(in month: String) -> LoanOverpaymentAllowance? {
        guard let limit = freeOverpaymentLimit, limit >= 0,
              month.count == 7, let year = Int(month.prefix(4)),
              let startMonth = loanYearStartMonth, (1...12).contains(startMonth),
              let startDay = loanYearStartDay, (1...28).contains(startDay) else { return nil }
        let currentStart = String(format: "%04d-%02d-%02d", year, startMonth, startDay)
        let startYear = currentStart <= month + "-31" ? year : year - 1
        let start = String(format: "%04d-%02d-%02d", startYear, startMonth, startDay)
        let nextStart = String(format: "%04d-%02d-%02d", startYear + 1, startMonth, startDay)
        let used = payments.filter { $0.date >= start && $0.date < nextStart && $0.month <= month }
            .reduce(0) { $0 + $1.overpayment }
        return LoanOverpaymentAllowance(periodStart: start, nextPeriodStart: nextStart,
                                        limit: limit, used: used, remaining: max(0, limit - used))
    }

    func estimatedOverpaymentFee(for amount: Int, in month: String) -> Int? {
        guard amount >= 0, let allowance = overpaymentAllowance(in: month),
              let rate = overpaymentFeeBasisPoints, rate >= 0,
              allowance.used <= Int.max - amount else { return nil }
        let alreadyExcess = max(0, allowance.used - allowance.limit)
        let afterExcess = max(0, allowance.used + amount - allowance.limit)
        return Int((Double(afterExcess - alreadyExcess) * Double(rate) / 10_000).rounded())
    }

    func balanceAnalysis() -> LoanBalanceAnalysis {
        var balance: Int? = openingBalance
        var confirmedBalance = openingBalance
        var confirmedDate = balanceDate
        var incomplete = false

        for payment in sortedPayments where payment.date > balanceDate {
            if let snapshot = payment.balanceAfter {
                balance = snapshot
                confirmedBalance = snapshot
                confirmedDate = payment.date
                incomplete = false
            } else if let knownBalance = balance,
                      payment.principalPaid != nil || (payment.installment == 0 && payment.overpayment > 0) {
                let principal = payment.principalPaid ?? 0
                let updated = max(0, knownBalance - principal - payment.overpayment)
                balance = updated
                confirmedBalance = updated
                confirmedDate = payment.date
            } else {
                balance = nil
                incomplete = true
            }
        }

        return LoanBalanceAnalysis(
            lastKnownBalance: confirmedBalance,
            asOfDate: confirmedDate,
            isCurrent: !incomplete
        )
    }

    func projection() -> LoanProjection? {
        let analysis = balanceAnalysis()
        guard analysis.isCurrent, analysis.lastKnownBalance >= 0 else { return nil }
        if analysis.lastKnownBalance == 0 {
            return LoanProjection(months: 0, futureInterest: 0)
        }
        guard monthlyInstallment > 0,
              let annualRateBasisPoints, annualRateBasisPoints >= 0 else { return nil }

        var balance = analysis.lastKnownBalance
        var totalInterest = 0
        for month in 1...600 {
            let interest = Int((Double(balance) * Double(annualRateBasisPoints) / 120_000).rounded())
            guard monthlyInstallment > interest else { return nil }
            let principal = min(balance, monthlyInstallment - interest)
            balance -= principal
            totalInterest += interest
            if balance == 0 { return LoanProjection(months: month, futureInterest: totalInterest) }
        }
        return nil
    }
}

struct LoanBalanceAnalysis {
    let lastKnownBalance: Int
    let asOfDate: String
    let isCurrent: Bool
}

struct LoanProjection {
    let months: Int
    let futureInterest: Int
}

struct LoanOverpaymentAllowance {
    let periodStart: String
    let nextPeriodStart: String
    let limit: Int
    let used: Int
    let remaining: Int
}

extension BudgetDocument {
    var allLoans: [Loan] { loans ?? [] }

    @discardableResult
    mutating func upsertLoan(_ loan: Loan) -> Bool {
        guard loan.hasValidConfiguration,
              Set(loan.payments.map(\.id)).count == loan.payments.count,
              loan.payments.allSatisfy({ payment in
                  payment.isValidRecordedPayment ||
                      allLoans.first(where: { $0.id == loan.id })?.payments.contains(payment) == true
              }) else { return false }
        if let linkedID = loan.linkedExpenseID {
            guard entries.contains(where: { $0.id == linkedID }),
                  !allLoans.contains(where: { $0.id != loan.id && $0.linkedExpenseID == linkedID }) else { return false }
        }
        if loans == nil { loans = [] }
        if let index = loans?.firstIndex(where: { $0.id == loan.id }) {
            loans?[index] = loan
        } else {
            loans?.append(loan)
        }
        return true
    }

    @discardableResult
    mutating func removeLoan(id: String) -> Bool {
        guard let index = loans?.firstIndex(where: { $0.id == id }) else { return false }
        loans?.remove(at: index)
        return true
    }

    @discardableResult
    mutating func upsertLoanPayment(_ payment: LoanPayment, for loanID: String) -> Bool {
        guard let loanIndex = loans?.firstIndex(where: { $0.id == loanID }),
              payment.isValidRecordedPayment else { return false }
        if let paymentIndex = loans?[loanIndex].payments.firstIndex(where: { $0.id == payment.id }) {
            loans?[loanIndex].payments[paymentIndex] = payment
        } else {
            loans?[loanIndex].payments.append(payment)
        }
        return true
    }

    @discardableResult
    mutating func removeLoanPayment(id: String, from loanID: String) -> Bool {
        guard let loanIndex = loans?.firstIndex(where: { $0.id == loanID }),
              let paymentIndex = loans?[loanIndex].payments.firstIndex(where: { $0.id == id }) else { return false }
        loans?[loanIndex].payments.remove(at: paymentIndex)
        return true
    }

    func proposedExpenseAmount(for loanID: String, in month: String) -> Int? {
        guard months.contains(month), let loan = allLoans.first(where: { $0.id == loanID }),
              loan.linkedExpenseID != nil else { return nil }
        if loan.payments.contains(where: { $0.month == month }) {
            return loan.cashPaid(in: month)
        }
        if let scheduled = loan.scheduledCash(in: month) { return scheduled }
        return loan.monthlyInstallment > 0 ? loan.monthlyInstallment : nil
    }

    @discardableResult
    mutating func syncLoanExpense(for loanID: String, in month: String) -> Bool {
        guard let linkedID = allLoans.first(where: { $0.id == loanID })?.linkedExpenseID,
              let amount = proposedExpenseAmount(for: loanID, in: month),
              let index = entries.firstIndex(where: { $0.id == linkedID }) else { return false }
        entries[index].amounts[month] = amount
        entries[index].removedMonths?.remove(month)
        return true
    }
}
