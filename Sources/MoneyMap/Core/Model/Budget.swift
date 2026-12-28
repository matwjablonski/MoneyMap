import Foundation

enum PaymentStatus: Equatable {
    case paid
    case unpaid
    case noPayment
}

struct BudgetEntry: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var category: String
    var amounts: [String: Int]
    var paid: [String: Bool]
    var removedMonths: Set<String>? = nil
    var plannedLiabilityID: String? = nil
    var plannedInsurancePolicyID: String? = nil
    var plannedTaxPaymentID: String? = nil

    func amount(in month: String) -> Int? { amounts[month] }
    func isPaid(in month: String) -> Bool { paid[month] ?? false }
    func isRemoved(in month: String) -> Bool { removedMonths?.contains(month) ?? false }
    func paymentStatus(in month: String) -> PaymentStatus {
        guard let amount = amount(in: month), amount > 0 else { return .noPayment }
        return isPaid(in: month) ? .paid : .unpaid
    }
}

struct IncomeEntry: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var amounts: [String: Int]
    var removedMonths: Set<String>? = nil
    var isLegacyAggregate: Bool? = nil

    func amount(in month: String) -> Int? { amounts[month] }
    func isRemoved(in month: String) -> Bool { removedMonths?.contains(month) ?? false }
}

struct BudgetDocument: Codable {
    var months: [String]
    var entries: [BudgetEntry]
    var income: [String: Int]
    var reserve: [String: Int]
    var sourceTotals: [String: Int]
    var incomeEntries: [IncomeEntry]? = nil
    var loans: [Loan]? = nil
    var gold: GoldPortfolio? = nil
    var didImportGold: Bool? = nil
    var silver: MetalPortfolio? = nil
    var cryptoAssets: [CryptoAsset]? = nil
    var stockPositions: [StockPosition]? = nil
    var stockInstruments: [StockInstrument]? = nil
    var insurancePolicies: [InsurancePolicy]? = nil
    var acceptedRisks: [AcceptedRisk]? = nil
    var familyMembers: [FamilyMember]? = nil
    var ownershipAssignments: [OwnershipAssignment]? = nil
    var stockAllocationTargets: [StockAllocationTargetPlan]? = nil
    var realEstateProperties: [RealEstateProperty]? = nil
    var movableAssets: [MovableAsset]? = nil
    var householdLiabilities: [HouseholdLiability]? = nil
    var cashPositions: [CashPosition]? = nil
    var cashQuotes: [CashQuote]? = nil
    var cashReports: [CashReport]? = nil
    var investmentIncomeEntries: [InvestmentIncome]? = nil
    var brokerCashAccounts: [BrokerCashAccount]? = nil
    var didImportInvestmentIncome: Bool? = nil
    var priceWatches: [PriceWatch]? = nil
    var portfolioTargets: PortfolioTargetSet? = nil
    var stockAllocationPolicy: StockAllocationPolicy? = nil
    var savingsAccounts: [SavingsAccount]? = nil
    var termDeposits: [TermDeposit]? = nil
    var bondPositions: [BondPosition]? = nil
    /// Imported by hand: WIG closes cannot be downloaded.
    var wigHistory: [PricePoint]? = nil
    var taxes: [TaxObligation]? = nil
    var taxPayments: [TaxPayment]? = nil

    mutating func migrateLegacyIncome() {
        guard incomeEntries == nil else { return }
        incomeEntries = income.isEmpty ? [] : [IncomeEntry(
            id: UUID().uuidString,
            name: "Przychody z arkusza (suma)",
            amounts: income,
            isLegacyAggregate: true
        )]
        income = [:]
    }

    var nextMonth: String? {
        guard let last = months.last else { return nil }
        let parts = last.split(separator: "-")
        guard parts.count == 2, let year = Int(parts[0]), let month = Int(parts[1]),
              parts[0].count == 4, parts[1].count == 2, (1...12).contains(month), year < 9999 else { return nil }
        let next = month == 12 ? String(format: "%04d-01", year + 1) : String(format: "%04d-%02d", year, month + 1)
        return months.contains(next) ? nil : next
    }

    @discardableResult
    mutating func addFirstMonth(_ month: String) -> Bool {
        guard months.isEmpty, month.range(of: #"^\d{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil else {
            return false
        }
        months.append(month)
        return true
    }

