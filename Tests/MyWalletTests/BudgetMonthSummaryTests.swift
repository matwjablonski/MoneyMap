import Testing
@testable import MyWallet

private func document(income: [String: Int] = [:], reserve: [String: Int] = [:]) -> BudgetDocument {
    let months = (1...8).map { "2026-0\($0)" }
    let rent = Dictionary(uniqueKeysWithValues: months.map { ($0, $0 == "2026-08" ? 300_000 : 200_000) })
    return BudgetDocument(months: months.reversed(), entries: [
        BudgetEntry(id: "rent", name: "Czynsz", category: "Dom", amounts: rent, paid: ["2026-08": true]),
        BudgetEntry(id: "power", name: "Prąd", category: "Dom", amounts: ["2026-08": 40_000], paid: [:]),
        BudgetEntry(id: "food", name: "Zakupy", category: "Jedzenie", amounts: ["2026-08": 100_000], paid: [:]),
        BudgetEntry(id: "empty", name: "Nic", category: "Inne", amounts: [:], paid: [:])
    ], income: income, reserve: reserve, sourceTotals: [:])
}

@Test func monthSummarySplitsCategoriesIntoPaidAndUnpaid() {
    let summary = BudgetMonthSummary(document: document(), month: "2026-08")
    #expect(summary.categories == [
        .init(name: "Dom", paidCents: 300_000, unpaidCents: 40_000),
        .init(name: "Jedzenie", paidCents: 0, unpaidCents: 100_000)
    ])
    #expect(summary.paidCents == 300_000)
    #expect(summary.unpaidCents == 140_000)
}

@Test func monthSummaryComparesWithUpToFivePreviousMonths() {
    let summary = BudgetMonthSummary(document: document(), month: "2026-08")
    #expect(summary.history.map(\.month) == (3...8).map { "2026-0\($0)" })
    #expect(summary.previousAverageCents == 200_000)
    #expect(summary.differenceFromAverageCents == 240_000)

    let first = BudgetMonthSummary(document: document(), month: "2026-01")
    #expect(first.history.map(\.month) == ["2026-01"])
    #expect(first.previousAverageCents == nil)
}

@Test func monthSummaryReportsWhatIsLeftFromIncome() {
    let surplus = BudgetMonthSummary(document: document(income: ["2026-08": 600_000], reserve: ["2026-08": 50_000]),
                                     month: "2026-08")
    #expect(surplus.remainingCents == 110_000)

    let deficit = BudgetMonthSummary(document: document(income: ["2026-08": 400_000]), month: "2026-08")
    #expect(deficit.remainingCents == -40_000)

    #expect(BudgetMonthSummary(document: document(), month: "2026-08").remainingCents == nil)
}

@Test func monthSummaryDoesNotCompareAnEmptyMonthAndSkipsEmptyMonthsInAverage() {
    var data = document()
    data.months += ["2026-09", "2026-10"]
    let empty = BudgetMonthSummary(document: data, month: "2026-09")
    #expect(empty.previousAverageCents != nil)
    #expect(empty.differenceFromAverageCents == nil)

    data.entries.append(BudgetEntry(id: "late", name: "Czynsz", category: "Dom",
                                    amounts: ["2026-10": 100_000], paid: [:]))
    // May-July at 200k, August at 440k; empty September is not counted.
    #expect(BudgetMonthSummary(document: data, month: "2026-10").previousAverageCents == 260_000)
}
