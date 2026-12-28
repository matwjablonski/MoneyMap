import Foundation
import Testing
@testable import MyWallet

private let header = ";CIT;;;;PIT;;;;VAT;;;;ZUS;;;;\n" +
    "Okres;Kwota;Status;Termin płatności;Data płatności;Kwota;Status;Termin płatności;Data płatności;" +
    "Kwota;Status;Termin płatności;Data płatności;Kwota;Status;Termin płatności;Data płatności;\n"

/// One sheet line: period, then CIT, PIT, VAT, ZUS groups of four cells, then the row total.
private func line(_ period: String, cit: [String] = ["", "", "", ""], pit: [String] = ["", "", "", ""],
                  vat: [String] = ["", "", "", ""], zus: [String] = ["", "", "", ""]) -> String {
    ([period] + cit + pit + vat + zus + ["0,00 PLN"]).joined(separator: ";") + "\n"
}

private func sheet(_ lines: [String]) -> String {
    header + lines.joined() + "1.234,00 PLN;100,00 PLN;;;;;;;;;;;;;;;;0,00 PLN\n"
}

private func ids() -> () -> String {
    var next = 0
    return { next += 1; return "id\(next)" }
}

@Test func parsesBothDateFormatsAmountsAndStatuses() throws {
    let text = sheet([
        line("12.2018", pit: ["-", "", "", ""]),
        line("05.2026", pit: ["1000,00 PLN", "Zapłacono", "20.06.2026", "18.06.2026"],
             vat: ["0,00 PLN", "Zapłacono", "25.06.2026", "nie dotyczy"]),
        line("03.2020", cit: ["0,00 PLN", "Zapłacono", "2020-04-20", "nie dotyczy"],
             vat: ["0,00 PLN", "Zapłacono", "  ", "nie dotyczy"],
             zus: ["1.200,50 PLN", "Umorzono", "2020-04-15", "2020-05-20"]),
        line("11.2019", cit: ["", "", "2019-12-20", ""], pit: ["700,00 PLN", "", "2019-12-20", ""]),
        line("12.2026"),
    ])
    let rows = try TaxSheetParser.parse(text).rows
    #expect(rows == [
        TaxSheetRow(column: "PIT", month: "2026-05", amountCents: 100_000, status: .paid,
                    dueDate: "2026-06-20", paidDate: "2026-06-18"),
        TaxSheetRow(column: "VAT", month: "2026-05", amountCents: 0, status: .paid,
                    dueDate: "2026-06-25", paidDate: nil),
        TaxSheetRow(column: "CIT", month: "2020-03", amountCents: 0, status: .paid,
                    dueDate: "2020-04-20", paidDate: nil),
        TaxSheetRow(column: "ZUS", month: "2020-03", amountCents: 120_050, status: .remitted,
                    dueDate: "2020-04-15", paidDate: "2020-05-20"),
        TaxSheetRow(column: "PIT", month: "2019-11", amountCents: 70_000, status: .due,
                    dueDate: "2019-12-20", paidDate: nil),
    ])
}

@Test func rejectsAnUnknownLayout() {
    #expect(throws: TaxSheetError.unrecognizedLayout) { try TaxSheetParser.parse("a;b;c\n1;2;3\n") }
    #expect(throws: TaxSheetError.unrecognizedLayout) { try TaxSheetParser.parse("") }
}

