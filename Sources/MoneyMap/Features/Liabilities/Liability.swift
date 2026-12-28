import Foundation

struct LiabilityPaymentPart: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var dueDate: String
    var amountCents: Int
    var balanceReductionCents: Int
    var isPaid: Bool

    var month: String { String(dueDate.prefix(7)) }
}

struct LiabilityInstallment: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var plannedAmountCents: Int
    var parts: [LiabilityPaymentPart]

    var paidCents: Int { parts.filter(\.isPaid).reduce(0) { $0 + $1.amountCents } }
    var year: String { String((parts.map(\.dueDate).min() ?? "").prefix(4)) }
    var partsByDueDate: [LiabilityPaymentPart] {
        parts.enumerated().sorted { left, right in
            left.element.dueDate == right.element.dueDate
                ? left.offset < right.offset
                : left.element.dueDate < right.element.dueDate
        }.map(\.element)
    }

    /// A year after the last due date (or after today without parts); empty when that date cannot be read.
    func suggestedRepeatEndDate(today: Date = Date()) -> String {
        guard let latest = parts.map(\.dueDate).max().map({ LoanDates.parse($0) }) ?? today,
              let end = Calendar.current.date(byAdding: .year, value: 1, to: latest) else { return "" }
        return LoanDates.format(end)
    }
}

enum LiabilityRepeatUnit: String, CaseIterable, Identifiable {
    case week = "tydzień"
    case month = "miesiąc"
    case year = "rok"

    var id: String { rawValue }
    var calendarComponent: Calendar.Component {
        switch self {
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }
}

struct LiabilityInstallmentYear: Identifiable, Equatable {
    var year: String
    var installments: [LiabilityInstallment]

    var id: String { year }
    var paidCount: Int { installments.filter { $0.parts.allSatisfy(\.isPaid) }.count }
    var isPaid: Bool { paidCount == installments.count }
    var plannedCents: Int { installments.reduce(0) { $0 + $1.plannedAmountCents } }
}

struct HouseholdLiability: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var openingBalanceCents: Int
    var installments: [LiabilityInstallment]
    var planStartDate: String? = nil
    var categoryName: String? = nil

    var effectiveCategoryName: String? {
        guard let categoryName else { return nil }
        let trimmed = categoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var installmentsByDueDate: [LiabilityInstallment] {
        installments.enumerated().sorted { left, right in
            let leftDate = left.element.parts.map(\.dueDate).min() ?? ""
            let rightDate = right.element.parts.map(\.dueDate).min() ?? ""
            return leftDate == rightDate ? left.offset < right.offset : leftDate < rightDate
        }.map(\.element)
    }

    var installmentsByYear: [LiabilityInstallmentYear] {
        installmentsByDueDate.reduce(into: []) { years, installment in
            if years.last?.year == installment.year {
                years[years.count - 1].installments.append(installment)
            } else {
                years.append(LiabilityInstallmentYear(year: installment.year, installments: [installment]))
            }
        }
    }

    var isValid: Bool {
        if let planStartDate {
            guard planStartDate.count == 10, PropertyPeriod.isValid(planStartDate),
                  installments.flatMap(\.parts).allSatisfy({ planStartDate <= $0.dueDate }) else { return false }
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              openingBalanceCents >= 0,
              Set(installments.map(\.id)).count == installments.count else { return false }
        var partIDs: Set<String> = []
        var totalReduction = 0
        var totalPlanned = 0
        for installment in installments {
            guard !installment.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  installment.plannedAmountCents > 0, !installment.parts.isEmpty else { return false }
            var partTotal = 0
            for part in installment.parts {
                guard !part.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      part.dueDate.count == 10, PropertyPeriod.isValid(part.dueDate),
                      part.amountCents > 0,
                      (0...part.amountCents).contains(part.balanceReductionCents),
                      partIDs.insert(part.id).inserted else { return false }
                let (newPartTotal, partOverflow) = partTotal.addingReportingOverflow(part.amountCents)
                let (newReduction, reductionOverflow) = totalReduction.addingReportingOverflow(part.balanceReductionCents)
                guard !partOverflow, !reductionOverflow else { return false }
                partTotal = newPartTotal
                totalReduction = newReduction
            }
            guard partTotal == installment.plannedAmountCents else { return false }
            let (newPlanned, plannedOverflow) = totalPlanned.addingReportingOverflow(partTotal)
            guard !plannedOverflow else { return false }
            totalPlanned = newPlanned
        }
        return totalReduction <= openingBalanceCents
    }

    var balanceCents: Int {
        max(0, openingBalanceCents - paidReductionCents)
    }
    var plannedCents: Int { installments.reduce(0) { $0 + $1.plannedAmountCents } }
    var paidCents: Int { installments.reduce(0) { $0 + $1.paidCents } }
    var remainingPaymentsCents: Int { plannedCents - paidCents }
    var paidReductionCents: Int {
        installments.flatMap(\.parts).filter(\.isPaid).reduce(0) { $0 + $1.balanceReductionCents }
    }
    var plannedReductionCents: Int {
        installments.flatMap(\.parts).reduce(0) { $0 + $1.balanceReductionCents }
    }
    var unplannedReductionCents: Int { max(0, openingBalanceCents - plannedReductionCents) }
    var debtProgress: Double {
        openingBalanceCents == 0 ? 1 : Double(paidReductionCents) / Double(openingBalanceCents)
    }
    var paymentProgress: Double? {
        plannedCents > 0 ? Double(paidCents) / Double(plannedCents) : nil
    }
    var finalPlannedDueDate: String? { installments.flatMap(\.parts).map(\.dueDate).max() }

    func daysToFinalPlannedPayment(asOf: Date = Date()) -> Int? {
        guard let finalPlannedDueDate,
              let end = LoanDates.formatter.date(from: finalPlannedDueDate) else { return nil }
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: asOf),
                                       to: calendar.startOfDay(for: end)).day
    }

