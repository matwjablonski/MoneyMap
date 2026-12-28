import Foundation

/// One tax cell group of one period from the user's tax sheet.
struct TaxSheetRow: Equatable {
    var column: String
    var month: String
    var amountCents: Int?
    var status: TaxPaymentStatus
    var dueDate: String?
    var paidDate: String?
}

/// An amount cell the parser could not read; it is not imported.
struct TaxSheetUnreadAmount: Hashable {
    /// Line number in the file, counted from 1.
    var line: Int
    var column: String
    var month: String
    var text: String
}

struct TaxSheet: Equatable {
    var rows: [TaxSheetRow] = []
    var unreadAmounts: [TaxSheetUnreadAmount] = []
}

enum TaxSheetError: LocalizedError, Equatable {
    case unrecognizedLayout

    var errorDescription: String? {
        "Nie rozpoznano układu arkusza. Oczekiwano nazw podatków w pierwszym wierszu i kolumn Kwota, Status, Termin płatności, Data płatności."
    }
}

/// Reads the sheet layout: row 1 tax names over groups of four columns (Kwota, Status, Termin płatności,
/// Data płatności), row 2 headers, then one row per period "MM.yyyy"; other rows (such as sums) are ignored.
enum TaxSheetParser {
    static func parse(_ text: String) throws -> TaxSheet {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) } }
        guard lines.count >= 2 else { throw TaxSheetError.unrecognizedLayout }
        let groups = lines[0].enumerated().filter { $0.offset > 0 && !$0.element.isEmpty }
        guard !groups.isEmpty, groups.allSatisfy({ index, _ in
            lines[1].count > index + 3 && lines[1][index].lowercased() == "kwota"
        }) else { throw TaxSheetError.unrecognizedLayout }

        var sheet = TaxSheet()
        for (lineIndex, cells) in lines.enumerated().dropFirst(2) {
            guard let first = cells.first, let month = month(first) else { continue }
            // A row may end early; its missing cells are blank.
            let cells = cells + Array(repeating: "", count: max(0, lines[1].count - cells.count))
            for (index, column) in groups {
                guard !isEmptyAmount(cells[index]) else { continue }
                guard let amount = amount(cells[index]) else {
                    sheet.unreadAmounts.append(TaxSheetUnreadAmount(line: lineIndex + 1, column: column, month: month,
                                                                    text: cells[index]))
                    continue
                }
                let due = date(cells[index + 2])
                if amount == 0 && due == nil { continue }
                let status: TaxPaymentStatus = switch cells[index + 1].lowercased() {
                case "zapłacono": .paid
                case "umorzono": .remitted
                default: .due
                }
                sheet.rows.append(TaxSheetRow(column: column, month: month, amountCents: amount, status: status,
                                              dueDate: due, paidDate: status == .due ? nil : date(cells[index + 3])))
            }
        }
        return sheet
    }

    /// "05.2026" or "5.2026" → "2026-05".
    static func month(_ text: String) -> String? {
        let parts = text.split(separator: ".")
        guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 4 else { return nil }
        let value = "\(parts[1])-\(parts[0].count == 1 ? "0" : "")\(parts[0])"
        return TaxMonth.isValid(value) ? value : nil
    }

    private static func withoutCurrency(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s*(PLN|zł)\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
    }

    /// A cell without an amount: blank or a dash, with or without the currency.
    static func isEmptyAmount(_ text: String) -> Bool { ["", "-", "–", "—"].contains(withoutCurrency(text)) }

    /// "1.234,56 PLN", "1 234,56" or "1234,56" → 123456. Anything else is nil rather than a guess: other
    /// separators, more than two decimals, negative amounts and amounts over `Money.maxCents`.
    static func amount(_ text: String) -> Int? {
        let value = withoutCurrency(text)
        guard value.range(of: #"^([0-9]+|[0-9]{1,3}(\.[0-9]{3})+|[0-9]{1,3}(\s[0-9]{3})+)(,[0-9]{1,2})?$"#,
                          options: .regularExpression) != nil else { return nil }
        let digits = value.filter { $0 != "." && !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
        // `Decimal` can wrap around on very long numbers, so limit the length before converting.
        guard digits.count <= 20, let decimal = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")),
              decimal * 100 <= Decimal(Money.maxCents) else { return nil }
        return NSDecimalNumber(decimal: decimal * 100).intValue
    }

    /// "20.06.2026" or "2026-06-20" → "2026-06-20"; anything else (e.g. "nie dotyczy") → nil.
    static func date(_ text: String) -> String? {
        let parts = text.split(separator: ".")
        let value = parts.count == 3 && parts[0].count == 2 && parts[1].count == 2 && parts[2].count == 4
            ? "\(parts[2])-\(parts[1])-\(parts[0])" : text
        return TaxCalendar.date(value) != nil ? value : nil
    }
}

