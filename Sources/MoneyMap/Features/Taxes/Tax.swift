import Foundation

enum TaxKind: String, Codable, CaseIterable, Identifiable {
    case pitAdvance, pitPayer, pitAnnual, citAdvance, citAnnual, vat, zus, propertyTax, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pitAdvance: "Zaliczka PIT"
        case .pitPayer: "PIT (płatnik)"
        case .pitAnnual: "PIT roczny"
        case .citAdvance: "Zaliczka CIT"
        case .citAnnual: "CIT roczny"
        case .vat: "VAT"
        case .zus: "ZUS"
        case .propertyTax: "Podatek od nieruchomości"
        case .other: "Inny"
        }
    }

    static func offered(for contextKind: FinanceContextKind) -> [TaxKind] {
        switch contextKind {
        case .personal: [.pitAnnual, .propertyTax, .other]
        case .soleProprietorship: [.pitAdvance, .pitPayer, .pitAnnual, .vat, .zus, .propertyTax, .other]
        case .limitedCompany: [.citAdvance, .citAnnual, .pitPayer, .vat, .zus, .propertyTax, .other]
        }
    }
}

enum TaxFrequency: String, Codable, CaseIterable, Identifiable {
    case monthly, quarterly, annual, installments

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monthly: "Miesięcznie"
        case .quarterly: "Kwartalnie"
        case .annual: "Rocznie"
        case .installments: "Raty w terminach"
        }
    }
}

struct TaxDueRule: Codable, Equatable {
    /// Day of the due month, 1...31 (clamped to the month's length); 0 means the last day of the month.
    var day: Int
    /// Months between the end of the period and the due month, 0...12.
    var monthsAfterPeriodEnd: Int
    /// "MM-dd" dates in each year; only for `.installments`.
    var installmentDates: [String]? = nil
    var shiftsToBusinessDay: Bool = true
}

/// A tax period from `start` to `end` (both "yyyy-MM", inclusive).
struct TaxPeriod: Hashable, Codable {
    var start: String
    var end: String

    var title: String {
        guard let first = TaxMonth.index(start), let last = TaxMonth.index(end) else { return start }
        let year = start.prefix(4)
        if first == last { return "\(start.suffix(2)).\(year)" }
        if last - first == 2, first % 3 == 0 {
            return "\(["I", "II", "III", "IV"][(first % 12) / 3]) kw. \(year)"
        }
        if last - first == 11, first % 12 == 0 { return String(year) }
        return "\(start.suffix(2)).\(year)–\(end.suffix(2)).\(end.prefix(4))"
    }
}

enum TaxMonth {
    /// Months since year 0 for "yyyy-MM".
    static func index(_ month: String) -> Int? {
        let parts = month.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 4, parts[1].count == 2,
              let year = Int(parts[0]), let value = Int(parts[1]), (1...12).contains(value) else { return nil }
        return year * 12 + value - 1
    }

    static func month(_ index: Int) -> String {
        String(format: "%04d-%02d", index / 12, index % 12 + 1)
    }

    static func isValid(_ month: String) -> Bool { index(month) != nil }

    static func adding(_ months: Int, to month: String) -> String? {
        index(month).map { self.month($0 + months) }
    }

    static func lastDay(of month: String) -> Int {
        guard let date = TaxCalendar.date("\(month)-01"),
              let range = TaxCalendar.calendar.range(of: .day, in: .month, for: date) else { return 28 }
        return range.count
    }
}

struct TaxObligation: Identifiable, Codable, Equatable {
    var id: String
    var kind: TaxKind
    var name: String
    var frequency: TaxFrequency
    var dueRule: TaxDueRule
    /// First period month, "yyyy-MM".
    var startPeriod: String
    /// Last period month; nil while the tax still applies.
    var endPeriod: String? = nil

    static let propertyTaxInstallments = ["03-15", "05-15", "09-15", "11-15"]

    static func make(kind: TaxKind, contextKind: FinanceContextKind, frequency: TaxFrequency? = nil,
                     startPeriod: String, name: String? = nil, id: String = UUID().uuidString) -> TaxObligation {
        var defaultFrequency = TaxFrequency.monthly
        var rule = TaxDueRule(day: 20, monthsAfterPeriodEnd: 1)
        switch kind {
        case .pitAdvance, .pitPayer, .citAdvance, .other: break
        case .vat: rule.day = 25
        case .zus: rule.day = contextKind == .limitedCompany ? 15 : 20
        case .pitAnnual:
            defaultFrequency = .annual
            rule = TaxDueRule(day: 30, monthsAfterPeriodEnd: 4)
        case .citAnnual:
            defaultFrequency = .annual
            rule = TaxDueRule(day: 0, monthsAfterPeriodEnd: 3)
        case .propertyTax:
            if contextKind == .limitedCompany {
                rule = TaxDueRule(day: 15, monthsAfterPeriodEnd: 0)
            } else {
                defaultFrequency = .installments
                rule = TaxDueRule(day: 15, monthsAfterPeriodEnd: 0, installmentDates: propertyTaxInstallments)
            }
        }
        let chosen = frequency ?? defaultFrequency
        if chosen == .installments && rule.installmentDates == nil { rule.installmentDates = propertyTaxInstallments }
        if chosen != .installments { rule.installmentDates = nil }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return TaxObligation(id: id, kind: kind, name: trimmed.isEmpty ? kind.title : trimmed,
                             frequency: chosen, dueRule: rule, startPeriod: startPeriod)
    }