    @discardableResult
    mutating func addNextMonth(copyAmounts: Bool, from sourceMonth: String? = nil) -> String? {
        guard let previous = months.last, let next = nextMonth else { return nil }
        let source = sourceMonth ?? previous
        guard !copyAmounts || months.contains(source) else { return nil }
        if incomeEntries == nil { migrateLegacyIncome() }
        months.append(next)
        if copyAmounts {
            for index in entries.indices {
                if let amount = entries[index].amount(in: source) {
                    entries[index].amounts[next] = amount
                    entries[index].paid[next] = false
                }
            }
            for index in (incomeEntries ?? []).indices {
                if let amount = incomeEntries?[index].amount(in: source) {
                    incomeEntries?[index].amounts[next] = amount
                }
            }
            if let amount = reserve[source] { reserve[next] = amount }
        }
        return next
    }

    func totalIncome(in month: String) -> Int? {
        guard let incomeEntries else { return income[month] }
        let amounts = incomeEntries.compactMap { $0.amount(in: month) }
        return amounts.isEmpty ? nil : amounts.reduce(0, +)
    }

    func visibleIncomeEntries(in month: String) -> [IncomeEntry] {
        (incomeEntries ?? []).filter { !$0.isRemoved(in: month) }
    }

    mutating func upsertIncomeEntry(_ entry: IncomeEntry) {
        if incomeEntries == nil { migrateLegacyIncome() }
        if let index = incomeEntries?.firstIndex(where: { $0.id == entry.id }) {
            incomeEntries?[index] = entry
        } else {
            incomeEntries?.append(entry)
        }
    }

    @discardableResult
    mutating func removeIncomeEntry(id: String, from month: String) -> Bool {
        guard months.contains(month),
              let index = incomeEntries?.firstIndex(where: { $0.id == id }),
              incomeEntries?[index].isRemoved(in: month) == false else { return false }
        let removedMonths = (incomeEntries?[index].removedMonths ?? []).union([month])
        incomeEntries?[index].amounts.removeValue(forKey: month)
        incomeEntries?[index].removedMonths = removedMonths
        return true
    }

    @discardableResult
    mutating func markPaid(entryID: String, in month: String) -> Bool {
        guard months.contains(month) else { return false }
        if markPlannedTaxPaymentPaid(entryID: entryID, in: month, today: LoanDates.format(Date())) { return true }
        if markPlannedLiabilityPartPaid(entryID: entryID, in: month) { return true }
        if markPlannedInsurancePremiumPaid(entryID: entryID, in: month) { return true }
        guard
              let index = entries.firstIndex(where: { $0.id == entryID }),
              entries[index].paymentStatus(in: month) == .unpaid else { return false }
        entries[index].paid[month] = true
        return true
    }

    @discardableResult
    mutating func removeEntry(id: String, from month: String) -> Bool {
        guard months.contains(month),
              let index = entries.firstIndex(where: { $0.id == id }),
              !entries[index].isRemoved(in: month) else { return false }
        entries[index].amounts.removeValue(forKey: month)
        entries[index].paid.removeValue(forKey: month)
        entries[index].removedMonths = (entries[index].removedMonths ?? []).union([month])
        return true
    }

    func visibleEntries(in month: String) -> [BudgetEntry] {
        entries.filter { !$0.isRemoved(in: month) } + scheduledLiabilityEntries(in: month)
            + scheduledInsuranceEntries(in: month) + scheduledTaxEntries(in: month)
    }

    func total(in month: String) -> Int {
        visibleEntries(in: month).reduce(0) { $0 + ($1.amount(in: month) ?? 0) }
    }

    func unpaid(in month: String) -> Int {
        visibleEntries(in: month).reduce(0) { result, entry in
            let amount = entry.amount(in: month) ?? 0
            return result + (amount > 0 && !entry.isPaid(in: month) ? amount : 0)
        }
    }

    func total(for category: String, in month: String) -> Int {
        visibleEntries(in: month).filter { $0.category == category }
            .reduce(0) { $0 + ($1.amount(in: month) ?? 0) }
    }

    func balance(in month: String) -> Int? {
        guard let income = totalIncome(in: month) else { return nil }
        return income - total(in: month) - (reserve[month] ?? 0)
    }

    var categories: [String] {
        var result = Set(entries.map(\.category))
        if allHouseholdLiabilities.contains(where: { !$0.installments.isEmpty }) { result.insert("Zobowiązania") }
        if allInsurancePolicies.contains(where: \.hasPremium) { result.insert(InsurancePolicy.premiumCategory) }
        if allTaxPayments.contains(where: \.isExpense) { result.insert(TaxPayment.expenseCategory) }
        return Array(result).sorted()
    }
}