struct TaxDateCorrection: Identifiable, Equatable {
    enum Field: Equatable { case dueDate, paidDate }

    var id: String
    var paymentID: String
    var field: Field
    var original: String
    var suggested: String
    var isAccepted: Bool = true
}

struct TaxImportPlan: Equatable {
    var newTaxes: [TaxObligation] = []
    var payments: [TaxPayment] = []
    /// Imported payments whose period overlaps an existing payment of the same tax.
    var conflictingPaymentIDs: Set<String> = []
    var corrections: [TaxDateCorrection] = []
    /// Amount cells left out because they could not be read, shown in the preview.
    var unreadAmounts: [TaxSheetUnreadAmount] = []
}

enum TaxImportPlanner {
    static func kind(for column: String, contextKind: FinanceContextKind) -> TaxKind {
        switch column.uppercased() {
        case "CIT": .citAdvance
        case "PIT":
            switch contextKind {
            case .personal: .pitAnnual
            case .soleProprietorship: .pitAdvance
            case .limitedCompany: .pitPayer
            }
        case "VAT": .vat
        case "ZUS": .zus
        default: .other
        }
    }

    static func plan(rows: [TaxSheetRow], unreadAmounts: [TaxSheetUnreadAmount] = [], document: BudgetDocument,
                     contextKind: FinanceContextKind, newID: () -> String = { UUID().uuidString }) -> TaxImportPlan {
        var plan = TaxImportPlan()
        plan.unreadAmounts = unreadAmounts
        var columns: [String] = []
        for row in rows where !columns.contains(row.column) { columns.append(row.column) }

        for column in columns {
            let columnRows = rows.filter { $0.column == column && $0.amountCents != nil }
                .sorted { $0.month < $1.month }
            guard !columnRows.isEmpty else { continue }
            let kind = kind(for: column, contextKind: contextKind)
            let existing = document.allTaxes.first {
                $0.kind == kind && (kind != .other || $0.name.caseInsensitiveCompare(column) == .orderedSame)
            }
            var tax = existing ?? TaxObligation.make(kind: kind, contextKind: contextKind, startPeriod: columnRows[0].month,
                                                     name: kind == .other ? column : nil, id: newID())
            // Months with an unreadable amount still count when telling monthly from quarterly payments;
            // zeros and notes such as "nie dotyczy" are not payments.
            let unreadMonths = unreadAmounts.filter { cell in
                cell.column == column && cell.text.contains { ("1"..."9").contains($0) }
            }.map(\.month)
            let known = Set(columnRows.map(\.month) + unreadMonths)
                .map { TaxMonth.index($0)! }.sorted()
            func period(endingIn month: Int) -> TaxPeriod {
                let previous = known.last { $0 < month }
                let next = known.first { $0 > month }
                let isQuarter = month % 3 == 2 &&
                    (previous.map { month - $0 == 3 } ?? next.map { $0 - month == 3 } ?? false)
                return TaxPeriod(start: TaxMonth.month(isQuarter ? month - 2 : month), end: TaxMonth.month(month))
            }
            var payments: [TaxPayment] = []
            for row in columnRows {
                let period = period(endingIn: TaxMonth.index(row.month)!)
                let expected = tax.dueDate(for: period)
                let payment = TaxPayment(id: newID(), taxID: tax.id, periodStart: period.start, periodEnd: period.end,
                                         amountCents: row.amountCents!, dueDate: row.dueDate ?? expected,
                                         status: row.status, paidDate: row.paidDate)
                payments.append(payment)
                plan.corrections += corrections(for: payment, expectedDue: expected, dueFromSheet: row.dueDate != nil)
                if existing != nil, document.taxPayments(for: tax.id).contains(where: {
                    $0.periodStart <= payment.periodEnd && payment.periodStart <= $0.periodEnd
                }) {
                    plan.conflictingPaymentIDs.insert(payment.id)
                }
            }
            if existing == nil {
                tax.frequency = payments.last.map { $0.periodStart == $0.periodEnd ? .monthly : .quarterly } ?? .monthly
                tax.startPeriod = period(endingIn: known[0]).start
                plan.newTaxes.append(tax)
            }
            plan.payments += payments
        }
        return plan
    }