    /// Every period of this tax overlapping both `from...through` and `startPeriod...endPeriod`.
    func periods(from: String, through: String) -> [TaxPeriod] {
        guard let lower = TaxMonth.index(from), let upper = TaxMonth.index(through),
              let start = TaxMonth.index(startPeriod), lower <= upper else { return [] }
        let end = endPeriod.flatMap(TaxMonth.index) ?? Int.max
        var result: [TaxPeriod] = []
        for year in (lower / 12)...(upper / 12) {
            let spans: [(Int, Int)]
            switch frequency {
            case .monthly: spans = (0..<12).map { (year * 12 + $0, year * 12 + $0) }
            case .quarterly: spans = stride(from: 0, to: 12, by: 3).map { (year * 12 + $0, year * 12 + $0 + 2) }
            case .annual: spans = [(year * 12, year * 12 + 11)]
            case .installments:
                spans = (dueRule.installmentDates ?? []).compactMap { date in
                    Int(date.prefix(2)).map { (year * 12 + $0 - 1, year * 12 + $0 - 1) }
                }.sorted { $0.0 < $1.0 }
            }
            for (first, last) in spans where last >= lower && first <= upper && last >= start && first <= end {
                result.append(TaxPeriod(start: TaxMonth.month(first), end: TaxMonth.month(last)))
            }
        }
        return result
    }

    /// The due date the rule gives for `period`, moved to a business day when the rule says so.
    func dueDate(for period: TaxPeriod) -> String {
        var nominal: String
        if frequency == .installments,
           let date = dueRule.installmentDates?.first(where: { $0.prefix(2) == period.start.suffix(2) }) {
            let month = period.start
            let day = min(Int(date.suffix(2)) ?? 1, TaxMonth.lastDay(of: month))
            nominal = String(format: "%@-%02d", month, day)
        } else {
            let month = TaxMonth.adding(dueRule.monthsAfterPeriodEnd, to: period.end) ?? period.end
            let last = TaxMonth.lastDay(of: month)
            let day = dueRule.day <= 0 ? last : min(dueRule.day, last)
            nominal = String(format: "%@-%02d", month, day)
        }
        return dueRule.shiftsToBusinessDay ? TaxCalendar.firstBusinessDay(onOrAfter: nominal) : nominal
    }
}

enum TaxPaymentStatus: String, Codable, CaseIterable, Identifiable {
    case due, paid, remitted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .due: "Do zapłaty"
        case .paid: "Zapłacono"
        case .remitted: "Umorzono"
        }
    }
}

struct TaxPayment: Identifiable, Codable, Equatable {
    var id: String
    var taxID: String
    var periodStart: String
    var periodEnd: String
    /// 0 means "nie dotyczy".
    var amountCents: Int
    var dueDate: String
    var status: TaxPaymentStatus
    /// Payment date, or the remission date for `.remitted`; never set while `.due`.
    var paidDate: String? = nil

    var period: TaxPeriod { TaxPeriod(start: periodStart, end: periodEnd) }
}

/// A period that has no recorded payment yet but is already due or due by the end of next month.
struct TaxPeriodDue: Identifiable, Equatable {
    var taxID: String
    var period: TaxPeriod
    var dueDate: String

    var id: String { "\(taxID):\(period.start)" }
}

extension BudgetDocument {
    var allTaxes: [TaxObligation] { taxes ?? [] }
    var allTaxPayments: [TaxPayment] { taxPayments ?? [] }
    var hasTaxData: Bool { !allTaxes.isEmpty || !allTaxPayments.isEmpty }

    func tax(id: String) -> TaxObligation? { allTaxes.first { $0.id == id } }

    func taxPayments(for taxID: String) -> [TaxPayment] {
        allTaxPayments.filter { $0.taxID == taxID }.sorted { $0.periodStart < $1.periodStart }
    }

    var hasValidTaxes: Bool {
        let taxes = allTaxes, payments = allTaxPayments
        guard Set(taxes.map(\.id)).count == taxes.count,
              Set(payments.map(\.id)).count == payments.count,
              taxes.allSatisfy(\.isValid) else { return false }
        let taxIDs = Set(taxes.map(\.id))
        guard payments.allSatisfy({ taxIDs.contains($0.taxID) && $0.isValid }) else { return false }
        for (_, group) in Dictionary(grouping: payments, by: \.taxID) {
            let sorted = group.sorted { $0.periodStart < $1.periodStart }
            for (left, right) in zip(sorted, sorted.dropFirst()) where right.periodStart <= left.periodEnd {
                return false
            }
        }
        return true
    }

