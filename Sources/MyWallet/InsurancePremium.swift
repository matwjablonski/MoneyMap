import Foundation

extension InsurancePolicy {
    static let premiumCategory = "Ubezpieczenia"

    static func premiumExpenseID(policyID: String, month: String) -> String {
        "planned-insurance:\(policyID):\(month)"
    }

    /// True when the policy can ever produce a monthly premium.
    var hasPremium: Bool {
        if effectiveType == .investment {
            return investment?.years.contains { ($0.monthlyContributionCents ?? 0) > 0 } ?? false
        }
        return (monthlyPremiumCents ?? 0) > 0
    }

    /// Monthly premium due in `month` ("yyyy-MM"), or nil when nothing is due.
    func premiumCents(in month: String) -> Int? {
        guard InsurancePolicy.isValidMonth(month) else { return nil }
        let amount: Int?
        if effectiveType == .investment {
            guard let investment, let start = Self.monthIndex(String(investment.startDate.prefix(7))),
                  let end = Self.monthIndex(String(investment.endDate.prefix(7))),
                  let current = Self.monthIndex(month), start <= end, (start...end).contains(current) else { return nil }
            let year = (current - start) / 12 + 1
            amount = investment.years.first { $0.year == year }?.monthlyContributionCents
        } else {
            if let premiumStartMonth, month < premiumStartMonth { return nil }
            if let premiumEndMonth, month > premiumEndMonth { return nil }
            if effectiveType == .protection {
                guard let premiumStartMonth, let count = protectionPaymentCount,
                      let start = Self.monthIndex(premiumStartMonth), let current = Self.monthIndex(month) else { return nil }
                let interval = (premiumFrequency ?? .monthly).intervalMonths
                guard current >= start, (current - start) % interval == 0,
                      (current - start) / interval < count else { return nil }
            }
            amount = monthlyPremiumCents
        }
        guard let amount, amount > 0 else { return nil }
        return amount
    }

    func premiumEntry(in month: String) -> BudgetEntry? {
        guard let cents = premiumCents(in: month) else { return nil }
        return BudgetEntry(id: Self.premiumExpenseID(policyID: id, month: month),
                           name: "Polisa · \(insurer) · \(policyNumber)",
                           category: Self.premiumCategory, amounts: [month: cents],
                           paid: [month: paidPremiumMonths?.contains(month) ?? false],
                           plannedInsurancePolicyID: id)
    }

    private static func monthIndex(_ text: String) -> Int? {
        guard isValidMonth(text), let year = Int(text.prefix(4)), let month = Int(text.suffix(2)) else { return nil }
        return year * 12 + month - 1
    }
}

extension BudgetDocument {
    func scheduledInsuranceEntries(in month: String) -> [BudgetEntry] {
        guard months.contains(month) else { return [] }
        return allInsurancePolicies.compactMap { $0.premiumEntry(in: month) }.sorted { $0.name < $1.name }
    }

    @discardableResult
    mutating func unmarkPlannedInsurancePremiumPaid(entryID: String, in month: String) -> Bool {
        guard let index = insurancePolicies?.firstIndex(where: {
                  InsurancePolicy.premiumExpenseID(policyID: $0.id, month: month) == entryID
              }),
              insurancePolicies?[index].paidPremiumMonths?.contains(month) == true else { return false }
        insurancePolicies?[index].paidPremiumMonths?.remove(month)
        return true
    }

    @discardableResult
    mutating func markPlannedInsurancePremiumPaid(entryID: String, in month: String) -> Bool {
        guard months.contains(month),
              let index = insurancePolicies?.firstIndex(where: {
                  InsurancePolicy.premiumExpenseID(policyID: $0.id, month: month) == entryID
              }),
              let policy = insurancePolicies?[index], policy.premiumCents(in: month) != nil,
              !(policy.paidPremiumMonths?.contains(month) ?? false) else { return false }
        insurancePolicies?[index].paidPremiumMonths = (policy.paidPremiumMonths ?? []).union([month])
        return true
    }
}