    private static func days(from: String, to: String) -> Int? {
        guard let start = TaxCalendar.date(from), let end = TaxCalendar.date(to) else { return nil }
        return Int((end.timeIntervalSince(start) / 86_400).rounded())
    }

    /// Suggested fixes for dates that look mistyped: a due date far from the rule's date, or a payment
    /// made before the period or more than a week before its end (an early payment at the very end of
    /// the period is plausible and is not flagged).
    private static func corrections(for payment: TaxPayment, expectedDue: String,
                                    dueFromSheet: Bool) -> [TaxDateCorrection] {
        var result: [TaxDateCorrection] = []
        if dueFromSheet, let distance = days(from: expectedDue, to: payment.dueDate), abs(distance) > 183 {
            let suggested = String(expectedDue.prefix(4)) + String(payment.dueDate.suffix(6))
            if TaxCalendar.date(suggested) != nil, suggested != payment.dueDate {
                result.append(TaxDateCorrection(id: "\(payment.id):due", paymentID: payment.id, field: .dueDate,
                                                original: payment.dueDate, suggested: suggested))
            }
        }
        if let paid = payment.paidDate {
            let periodEndDay = "\(payment.periodEnd)-\(String(format: "%02d", TaxMonth.lastDay(of: payment.periodEnd)))"
            var suggested: String?
            if paid < "\(payment.periodStart)-01" {
                suggested = String(payment.dueDate.prefix(4)) + String(paid.suffix(6))
            } else if let early = TaxCalendar.adding(days: -7, to: periodEndDay), paid <= early {
                let dueMonth = String(payment.dueDate.prefix(7))
                let day = min(Int(paid.suffix(2)) ?? 1, TaxMonth.lastDay(of: dueMonth))
                suggested = String(format: "%@-%02d", dueMonth, day)
            }
            if let suggested, TaxCalendar.date(suggested) != nil, suggested != paid {
                result.append(TaxDateCorrection(id: "\(payment.id):paid", paymentID: payment.id, field: .paidDate,
                                                original: paid, suggested: suggested))
            }
        }
        return result
    }
}

extension BudgetDocument {
    /// Adds the plan's new taxes and payments (with accepted corrections). Conflicting payments are skipped,
    /// or replace the overlapping ones when `overwriteConflicts`. Changes nothing and returns false when
    /// the result would not be valid.
    @discardableResult
    mutating func apply(_ plan: TaxImportPlan, overwriteConflicts: Bool) -> Bool {
        var candidate = self
        candidate.taxes = candidate.allTaxes + plan.newTaxes
        var payments = candidate.allTaxPayments
        for var payment in plan.payments {
            for correction in plan.corrections where correction.paymentID == payment.id && correction.isAccepted {
                switch correction.field {
                case .dueDate: payment.dueDate = correction.suggested
                case .paidDate: payment.paidDate = correction.suggested
                }
            }
            if plan.conflictingPaymentIDs.contains(payment.id) {
                guard overwriteConflicts else { continue }
                payments.removeAll {
                    $0.taxID == payment.taxID && $0.periodStart <= payment.periodEnd && payment.periodStart <= $0.periodEnd
                }
            }
            payments.append(payment)
        }
        candidate.taxPayments = payments
        guard candidate.hasValidTaxes else { return false }
        self = candidate
        return true
    }
}
