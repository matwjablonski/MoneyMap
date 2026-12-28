import Foundation
import Testing
@testable import MoneyMap

private func cashEntry(_ id: String, _ date: String, income: Int = 0, expense: Int = 0,
                       number: String = "FA/1", counterparty: String = "Firma testowa",
                       description: String = "Zakup", costType: String = "") -> CashReportEntry {
    CashReportEntry(id: id, date: date, documentNumber: number, counterparty: counterparty,
                    description: description, costType: costType, incomeCents: income, expenseCents: expense)
}

private func cashDocument(_ months: [String], opening: Int = 100_00) -> BudgetDocument {
    var document = MoneyMapFile.emptyDocument(month: "2026-12")
    for (index, month) in months.enumerated() {
        let added = document.addCashReport(month: month, openingBalanceCents: index == 0 ? opening : nil)
        #expect(added)
    }
    return document
}

@Test func summaryMatchesTheSheetExample() throws {
    var document = cashDocument(["2026-11"], opening: 12_345_67)
    let saved = document.upsertCashReportEntry(cashEntry("e1", "2026-11-16", expense: 30_00), month: "2026-11")
    #expect(saved)
    let summary = try #require(document.cashReportSummary(month: "2026-11"))
    #expect(summary.rows.map(\.balanceCents) == [12_315_67])
    #expect(summary.carriedOverCents == 12_345_67)
    #expect(summary.incomeCents == 0)
    #expect(summary.expenseCents == 30_00)
    #expect(summary.closingCents == 12_315_67)
    #expect(summary.totalCents == 12_345_67)
    #expect(summary.report.number == "11/2026")
    #expect(summary.report.periodTitle == "01.11.2026 – 30.11.2026")
}

@Test func carriedOverBalanceFollowsThePreviousReport() throws {
    var document = cashDocument(["2026-10", "2026-11"])
    let first = document.upsertCashReportEntry(cashEntry("e1", "2026-10-05", income: 50_00), month: "2026-10")
    #expect(first)
    #expect(document.cashReportSummary(month: "2026-11")?.carriedOverCents == 150_00)
    let edited = document.upsertCashReportEntry(cashEntry("e1", "2026-10-05", income: 70_00), month: "2026-10")
    #expect(edited)
    #expect(document.cashReportSummary(month: "2026-11")?.carriedOverCents == 170_00)
}

@Test func rowsAreOrderedByDateThenInsertion() throws {
    var document = cashDocument(["2026-11"])
    for item in [cashEntry("b", "2026-11-20", expense: 1_00), cashEntry("a", "2026-11-03", expense: 2_00),
                 cashEntry("c", "2026-11-20", income: 3_00)] {
        let saved = document.upsertCashReportEntry(item, month: "2026-11")
        #expect(saved)
    }
    let summary = try #require(document.cashReportSummary(month: "2026-11"))
    #expect(summary.rows.map(\.entry.id) == ["a", "b", "c"])
    #expect(summary.rows.map(\.lp) == [1, 2, 3])
    #expect(summary.rows.map(\.balanceCents) == [98_00, 97_00, 100_00])
}

@Test func invalidEntriesAreRejected() {
    var document = cashDocument(["2026-11"])
    let before = document
    let candidates = [
        cashEntry("x", "2026-12-01", expense: 1_00),
        cashEntry("x", "2026-11-02", income: 1_00, expense: 1_00),
        cashEntry("x", "2026-11-02"),
        cashEntry("x", "2026-11-02", expense: -1_00),
        cashEntry("x", "2026-11-31", expense: 1_00),
    ]
    for candidate in candidates {
        let saved = document.upsertCashReportEntry(candidate, month: "2026-11")
        #expect(!saved)
    }
    let missing = document.upsertCashReportEntry(cashEntry("x", "2026-10-02", expense: 1_00), month: "2026-10")
    #expect(!missing)
    #expect(document.cashReports == before.cashReports)
}

@Test func reportsFormAGaplessSequence() {
    var document = cashDocument(["2026-10"])
    #expect(document.nextCashReportMonth == "2026-11")
    let gap = document.addCashReport(month: "2026-12", openingBalanceCents: nil)
    #expect(!gap)
    let withOpening = document.addCashReport(month: "2026-11", openingBalanceCents: 5_00)
    #expect(!withOpening)
    let next = document.addCashReport(month: "2026-11", openingBalanceCents: nil)
    #expect(next)
    let removed = document.removeLastCashReport()
    #expect(removed)
    #expect(document.allCashReports.map(\.month) == ["2026-10"])
    var empty = MoneyMapFile.emptyDocument(month: "2026-12")
    #expect(empty.nextCashReportMonth == nil)
    let noOpening = empty.addCashReport(month: "2026-10", openingBalanceCents: nil)
    #expect(!noOpening)
    #expect(empty.hasValidCashReports)
}

