import Foundation
import PDFKit
import Testing
@testable import MyWallet

private func pdfSummary(rows: Int, opening: Int = 12_345_67) throws -> CashReportSummary {
    var document = MoneyMapFile.emptyDocument(month: "2026-12")
    let added = document.addCashReport(month: "2026-11", openingBalanceCents: opening)
    #expect(added)
    for index in 0..<rows {
        let entry = CashReportEntry(id: "e\(index)", date: String(format: "2026-11-%02d", index % 28 + 1),
                                    documentNumber: "FA/2026/\(1000 + index)", counterparty: "Testpol Sp. z o.o.",
                                    description: "Zakup biurowy", costType: "Materiały", incomeCents: 0, expenseCents: 30_00)
        let saved = document.upsertCashReportEntry(entry, month: "2026-11")
        #expect(saved)
    }
    return try #require(document.cashReportSummary(month: "2026-11"))
}

private let pdfCompany = CompanyDetails(legalName: "Przykład Sp. z o.o.", address: "ul. Testowa 1, Warszawa",
                                        taxID: "1234567890")

@Test func amountsUseTheSheetFormat() {
    #expect(CashReportFormat.amount(12_345_67) == "12.345,67 PLN")
    #expect(CashReportFormat.amount(30_00) == "30,00 PLN")
    #expect(CashReportFormat.amount(0) == "0,00 PLN")
    #expect(CashReportFormat.amount(-30_00) == "(30,00 PLN)")
    #expect(CashReportFormat.amount(1_234_567_89) == "1.234.567,89 PLN")
}

@Test @MainActor func pdfContainsHeaderRowsAndSummary() throws {
    let summary = try pdfSummary(rows: 1)
    let data = CashReportPDF.data(summary: summary, company: pdfCompany, companyName: "Spółka")
    let pdf = try #require(PDFDocument(data: data))
    #expect(pdf.pageCount == 1)
    let text = try #require(pdf.string)
    for needle in ["Raport kasowy nr", "11/2026", "1234567890", "Testpol", "z przeniesienia", "Razem obroty",
                   "12.315,67 PLN", "01.11.2026 – 30.11.2026"] {
        #expect(text.contains(needle), "missing \(needle)")
    }
    #expect(CashReportPDF.fileName(for: summary.report) == "Raport kasowy 11-2026.pdf")
}

@Test @MainActor func longReportsSpanPagesWithRepeatedHeader() throws {
    let summary = try pdfSummary(rows: 60)
    let pdf = try #require(PDFDocument(data: CashReportPDF.data(summary: summary, company: nil, companyName: "Spółka")))
    #expect(pdf.pageCount == 3)
    for index in 0..<pdf.pageCount {
        let text = pdf.page(at: index)?.string ?? ""
        #expect(text.contains("Nr dokumentu"))
        #expect(text.contains("Strona \(index + 1) z 3"))
        #expect(text.contains("Razem obroty") == (index == 2))
    }
}

@Test @MainActor func longTextIsWrappedNotCut() throws {
    var document = MoneyMapFile.emptyDocument(month: "2026-12")
    let added = document.addCashReport(month: "2026-11", openingBalanceCents: 100_00)
    #expect(added)
    let counterparty = "Przedsiębiorstwo Handlowo-Usługowe Kowalski Sp. z o.o."
    let description = "Zakup materiałów biurowych i środków czystości do biura w Warszawie"
    for index in 0..<40 {
        let saved = document.upsertCashReportEntry(CashReportEntry(
            id: "e\(index)", date: "2026-11-16", documentNumber: "FA/2026/\(index)", counterparty: counterparty,
            description: description, costType: "Materiały biurowe i środki czystości", incomeCents: 0,
            expenseCents: 1_00), month: "2026-11")
        #expect(saved)
    }
    let summary = try #require(document.cashReportSummary(month: "2026-11"))
    let pdf = try #require(PDFDocument(data: CashReportPDF.data(summary: summary, company: nil, companyName: "Spółka")))
    let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        .replacingOccurrences(of: "\n", with: " ")
    #expect(text.contains("Kowalski Sp. z o.o."))
    #expect(text.contains("do biura w Warszawie"))
    for index in 0..<40 { #expect(text.contains("FA/2026/\(index) ")) }
    #expect(pdf.page(at: pdf.pageCount - 1)?.string?.contains("Razem obroty") == true)
}