    /// Applies `change` only when the result keeps the tax data valid.
    private mutating func changeTaxData(_ change: (inout BudgetDocument) -> Bool) -> Bool {
        var candidate = self
        guard change(&candidate), candidate.hasValidTaxes else { return false }
        self = candidate
        return true
    }

    @discardableResult
    mutating func upsertTax(_ tax: TaxObligation) -> Bool {
        changeTaxData { document in
            var taxes = document.allTaxes
            if let index = taxes.firstIndex(where: { $0.id == tax.id }) { taxes[index] = tax } else { taxes.append(tax) }
            document.taxes = taxes
            return true
        }
    }

    @discardableResult
    mutating func removeTax(id: String) -> Bool {
        guard tax(id: id) != nil else { return false }
        taxes = allTaxes.filter { $0.id != id }
        taxPayments = allTaxPayments.filter { $0.taxID != id }
        return true
    }

    @discardableResult
    mutating func upsertTaxPayment(_ payment: TaxPayment) -> Bool {
        changeTaxData { document in
            var payments = document.allTaxPayments
            if let index = payments.firstIndex(where: { $0.id == payment.id }) {
                payments[index] = payment
            } else {
                payments.append(payment)
            }
            document.taxPayments = payments
            return true
        }
    }

    @discardableResult
    mutating func removeTaxPayment(id: String) -> Bool {
        guard allTaxPayments.contains(where: { $0.id == id }) else { return false }
        taxPayments = allTaxPayments.filter { $0.id != id }
        return true
    }

    /// Periods of each tax (from its start) with no recorded payment, whose due date falls no later than
    /// the end of the month after `today`. A period partly covered by payments (e.g. after switching from
    /// monthly to quarterly) is offered as its uncovered months.
    func missingTaxPeriods(asOf today: String) -> [TaxPeriodDue] {
        guard let nextMonth = TaxMonth.adding(1, to: String(today.prefix(7))) else { return [] }
        return allTaxes.flatMap { tax -> [TaxPeriodDue] in
            guard let first = TaxMonth.index(tax.startPeriod) else { return [] }
            var covered = Set<Int>()
            for payment in taxPayments(for: tax.id) {
                if let start = TaxMonth.index(payment.periodStart), let end = TaxMonth.index(payment.periodEnd), start <= end {
                    covered.formUnion(start...end)
                }
            }
            let through = min(tax.endPeriod ?? nextMonth, nextMonth)
            return tax.periods(from: tax.startPeriod, through: through).flatMap { period -> [TaxPeriod] in
                guard let start = TaxMonth.index(period.start), let end = TaxMonth.index(period.end) else { return [] }
                let months = (max(start, first)...end).filter { !covered.contains($0) }
                if months.count == end - start + 1 { return [period] }
                var runs: [TaxPeriod] = []
                for month in months {
                    if let last = runs.last, TaxMonth.index(last.end) == month - 1 {
                        runs[runs.count - 1].end = TaxMonth.month(month)
                    } else {
                        runs.append(TaxPeriod(start: TaxMonth.month(month), end: TaxMonth.month(month)))
                    }
                }
                return runs
            }
            .map { TaxPeriodDue(taxID: tax.id, period: $0, dueDate: tax.dueDate(for: $0)) }
            .filter { String($0.dueDate.prefix(7)) <= nextMonth }
        }.sorted { $0.dueDate == $1.dueDate ? $0.taxID < $1.taxID : $0.dueDate < $1.dueDate }
    }
}

extension TaxObligation {
    var isValid: Bool {
        guard TaxMonth.isValid(startPeriod), endPeriod.map({ TaxMonth.isValid($0) && $0 >= startPeriod }) ?? true,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (0...31).contains(dueRule.day), (0...12).contains(dueRule.monthsAfterPeriodEnd) else { return false }
        if frequency == .installments {
            guard let dates = dueRule.installmentDates, !dates.isEmpty,
                  Set(dates.map { $0.prefix(2) }).count == dates.count,
                  dates.allSatisfy({ $0.count == 5 && PropertyPeriod.isValid("2024-\($0)") }) else { return false }
        } else if dueRule.installmentDates != nil {
            return false
        }
        return true
    }
}

extension TaxPayment {
    var isValid: Bool {
        TaxMonth.isValid(periodStart) && TaxMonth.isValid(periodEnd) && periodStart <= periodEnd &&
            amountCents >= 0 && TaxCalendar.date(dueDate) != nil &&
            (paidDate == nil || (status != .due && TaxCalendar.date(paidDate!) != nil))
    }
}
