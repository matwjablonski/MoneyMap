import Foundation

/// Figures behind the summary card of the expenses tab. Always covers the whole month, ignoring table filters.
struct BudgetMonthSummary: Equatable {
    struct Category: Identifiable, Equatable {
        let name: String
        let paidCents: Int
        let unpaidCents: Int

        var id: String { name }
        var totalCents: Int { paidCents + unpaidCents }
    }

    struct MonthTotal: Identifiable, Equatable {
        let month: String
        let totalCents: Int

        var id: String { month }
    }

    let month: String
    let incomeCents: Int?
    let paidCents: Int
    let unpaidCents: Int
    let reserveCents: Int
    let categories: [Category]
    /// Up to six months ending with `month`, oldest first.
    let history: [MonthTotal]
    /// Average of the earlier months in `history` that have any expenses.
    let previousAverageCents: Int?

    var totalCents: Int { paidCents + unpaidCents }
    var remainingCents: Int? { incomeCents.map { $0 - totalCents - reserveCents } }
    /// Nil for a month with no expenses yet, so an empty month is not reported as a saving.
    var differenceFromAverageCents: Int? {
        categories.isEmpty ? nil : previousAverageCents.map { totalCents - $0 }
    }

    init(document: BudgetDocument, month: String) {
        self.month = month
        let entries = document.visibleEntries(in: month)
        categories = Dictionary(grouping: entries, by: \.category).map { name, items in
            var paid = 0, unpaid = 0
            for entry in items {
                let amount = entry.amount(in: month) ?? 0
                if entry.isPaid(in: month) { paid += amount } else { unpaid += amount }
            }
            return Category(name: name, paidCents: paid, unpaidCents: unpaid)
        }
        .filter { $0.totalCents > 0 }
        .sorted { $0.totalCents == $1.totalCents ? $0.name < $1.name : $0.totalCents > $1.totalCents }
        paidCents = categories.reduce(0) { $0 + $1.paidCents }
        unpaidCents = categories.reduce(0) { $0 + $1.unpaidCents }
        incomeCents = document.totalIncome(in: month)
        reserveCents = document.reserve[month] ?? 0
        let history = document.months.filter { $0 <= month }.sorted().suffix(6)
            .map { MonthTotal(month: $0, totalCents: document.total(in: $0)) }
        self.history = history
        let previous = history.filter { $0.month != month && $0.totalCents > 0 }
        previousAverageCents = previous.isEmpty ? nil
            : previous.reduce(0) { $0 + $1.totalCents } / previous.count
    }
}