@Test func infersQuarterlyVatAndMonthlyPeriods() throws {
    let text = sheet([
        line("04.2019", vat: ["0,00 PLN", "Zapłacono", "", "nie dotyczy"]),
        line("05.2019", vat: ["0,00 PLN", "Zapłacono", "", "nie dotyczy"]),
        line("06.2019", vat: ["6.000,00 PLN", "Zapłacono", "2019-07-25", "2019-07-22"]),
        line("09.2019", vat: ["9.000,00 PLN", "Zapłacono", "2019-10-25", "2019-10-21"],
             zus: ["300,00 PLN", "Zapłacono", "2019-10-15", "2019-10-11"]),
        line("10.2019", zus: ["300,00 PLN", "Zapłacono", "2019-11-15", "2019-11-12"]),
    ])
    let plan = TaxImportPlanner.plan(rows: try TaxSheetParser.parse(text).rows,
                                     document: MoneyMapFile.emptyDocument(month: "2019-12"),
                                     contextKind: .limitedCompany, newID: ids())
    let vat = try #require(plan.newTaxes.first { $0.kind == .vat })
    #expect(vat.frequency == .quarterly)
    #expect(vat.startPeriod == "2019-04")
    let vatPeriods = plan.payments.filter { $0.taxID == vat.id }.map(\.period.title)
    #expect(vatPeriods == ["II kw. 2019", "III kw. 2019"])
    let zus = try #require(plan.newTaxes.first { $0.kind == .zus })
    #expect(zus.frequency == .monthly)
    #expect(zus.dueRule.day == 15)
    #expect(plan.payments.filter { $0.taxID == zus.id }.map(\.periodStart) == ["2019-09", "2019-10"])
    #expect(plan.corrections.isEmpty)
    #expect(plan.conflictingPaymentIDs.isEmpty)
}

@Test func mapsColumnsToContextKinds() throws {
    let rows = try TaxSheetParser.parse(sheet([
        line("05.2026", pit: ["100,00 PLN", "Zapłacono", "2026-06-22", "2026-06-18"],
             zus: ["100,00 PLN", "Zapłacono", "2026-06-22", "2026-06-18"]),
    ])).rows
    var document = MoneyMapFile.emptyDocument(month: "2026-05")
    let zus = TaxObligation.make(kind: .zus, contextKind: .soleProprietorship, startPeriod: "2026-01", id: "zus")
    let added = document.upsertTax(zus)
    #expect(added)
    let jdg = TaxImportPlanner.plan(rows: rows, document: document, contextKind: .soleProprietorship, newID: ids())
    #expect(jdg.newTaxes.map(\.kind) == [.pitAdvance])
    #expect(jdg.payments.contains { $0.taxID == "zus" })
    let company = TaxImportPlanner.plan(rows: rows, document: MoneyMapFile.emptyDocument(month: "2026-05"),
                                        contextKind: .limitedCompany, newID: ids())
    #expect(Set(company.newTaxes.map(\.kind)) == [.pitPayer, .zus])
}

@Test func suggestsYearAndMonthTypos() throws {
    let rows = try TaxSheetParser.parse(sheet([
        line("01.2019", pit: ["200,00 PLN", "Zapłacono", "2019-02-20", "2020-03-06"]),
        line("05.2025", zus: ["2.000,00 PLN", "Zapłacono", "2025-06-16", "2025-05-12"]),
        line("09.2024", zus: ["1.500,00 PLN", "Zapłacono", "2025-10-15", "2024-10-15"]),
        line("08.2026", pit: ["2.100,00 PLN", "Zapłacono", "2026-09-21", "2025-09-17"]),
    ])).rows
    let plan = TaxImportPlanner.plan(rows: rows, document: MoneyMapFile.emptyDocument(month: "2026-05"),
                                     contextKind: .limitedCompany, newID: ids())
    let found = plan.corrections.map { "\($0.field == .dueDate ? "due" : "paid") \($0.original)→\($0.suggested)" }
    #expect(found.sorted() == ["due 2025-10-15→2024-10-15", "paid 2025-05-12→2025-06-12", "paid 2025-09-17→2026-09-17"])
    #expect(plan.corrections.allSatisfy { $0.isAccepted })
}

@Test func acceptedAndRejectedCorrections() throws {
    let rows = try TaxSheetParser.parse(sheet([
        line("09.2024", zus: ["1.500,00 PLN", "Zapłacono", "2025-10-15", "2024-10-15"]),
        line("08.2026", pit: ["2.100,00 PLN", "Zapłacono", "2026-09-21", "2025-09-17"]),
    ])).rows
    var document = MoneyMapFile.emptyDocument(month: "2026-05")
    var plan = TaxImportPlanner.plan(rows: rows, document: document, contextKind: .limitedCompany, newID: ids())
    let rejected = try #require(plan.corrections.firstIndex { $0.field == .paidDate })
    plan.corrections[rejected].isAccepted = false
    let applied = document.apply(plan, overwriteConflicts: false)
    #expect(applied)
    #expect(document.allTaxPayments.map(\.dueDate).contains("2024-10-15"))
    #expect(document.allTaxPayments.compactMap(\.paidDate).contains("2025-09-17"))
    #expect(document.allTaxes.count == 2)
}