    func monthsToFinalPlannedPayment(asOf: Date = Date()) -> Int? {
        guard let finalPlannedDueDate,
              let end = LoanDates.formatter.date(from: finalPlannedDueDate) else { return nil }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: asOf)
        let finish = calendar.startOfDay(for: end)
        guard finish >= start else { return 0 }
        let fullMonths = calendar.dateComponents([.month], from: start, to: finish).month ?? 0
        let afterFullMonths = calendar.date(byAdding: .month, value: fullMonths, to: start) ?? start
        return fullMonths + (afterFullMonths < finish ? 1 : 0)
    }

    func yearsToFinalPlannedPayment(asOf: Date = Date()) -> Double? {
        daysToFinalPlannedPayment(asOf: asOf).map { Double(max(0, $0)) / 365.2425 }
    }

    func timeProgress(asOf: Date = Date()) -> Double? {
        guard let planStartDate, let finalPlannedDueDate,
              let start = LoanDates.formatter.date(from: planStartDate),
              let end = LoanDates.formatter.date(from: finalPlannedDueDate), end > start else { return nil }
        let duration = end.timeIntervalSince(start)
        return min(1, max(0, asOf.timeIntervalSince(start) / duration))
    }

    var recipientProgress: [LiabilityRecipientProgress] {
        let grouped = Dictionary(grouping: installments.flatMap(\.parts), by: \.name)
        return grouped.map { name, parts in
            LiabilityRecipientProgress(name: name,
                paidCents: parts.filter(\.isPaid).reduce(0) { $0 + $1.amountCents },
                plannedCents: parts.reduce(0) { $0 + $1.amountCents })
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var nextDueDate: String? {
        installments.flatMap(\.parts).filter { !$0.isPaid }.map(\.dueDate).min()
    }

    static func expenseID(liabilityID: String, partID: String) -> String {
        "planned-liability:\(liabilityID):\(partID)"
    }

    func expenseEntries(in month: String) -> [BudgetEntry] {
        installments.flatMap { installment in
            installment.parts.filter { $0.month == month }.map { part in
                BudgetEntry(id: Self.expenseID(liabilityID: id, partID: part.id),
                            name: "\(name) · \(installment.name) · \(part.name)",
                            category: "Zobowiązania", amounts: [month: part.amountCents],
                            paid: [month: part.isPaid], plannedLiabilityID: id)
            }
        }
    }

    func repeatedInstallments(from sourceID: String, through endDate: String,
                              every interval: Int, unit: LiabilityRepeatUnit) -> [LiabilityInstallment]? {
        guard let source = installments.first(where: { $0.id == sourceID }),
              endDate.count == 10, PropertyPeriod.isValid(endDate),
              (1...120).contains(interval), !source.parts.isEmpty else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        func date(_ text: String) -> Date? {
            guard text.count == 10, PropertyPeriod.isValid(text),
                  let year = Int(text.prefix(4)),
                  let month = Int(text.dropFirst(5).prefix(2)),
                  let day = Int(text.suffix(2)) else { return nil }
            return calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
        func text(_ date: Date) -> String {
            let components = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", components.year!, components.month!, components.day!)
        }
        guard let end = date(endDate) else { return nil }
        let sourceDates = source.parts.compactMap { date($0.dueDate) }
        guard sourceDates.count == source.parts.count else { return nil }

        func signature(_ installment: LiabilityInstallment) -> String {
            installment.parts.map {
                "\($0.name)|\($0.dueDate)|\($0.amountCents)|\($0.balanceReductionCents)"
            }.sorted().joined(separator: ";")
        }
        var signatures = Set(installments.map(signature))
        var names = Set(installments.map(\.name))
        var copies: [LiabilityInstallment] = []
        for occurrence in 1...601 {
            let (step, overflow) = interval.multipliedReportingOverflow(by: occurrence)
            guard !overflow else { return nil }
            let shifted = sourceDates.compactMap {
                calendar.date(byAdding: unit.calendarComponent, value: step, to: $0)
            }
            guard shifted.count == sourceDates.count else { return nil }
            guard let lastDueDate = shifted.max() else { return nil }
            if lastDueDate > end { break }
            guard occurrence <= 600 else { return nil }

            var name: String
            if source.name.hasPrefix("Rata "), let number = Int(source.name.dropFirst(5)) {
                guard number <= Int.max - occurrence else { return nil }
                name = "Rata \(number + occurrence)"
                while names.contains(name) {
                    guard let next = Int(name.dropFirst(5)), next < Int.max else { return nil }
                    name = "Rata \(next + 1)"
                }
            } else {
                name = "\(source.name) (\(occurrence + 1))"
                var suffix = occurrence + 1
                while names.contains(name) { suffix += 1; name = "\(source.name) (\(suffix))" }
            }
            names.insert(name)
            let parts = zip(source.parts, shifted).map { part, dueDate in
                LiabilityPaymentPart(id: UUID().uuidString, name: part.name, dueDate: text(dueDate),
                    amountCents: part.amountCents, balanceReductionCents: part.balanceReductionCents,
                    isPaid: false)
            }
            let copy = LiabilityInstallment(id: UUID().uuidString, name: name,
                plannedAmountCents: source.plannedAmountCents, parts: parts)
            guard signatures.insert(signature(copy)).inserted else { return nil }
            copies.append(copy)
        }
        guard !copies.isEmpty else { return nil }
        var candidate = self
        candidate.installments.append(contentsOf: copies)
        return candidate.isValid ? copies : nil
    }

    static func regularInstallments(firstDueDate: String, count: Int, amountCents: Int,
                                    balanceReductionCents: Int, firstNumber: Int = 1) -> [LiabilityInstallment]? {
        guard firstDueDate.count == 10, PropertyPeriod.isValid(firstDueDate),
              (1...600).contains(count), amountCents > 0,
              (0...amountCents).contains(balanceReductionCents),
              let year = Int(firstDueDate.prefix(4)),
              let month = Int(firstDueDate.dropFirst(5).prefix(2)),
              let day = Int(firstDueDate.suffix(2)),
              year <= 9999 - (count / 12) - 1 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let generated: [LiabilityInstallment] = (0..<count).compactMap { offset -> LiabilityInstallment? in
            let monthIndex = year * 12 + month - 1 + offset
            let dueYear = monthIndex / 12
            let dueMonth = monthIndex % 12 + 1
            guard let first = calendar.date(from: DateComponents(year: dueYear, month: dueMonth, day: 1)),
                  let days = calendar.range(of: .day, in: .month, for: first) else { return nil }
            let due = String(format: "%04d-%02d-%02d", dueYear, dueMonth, min(day, days.count))
            return LiabilityInstallment(id: UUID().uuidString, name: "Rata \(firstNumber + offset)",
                plannedAmountCents: amountCents,
                parts: [LiabilityPaymentPart(id: UUID().uuidString, name: "Całość", dueDate: due,
                    amountCents: amountCents, balanceReductionCents: balanceReductionCents, isPaid: false)])
        }
        return generated.count == count ? generated : nil
    }
}

struct LiabilityRecipientProgress: Identifiable {
    let name: String
    let paidCents: Int
    let plannedCents: Int
    var id: String { name }
    var fraction: Double { plannedCents > 0 ? Double(paidCents) / Double(plannedCents) : 0 }
    var remainingCents: Int { plannedCents - paidCents }
}

struct LiabilityCategoryProgress: Identifiable {
    let name: String?
    let liabilities: [HouseholdLiability]

    var id: String { name.map { "category:\($0)" } ?? "unassigned" }
    var title: String { name.map { "Kategoria: \($0)" } ?? "Bez kategorii" }
    var outstandingLiabilities: [HouseholdLiability] { liabilities.filter { $0.balanceCents > 0 } }
    var openingBalanceCents: Int { liabilities.reduce(0) { $0 + $1.openingBalanceCents } }
    var balanceCents: Int { liabilities.reduce(0) { $0 + $1.balanceCents } }
    var paidReductionCents: Int { liabilities.reduce(0) { $0 + $1.paidReductionCents } }
    var debtProgress: Double {
        openingBalanceCents == 0 ? 1 : Double(paidReductionCents) / Double(openingBalanceCents)
    }
}

extension BudgetDocument {
    var allHouseholdLiabilities: [HouseholdLiability] { householdLiabilities ?? [] }

    var liabilityCategoryNames: [String] {
        Array(Set(allHouseholdLiabilities.compactMap(\.effectiveCategoryName)))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var liabilityCategoryProgress: [LiabilityCategoryProgress] {
        let grouped = Dictionary(grouping: allHouseholdLiabilities, by: \.effectiveCategoryName)
        return grouped.map { LiabilityCategoryProgress(name: $0.key, liabilities: $0.value) }
            .sorted { left, right in
                guard let leftName = left.name else { return false }
                guard let rightName = right.name else { return true }
                return leftName.localizedStandardCompare(rightName) == .orderedAscending
            }
    }

    @discardableResult
    mutating func upsertHouseholdLiability(_ liability: HouseholdLiability) -> Bool {
        var normalized = liability
        normalized.categoryName = liability.effectiveCategoryName
        if let name = normalized.categoryName,
           let existing = allHouseholdLiabilities.first(where: {
               $0.id != liability.id && $0.effectiveCategoryName?.caseInsensitiveCompare(name) == .orderedSame
           })?.effectiveCategoryName {
            normalized.categoryName = existing
        }
        guard normalized.isValid else { return false }
        if householdLiabilities == nil { householdLiabilities = [] }
        if let index = householdLiabilities?.firstIndex(where: { $0.id == liability.id }) {
            householdLiabilities?[index] = normalized
        } else {
            householdLiabilities?.append(normalized)
        }
        return true
    }

    @discardableResult
    mutating func removeHouseholdLiability(id: String) -> Bool {
        guard let index = householdLiabilities?.firstIndex(where: { $0.id == id }) else { return false }
        householdLiabilities?.remove(at: index)
        return true
    }

    @discardableResult
    mutating func setLiabilityPartPaid(liabilityID: String, partID: String, isPaid: Bool) -> Bool {
        guard let liabilityIndex = householdLiabilities?.firstIndex(where: { $0.id == liabilityID }),
              let installmentIndex = householdLiabilities?[liabilityIndex].installments.firstIndex(where: {
                  $0.parts.contains(where: { $0.id == partID })
              }),
              let partIndex = householdLiabilities?[liabilityIndex].installments[installmentIndex].parts
                .firstIndex(where: { $0.id == partID }) else { return false }
        householdLiabilities?[liabilityIndex].installments[installmentIndex].parts[partIndex].isPaid = isPaid
        return true
    }

    func scheduledLiabilityEntries(in month: String) -> [BudgetEntry] {
        guard months.contains(month) else { return [] }
        return allHouseholdLiabilities.flatMap { $0.expenseEntries(in: month) }
            .sorted { $0.name < $1.name }
    }

    @discardableResult
    mutating func markPlannedLiabilityPartPaid(entryID: String, in month: String) -> Bool {
        for liability in allHouseholdLiabilities {
            for installment in liability.installments {
                for part in installment.parts where part.month == month && !part.isPaid &&
                    HouseholdLiability.expenseID(liabilityID: liability.id, partID: part.id) == entryID {
                    return setLiabilityPartPaid(liabilityID: liability.id, partID: part.id, isPaid: true)
                }
            }
        }
        return false
    }
}
