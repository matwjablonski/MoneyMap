import Foundation

/// Paid amount of one tax within a year.
struct TaxPaidTotal: Equatable {
    var taxID: String
    var cents: Int
    var count: Int
}

/// Paid taxes of one year, counted by the year in which the paid period ends.
struct TaxYearSummary: Equatable, Identifiable {
    var year: String
    var totals: [TaxPaidTotal]
    var id: String { year }
    var totalCents: Int { totals.reduce(0) { $0 + $1.cents } }
}

extension BudgetDocument {
    /// Paid payments with a positive amount, grouped by the year of their period's end. Years ascend;
    /// within a year taxes follow their order in the settings and taxes with nothing paid are left out.
    func paidTaxSummaries() -> [TaxYearSummary] {
        let order = Dictionary(uniqueKeysWithValues: allTaxes.enumerated().map { ($1.id, $0) })
        let paid = allTaxPayments.filter { $0.status == .paid && $0.amountCents > 0 }
        return Dictionary(grouping: paid) { String($0.periodEnd.prefix(4)) }
            .map { year, payments in
                let totals = Dictionary(grouping: payments, by: \.taxID)
                    .map { TaxPaidTotal(taxID: $0.key, cents: $0.value.reduce(0) { $0 + $1.amountCents }, count: $0.value.count) }
                    .sorted { (order[$0.taxID] ?? .max, $0.taxID) < (order[$1.taxID] ?? .max, $1.taxID) }
                return TaxYearSummary(year: year, totals: totals)
            }
            .sorted { $0.year < $1.year }
    }
}
