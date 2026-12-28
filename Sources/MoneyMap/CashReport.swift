import Foundation

/// Header data of a limited company printed on its cash report.
struct CompanyDetails: Codable, Equatable {
    var legalName: String
    var address: String
    var taxID: String

    var isValid: Bool {
        let digits = taxID.filter { $0 != " " && $0 != "-" }
        return !legalName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (digits.isEmpty || (digits.count == 10 && digits.allSatisfy(\.isNumber)))
    }
}

/// One cash operation of a company's cash report: exactly one of income or expense is positive.
struct CashReportEntry: Codable, Equatable, Identifiable {
    var id: String
    var date: String
    var documentNumber: String
    var counterparty: String
    var description: String
    var costType: String
    var incomeCents: Int
    var expenseCents: Int

    var changeCents: Int { incomeCents - expenseCents }

    func isValid(in month: String) -> Bool {
        guard !id.isEmpty, date.count == 10, date.hasPrefix(month + "-"),
              let day = Int(date.suffix(2)), day >= 1, day <= TaxMonth.lastDay(of: month),
              incomeCents >= 0, expenseCents >= 0, (incomeCents > 0) != (expenseCents > 0) else { return false }
        return true
    }
}

/// A monthly cash report. Only the first report carries an opening balance; later ones carry over.
struct CashReport: Codable, Equatable, Identifiable {
    var month: String
    var openingBalanceCents: Int?
    var entries: [CashReportEntry]

    var id: String { month }
    var number: String { "\(month.suffix(2))/\(month.prefix(4))" }
    var periodTitle: String {
        let suffix = "\(month.suffix(2)).\(month.prefix(4))"
        return String(format: "01.%@ – %02d.%@", suffix, TaxMonth.lastDay(of: month), suffix)
    }

    /// Entries by date; entries of the same day keep the order they were added in.
    var orderedEntries: [CashReportEntry] {
        entries.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element)
    }
}

struct CashReportRow: Identifiable {
    var lp: Int
    var entry: CashReportEntry
    var balanceCents: Int
    var id: String { entry.id }
}

struct CashReportSummary {
    var report: CashReport
    var carriedOverCents: Int
    var rows: [CashReportRow]
    var incomeCents: Int
    var expenseCents: Int
    var closingCents: Int
    /// Both sides of the sheet's "Razem": carried over + income == expense + closing.
    var totalCents: Int { carriedOverCents + incomeCents }
}

extension BudgetDocument {
    var allCashReports: [CashReport] { (cashReports ?? []).sorted { $0.month < $1.month } }

    var hasValidCashReports: Bool {
        let reports = allCashReports
        for (index, report) in reports.enumerated() {
            guard TaxMonth.isValid(report.month),
                  (index == 0) == (report.openingBalanceCents != nil),
                  Set(report.entries.map(\.id)).count == report.entries.count,
                  report.entries.allSatisfy({ $0.isValid(in: report.month) }) else { return false }
            if index > 0, TaxMonth.adding(1, to: reports[index - 1].month) != report.month { return false }
        }
        return true
    }

    var nextCashReportMonth: String? {
        allCashReports.last.flatMap { TaxMonth.adding(1, to: $0.month) }
    }

    func cashReportSummary(month: String) -> CashReportSummary? {
        let reports = allCashReports
        guard let index = reports.firstIndex(where: { $0.month == month }) else { return nil }
        let carried = (reports.first?.openingBalanceCents ?? 0)
            + reports[..<index].flatMap(\.entries).reduce(0) { $0 + $1.changeCents }
        var balance = carried
        let rows = reports[index].orderedEntries.enumerated().map { offset, entry in
            balance += entry.changeCents
            return CashReportRow(lp: offset + 1, entry: entry, balanceCents: balance)
        }
        let entries = reports[index].entries
        return CashReportSummary(report: reports[index], carriedOverCents: carried, rows: rows,
                                 incomeCents: entries.reduce(0) { $0 + $1.incomeCents },
                                 expenseCents: entries.reduce(0) { $0 + $1.expenseCents },
                                 closingCents: balance)
    }

    /// Reports whose balances change when the report of `month` changes.
    func cashReportsAffected(byChangeIn month: String) -> [CashReport] {
        allCashReports.filter { $0.month > month }
    }

    /// Cash in the register after all operations dated up to `date`; nil before the first report's month.
    func cashRegisterBalance(asOf date: String) -> Int? {
        let reports = allCashReports
        guard let first = reports.first, date >= first.month + "-01" else { return nil }
        return (first.openingBalanceCents ?? 0)
            + reports.flatMap(\.entries).filter { $0.date <= date }.reduce(0) { $0 + $1.changeCents }
    }

    var cashCostTypes: [String] {
        Set(allCashReports.flatMap(\.entries).map { $0.costType.trimmingCharacters(in: .whitespacesAndNewlines) })
            .filter { !$0.isEmpty }.sorted()
    }

    /// Adds the first report (with an opening balance) or the report of the next month (without one).
    mutating func addCashReport(month: String, openingBalanceCents: Int?) -> Bool {
        if let next = nextCashReportMonth {
            guard month == next, openingBalanceCents == nil else { return false }
        } else {
            guard TaxMonth.isValid(month), openingBalanceCents != nil else { return false }
        }
        return changeCashReports { $0.append(CashReport(month: month, openingBalanceCents: openingBalanceCents, entries: [])) }
    }

    mutating func removeLastCashReport() -> Bool {
        guard let last = allCashReports.last else { return false }
        return changeCashReports { $0.removeAll { $0.month == last.month } }
    }

    mutating func upsertCashReportEntry(_ entry: CashReportEntry, month: String) -> Bool {
        guard entry.isValid(in: month) else { return false }
        return changeCashReports { reports in
            guard let index = reports.firstIndex(where: { $0.month == month }) else { return false }
            if let position = reports[index].entries.firstIndex(where: { $0.id == entry.id }) {
                reports[index].entries[position] = entry
            } else {
                reports[index].entries.append(entry)
            }
            return true
        }
    }

    mutating func removeCashReportEntry(id: String, month: String) -> Bool {
        changeCashReports { reports in
            guard let index = reports.firstIndex(where: { $0.month == month }),
                  reports[index].entries.contains(where: { $0.id == id }) else { return false }
            reports[index].entries.removeAll { $0.id == id }
            return true
        }
    }

    mutating func setCashOpeningBalance(_ cents: Int) -> Bool {
        guard let first = allCashReports.first else { return false }
        return changeCashReports { reports in
            guard let index = reports.firstIndex(where: { $0.month == first.month }) else { return false }
            reports[index].openingBalanceCents = cents
            return true
        }
    }

    private mutating func changeCashReports(_ change: (inout [CashReport]) -> Bool) -> Bool {
        var reports = allCashReports
        guard change(&reports) else { return false }
        var candidate = self
        candidate.cashReports = reports.isEmpty ? nil : reports.sorted { $0.month < $1.month }
        guard candidate.hasValidCashReports else { return false }
        self = candidate
        return true
    }

    private mutating func changeCashReports(_ change: (inout [CashReport]) -> Void) -> Bool {
        changeCashReports { reports -> Bool in change(&reports); return true }
    }
}