@Test func reimportDetectsConflictsAndDoesNotDuplicate() throws {
    let rows = try TaxSheetParser.parse(sheet([
        line("05.2026", pit: ["100,00 PLN", "Zapłacono", "2026-06-22", "2026-06-18"]),
        line("06.2026", pit: ["200,00 PLN", "", "2026-07-20", ""]),
    ])).rows
    var document = MoneyMapFile.emptyDocument(month: "2026-05")
    let first = TaxImportPlanner.plan(rows: rows, document: document, contextKind: .soleProprietorship, newID: ids())
    let applied = document.apply(first, overwriteConflicts: false)
    #expect(applied)
    #expect(document.allTaxPayments.count == 2)

    var changedRows = rows
    changedRows[1].amountCents = 250_00
    let second = TaxImportPlanner.plan(rows: changedRows, document: document, contextKind: .soleProprietorship,
                                       newID: { UUID().uuidString })
    #expect(second.newTaxes.isEmpty)
    #expect(second.conflictingPaymentIDs == Set(second.payments.map(\.id)))
    let kept = document.apply(second, overwriteConflicts: false)
    #expect(kept)
    #expect(document.allTaxPayments.count == 2)
    #expect(document.allTaxPayments.map(\.amountCents).sorted() == [100_00, 200_00])
    let replaced = document.apply(second, overwriteConflicts: true)
    #expect(replaced)
    #expect(document.allTaxPayments.count == 2)
    #expect(document.allTaxPayments.map(\.amountCents).sorted() == [100_00, 250_00])
}

@Test func remittedPaymentsKeepTheirDate() throws {
    var document = MoneyMapFile.emptyDocument(month: "2020-03")
    let rows = try TaxSheetParser.parse(sheet([
        line("03.2020", zus: ["200,50 PLN", "Umorzono", "2020-04-15", "2020-05-20"]),
    ])).rows
    let applied = document.apply(TaxImportPlanner.plan(rows: rows, document: document,
                                                        contextKind: .limitedCompany, newID: ids()),
                                 overwriteConflicts: false)
    #expect(applied)
    #expect(document.allTaxPayments.first?.status == .remitted)
    #expect(document.allTaxPayments.first?.paidDate == "2020-05-20")
}

@Test func earlyPaymentAtTheEndOfThePeriodIsNotFlagged() throws {
    let rows = try TaxSheetParser.parse(sheet([
        line("03.2025", zus: ["1.800,00 PLN", "Zapłacono", "2025-04-15", "2025-03-28"]),
        line("05.2025", zus: ["2.000,00 PLN", "Zapłacono", "2025-06-16", "2025-05-12"]),
    ])).rows
    let plan = TaxImportPlanner.plan(rows: rows, document: MoneyMapFile.emptyDocument(month: "2025-05"),
                                     contextKind: .limitedCompany, newID: ids())
    #expect(plan.corrections.map(\.original) == ["2025-05-12"])
}

@Test func amountsAcceptOnlyThePolishFormat() {
    for (text, cents) in [("1234,56", 123_456), ("1.234,56", 123_456), ("1 234,56 PLN", 123_456),
                          ("1\u{00a0}234\u{00a0}567,8 zł", 123_456_780), ("1.234", 123_400), ("0", 0),
                          ("100.000.000.000,00", Money.maxCents)] {
        #expect(TaxSheetParser.amount(text) == cents, "\(text)")
    }
    for text in ["1 234.56", "1234.56", "12abc", "1½", "-30,00", "(30,00)", "1.23", "1.2345", "1.234 567", "1,234",
                 "100.000.000.000,01", "100000000000000000000", String(repeating: "9", count: 165)] {
        #expect(TaxSheetParser.amount(text) == nil, "\(text)")
    }
}

