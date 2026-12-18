import AppKit
import CoreGraphics
import Foundation
import SwiftUI

/// Amounts and dates written the way the user's cash report sheet writes them.
enum CashReportFormat {
    /// "12.345,67 PLN"; negative amounts in parentheses: "(30,00 PLN)".
    static func amount(_ cents: Int) -> String {
        let value = cents.magnitude
        var digits = String(value / 100)
        var groups: [String] = []
        while digits.count > 3 {
            groups.insert(String(digits.suffix(3)), at: 0)
            digits.removeLast(3)
        }
        groups.insert(digits, at: 0)
        let text = "\(groups.joined(separator: ".")),\(String(format: "%02d", Int(value % 100))) PLN"
        return cents < 0 ? "(\(text))" : text
    }

    /// "2026-11-16" → "16.11.2026".
    static func date(_ text: String) -> String {
        let parts = text.split(separator: "-")
        guard parts.count == 3 else { return text }
        return "\(parts[2]).\(parts[1]).\(parts[0])"
    }
}

/// Renders a cash report as an A4 landscape PDF for the accountant.
@MainActor
enum CashReportPDF {
    static let pageSize = CGSize(width: 842, height: 595)
    /// Height left for table rows on a page, after margins, title, header, column titles and page number.
    static let rowSpace: CGFloat = 595 - 44 - 26 - 66 - 15 - 18
    static let carriedOverHeight: CGFloat = 15
    static let summaryHeight: CGFloat = 6 + 4 * 15

    static func fileName(for report: CashReport) -> String {
        "Raport kasowy \(report.month.suffix(2))-\(report.month.prefix(4)).pdf"
    }