@Test func affectedReportsListLaterMonths() {
    let document = cashDocument(["2026-10", "2026-11", "2026-12"])
    #expect(document.cashReportsAffected(byChangeIn: "2026-10").map(\.number) == ["11/2026", "12/2026"])
    #expect(document.cashReportsAffected(byChangeIn: "2026-12").isEmpty)
}

@Test func cashRegisterBalanceAsOfDate() {
    var document = cashDocument(["2026-10", "2026-11"])
    for (id, date, month, amount) in [("a", "2026-10-15", "2026-10", 10_00), ("b", "2026-11-05", "2026-11", 20_00),
                                      ("c", "2026-11-20", "2026-11", 40_00)] {
        let saved = document.upsertCashReportEntry(cashEntry(id, date, expense: amount), month: month)
        #expect(saved)
    }
    #expect(document.cashRegisterBalance(asOf: "2026-09-30") == nil)
    #expect(document.cashRegisterBalance(asOf: "2026-10-01") == 100_00)
    #expect(document.cashRegisterBalance(asOf: "2026-11-10") == 70_00)
    #expect(document.cashRegisterBalance(asOf: "2027-03-01") == 30_00)
    #expect(MoneyMapFile.emptyDocument(month: "2026-12").cashRegisterBalance(asOf: "2026-11-10") == nil)
}

@Test func negativeBalanceIsAllowed() {
    var document = cashDocument(["2026-11"], opening: 10_00)
    let saved = document.upsertCashReportEntry(cashEntry("e", "2026-11-02", expense: 40_00), month: "2026-11")
    #expect(saved)
    #expect(document.cashReportSummary(month: "2026-11")?.closingCents == -30_00)
}

@Test func openingBalanceAndCostTypes() {
    var document = cashDocument(["2026-10", "2026-11"])
    let changed = document.setCashOpeningBalance(200_00)
    #expect(changed)
    #expect(document.cashReportSummary(month: "2026-11")?.carriedOverCents == 200_00)
    for (id, type) in [("a", "Materiały"), ("b", ""), ("c", "Biuro"), ("d", "Materiały")] {
        let saved = document.upsertCashReportEntry(cashEntry(id, "2026-11-02", expense: 1_00, costType: type), month: "2026-11")
        #expect(saved)
    }
    #expect(document.cashCostTypes == ["Biuro", "Materiały"])
    let removed = document.removeCashReportEntry(id: "a", month: "2026-11")
    #expect(removed)
    #expect(document.cashReportSummary(month: "2026-11")?.rows.count == 3)
}

private let cashAsOf = ISO8601DateFormatter().date(from: "2026-11-30T12:00:00Z")!

@Test func overviewCashIncludesTheCashRegister() {
    let document = cashDocument(["2026-11"], opening: 500_00)
    let snapshot = OverviewFinanceSnapshot(document: document, asOf: cashAsOf)
    #expect(snapshot.assets.first { $0.id == "cash" }?.valueCents == 500_00)
}

@Test func negativeCashRegisterCountsAsZero() {
    var document = cashDocument(["2026-11"], opening: 10_00)
    let saved = document.upsertCashReportEntry(cashEntry("e", "2026-11-02", expense: 40_00), month: "2026-11")
    #expect(saved)
    let snapshot = OverviewFinanceSnapshot(document: document, asOf: cashAsOf)
    #expect(snapshot.assets.first { $0.id == "cash" }?.valueCents ?? 0 == 0)
    let family = FamilyBalanceSnapshot(document: document, asOf: cashAsOf)
    #expect(family.items.first { $0.id == "cash-register" }?.valueCents == 0)
}

@Test func familyBalanceListsTheCashRegister() {
    let document = cashDocument(["2026-11"], opening: 500_00)
    let family = FamilyBalanceSnapshot(document: document, asOf: cashAsOf)
    let item = family.items.first { $0.id == "cash-register" }
    #expect(item?.name == "PLN · Kasa (raport kasowy)")
    #expect(item?.valueCents == 500_00)
    let none = FamilyBalanceSnapshot(document: MoneyMapFile.emptyDocument(month: "2026-11"), asOf: cashAsOf)
    #expect(!none.items.contains { $0.id == "cash-register" })
}