@Test func unreadableAmountsAreReportedAndNotImported() throws {
    let result = try TaxSheetParser.parse(sheet([
        line("01.2026", pit: ["1 234.56", "Zapłacono", "2026-02-20", "2026-02-19"],
             zus: ["100,00 PLN", "Zapłacono", "2026-02-20", "2026-02-19"]),
        line("02.2026", cit: ["-", "", "", ""], vat: ["-30,00 PLN", "", "", ""], zus: ["- PLN", "", "", ""]),
    ]))
    #expect(result.rows.map(\.amountCents) == [10_000])
    #expect(result.unreadAmounts == [
        TaxSheetUnreadAmount(line: 3, column: "PIT", month: "2026-01", text: "1 234.56"),
        TaxSheetUnreadAmount(line: 4, column: "VAT", month: "2026-02", text: "-30,00 PLN"),
    ])
}

@Test func aSheetWithOnlyUnreadableAmountsStillReportsThem() throws {
    let result = try TaxSheetParser.parse(sheet([line("01.2026", pit: ["12abc", "", "", ""])]))
    #expect(result.rows.isEmpty)
    #expect(result.unreadAmounts.map(\.text) == ["12abc"])
}

@Test func unreadableMonthsNeverTurnAMonthlyTaxIntoAQuarterlyOne() throws {
    func vat(_ month: String, _ amount: String) -> String { line(month, vat: [amount, "Zapłacono", "", ""]) }
    let result = try TaxSheetParser.parse(sheet([
        vat("02.2026", "1 234.56"), vat("03.2026", "100,00"), vat("04.2026", "1 234.56"),
        vat("05.2026", "1 234.56"), vat("06.2026", "200,00"),
    ]))
    let plan = TaxImportPlanner.plan(rows: result.rows, unreadAmounts: result.unreadAmounts,
                                     document: MoneyMapFile.emptyDocument(month: "2026-06"),
                                     contextKind: .limitedCompany, newID: ids())
    #expect(plan.payments.map { "\($0.periodStart)..\($0.periodEnd)" } == ["2026-03..2026-03", "2026-06..2026-06"])
    #expect(plan.newTaxes.map(\.frequency) == [.monthly])
    #expect(plan.newTaxes.map(\.startPeriod) == ["2026-02"])
    #expect(plan.unreadAmounts.count == 3)
}

@Test func anUnreadableQuarterKeepsTheTaxQuarterly() throws {
    let result = try TaxSheetParser.parse(sheet([
        line("03.2026", vat: ["12abc", "", "", ""]), line("06.2026", vat: ["100,00", "", "", ""]),
        line("09.2026", vat: ["200,00", "", "", ""]),
    ]))
    let plan = TaxImportPlanner.plan(rows: result.rows, unreadAmounts: result.unreadAmounts,
                                     document: MoneyMapFile.emptyDocument(month: "2026-09"),
                                     contextKind: .limitedCompany, newID: ids())
    #expect(plan.payments.map(\.periodStart) == ["2026-04", "2026-07"])
    #expect(plan.newTaxes.map(\.frequency) == [.quarterly])
    #expect(plan.newTaxes.map(\.startPeriod) == ["2026-01"])
}

@Test func shortRowsAndOneDigitMonthsAreRead() throws {
    let result = try TaxSheetParser.parse(header + "04.2026;1 234.56;Zapłacono\n5.2026;100,00\n")
    #expect(result.rows.map(\.month) == ["2026-05"])
    #expect(result.unreadAmounts.map(\.month) == ["2026-04"])
}

@Test(arguments: ["–", "—", "nie dotyczy", "0.00"])
func placeholdersInEmptyMonthsKeepTheTaxQuarterly(placeholder: String) throws {
    let result = try TaxSheetParser.parse(sheet([
        line("03.2026", vat: ["100,00", "", "", ""]), line("04.2026", vat: [placeholder, "", "", ""]),
        line("05.2026", vat: [placeholder, "", "", ""]), line("06.2026", vat: ["200,00", "", "", ""]),
    ]))
    let plan = TaxImportPlanner.plan(rows: result.rows, unreadAmounts: result.unreadAmounts,
                                     document: MoneyMapFile.emptyDocument(month: "2026-06"),
                                     contextKind: .limitedCompany, newID: ids())
    #expect(plan.payments.map(\.periodStart) == ["2026-01", "2026-04"])
    #expect(plan.newTaxes.map(\.frequency) == [.quarterly])
    #expect(plan.unreadAmounts.isEmpty == ["–", "—"].contains(placeholder))
}