    /// Height of a row whose longest cell wraps to as many lines as it needs.
    static func rowHeight(_ row: CashReportRow) -> CGFloat {
        let entry = row.entry
        let texts = [(entry.documentNumber, 2), (entry.counterparty, 3), (entry.description, 4), (entry.costType, 5)]
        let font = NSFont.systemFont(ofSize: 8)
        let tallest = texts.map { text, column -> CGFloat in
            guard !text.isEmpty else { return 0 }
            return NSAttributedString(string: text, attributes: [.font: font]).boundingRect(
                with: CGSize(width: PDFColumns.widths[column] - 6, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        }.max() ?? 0
        return max(15, ceil(tallest) + 5)
    }

    /// Rows split into pages by their measured height; the summary goes on the last page,
    /// or on a page of its own when it does not fit after the last rows.
    static func pages(_ rows: [CashReportRow]) -> [[CashReportRow]] {
        var pages: [[CashReportRow]] = [[]]
        var used = carriedOverHeight
        for row in rows {
            let height = rowHeight(row)
            if used + height > rowSpace, !pages[pages.count - 1].isEmpty {
                pages.append([])
                used = 0
            }
            pages[pages.count - 1].append(row)
            used += height
        }
        if used + summaryHeight > rowSpace { pages.append([]) }
        return pages
    }

    static func data(summary: CashReportSummary, company: CompanyDetails?, companyName: String) -> Data {
        let output = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        let pages = pages(summary.rows)
        for (index, rows) in pages.enumerated() {
            let page = CashReportPDFPage(summary: summary, company: company, companyName: companyName, rows: rows,
                                         pageNumber: index + 1, pageCount: pages.count)
                .frame(width: pageSize.width, height: pageSize.height)
                .environment(\.colorScheme, .light)
                .environment(\.locale, Locale(identifier: "pl_PL"))
            let renderer = ImageRenderer(content: page)
            renderer.proposedSize = ProposedViewSize(pageSize)
            renderer.render { _, draw in
                context.beginPDFPage(nil)
                draw(context)
                context.endPDFPage()
            }
        }
        context.closePDF()
        return output as Data
    }
}

private enum PDFColumns {
    static let widths: [CGFloat] = [26, 74, 100, 130, 160, 90, 68, 68, 70]
    static let titles = ["Lp", "Data dokumentu", "Nr dokumentu", "Kontrahent", "Opis", "Rodzaj kosztu",
                         "Przychód", "Rozchód", "Stan kasy"]
    static let shade = Color(white: 0.82)
    static let lightShade = Color(white: 0.9)
    static let line = Color(white: 0.55)
}

private struct CashReportPDFPage: View {
    let summary: CashReportSummary
    let company: CompanyDetails?
    let companyName: String
    let rows: [CashReportRow]
    let pageNumber: Int
    let pageCount: Int

    private var isFirst: Bool { pageNumber == 1 }
    private var isLast: Bool { pageNumber == pageCount }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Raport kasowy").font(.system(size: 14)).frame(maxWidth: .infinity).padding(.bottom, 8)
            header
            columnHeader
            if isFirst {
                carriedOver
            }
            ForEach(rows) { row in entryRow(row) }
            if isLast { totals }
            Spacer(minLength: 0)
            Text("Strona \(pageNumber) z \(pageCount)")
                .font(.system(size: 8)).foregroundStyle(.black.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .background(Color.white)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 0) {
                    Text("Raport kasowy nr").frame(width: 190, alignment: .leading)
                    Text(summary.report.number)
                }
                HStack(alignment: .top, spacing: 0) {
                    Text("za okres").frame(width: 190, alignment: .leading)
                    Text(summary.report.periodTitle)
                }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 2) {
                Text(company?.legalName ?? companyName)
                if let address = company?.address, !address.isEmpty { Text(address) }
                if let taxID = company?.taxID, !taxID.isEmpty { Text("NIP \(taxID)") }
            }
            .frame(width: 290, alignment: .leading)
        }
        .font(.system(size: 9, weight: .bold))
        .padding(8)
        .background(PDFColumns.shade)
        .border(PDFColumns.line, width: 0.5)
    }

    private var columnHeader: some View {
        cells(height: 15, PDFColumns.titles.map { ($0, false) }, bold: true)
            .background(PDFColumns.shade)
    }

    private var carriedOver: some View {
        HStack(spacing: 0) {
            Text("z przeniesienia").bold()
                .frame(width: PDFColumns.widths.dropLast().reduce(0, +) - 6, alignment: .trailing)
                .padding(.trailing, 6)
            cell(CashReportFormat.amount(summary.carriedOverCents), width: PDFColumns.widths.last!, trailing: true)
        }
        .font(.system(size: 8))
        .frame(height: 15)
        .background(PDFColumns.lightShade)
        .border(PDFColumns.line, width: 0.5)
    }

    private func entryRow(_ row: CashReportRow) -> some View {
        let entry = row.entry
        return cells(height: CashReportPDF.rowHeight(row), [
            ("\(row.lp)", true), (CashReportFormat.date(entry.date), false), (entry.documentNumber, false),
            (entry.counterparty, false), (entry.description, false), (entry.costType, false),
            (entry.incomeCents > 0 ? CashReportFormat.amount(entry.incomeCents) : "", true),
            (entry.expenseCents > 0 ? CashReportFormat.amount(entry.expenseCents) : "", true),
            (CashReportFormat.amount(row.balanceCents), true),
        ], bold: false)
    }

    private var totals: some View {
        let labelWidth = PDFColumns.widths.prefix(6).reduce(0, +)
        let columnWidth = PDFColumns.widths[6]
        return VStack(spacing: 0) {
            totalRow("Razem obroty", CashReportFormat.amount(summary.incomeCents),
                     CashReportFormat.amount(summary.expenseCents), labelWidth, columnWidth)
            totalRow("Stan kasy poprzedni", CashReportFormat.amount(summary.carriedOverCents), "", labelWidth, columnWidth)
            totalRow("Stan kasy obecny", "", CashReportFormat.amount(summary.closingCents), labelWidth, columnWidth)
            totalRow("Razem", CashReportFormat.amount(summary.totalCents),
                     CashReportFormat.amount(summary.totalCents), labelWidth, columnWidth)
        }
        .padding(.top, 6)
    }

    private func totalRow(_ label: String, _ income: String, _ expense: String,
                          _ labelWidth: CGFloat, _ columnWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text(label).bold().frame(width: labelWidth - 8, alignment: .trailing).padding(.trailing, 8)
            cell(income, width: columnWidth, trailing: true).bold()
                .background(income.isEmpty ? Color(white: 0.4) : Color.clear)
            cell(expense, width: columnWidth, trailing: true).bold()
                .background(expense.isEmpty ? Color(white: 0.4) : Color.clear)
        }
        .font(.system(size: 8))
        .frame(height: 15)
    }

    private func cells(height: CGFloat, _ values: [(String, Bool)], bold: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                Text(value.0)
                    .lineLimit(bold ? 1 : nil)
                    .minimumScaleFactor(bold ? 0.7 : 1)
                    .fixedSize(horizontal: false, vertical: !bold)
                    .multilineTextAlignment(value.1 ? .trailing : .leading)
                    .padding(.horizontal, 3)
                    .padding(.top, 2.5)
                    .frame(width: PDFColumns.widths[index], height: height,
                           alignment: value.1 ? .topTrailing : .topLeading)
                    .border(PDFColumns.line, width: 0.5)
            }
        }
        .font(.system(size: 8, weight: bold ? .bold : .regular))
        .frame(height: height)
    }

    private func cell(_ text: String, width: CGFloat, trailing: Bool) -> some View {
        Text(text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 3)
            .frame(width: width, height: 15, alignment: trailing ? .trailing : .leading)
            .border(PDFColumns.line, width: 0.5)
    }
}
