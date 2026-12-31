import Foundation

enum InsuranceGuaranteeBasis: String, Codable, CaseIterable, Identifiable {
    case manual
    case baseWithMonthlyIncrease
    case policyValue

    var id: String { rawValue }
    var title: String {
        switch self {
        case .manual: return "Potwierdzona kwota wpisana ręcznie"
        case .baseWithMonthlyIncrease: return "Bazowa wartość wykupu + miesięczne powiększenie"
        case .policyValue: return "Wartość polisy z tabeli"
        }
    }
}

struct InsuranceYearTerms: Identifiable, Codable, Equatable {
    var year: Int
    var baseSurrenderCents: Int
    var monthlyIncreaseCents: Int
    var bonusShareBasisPoints: Int
    var declaredAnnualBonusCents: Int? = nil
    var monthlyContributionCents: Int? = nil
    var nonGuaranteedProfitCents: Int? = nil

    var id: Int { year }

    var isValid: Bool {
        year > 0 && baseSurrenderCents >= 0 && monthlyIncreaseCents >= 0 &&
        (0...10_000).contains(bonusShareBasisPoints) &&
        (declaredAnnualBonusCents.map { $0 >= 0 } ?? true) &&
        (monthlyContributionCents.map { $0 >= 0 } ?? true) &&
        (nonGuaranteedProfitCents.map { $0 >= 0 } ?? true)
    }

    func policyValueCents(monthsElapsed: Int, cumulativeBonusCents: Int) -> Int? {
        guard isValid, (0...12).contains(monthsElapsed) else { return nil }
        let value = Decimal(baseSurrenderCents) +
            Decimal(monthlyIncreaseCents) * Decimal(monthsElapsed) +
            Decimal(cumulativeBonusCents) * Decimal(bonusShareBasisPoints) / 10_000
        return InsuranceMath.roundedCents(value)
    }

    func baseWithMonthlyIncreaseCents(monthsElapsed: Int) -> Int? {
        guard isValid, (0...12).contains(monthsElapsed) else { return nil }
        return InsuranceMath.roundedCents(Decimal(baseSurrenderCents) +
            Decimal(monthlyIncreaseCents) * Decimal(monthsElapsed))
    }

    func terminationBenefitCents(monthsElapsed: Int, cumulativeBonusCents: Int,
                                 nonGuaranteedProfitCents: Int) -> Int? {
        guard let policyValue = policyValueCents(monthsElapsed: monthsElapsed,
                                                cumulativeBonusCents: cumulativeBonusCents) else { return nil }
        let (sum, overflow) = policyValue.addingReportingOverflow(nonGuaranteedProfitCents)
        return overflow ? nil : sum
    }
}

private enum InsuranceMath {
    static func roundedCents(_ value: Decimal) -> Int? {
        guard value >= 0, value <= Decimal(Int.max) else { return nil }
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

struct InsuranceInvestment: Codable, Equatable {
    var startDate: String
    var endDate: String
    var guaranteeBasis: InsuranceGuaranteeBasis
    var confirmedGuaranteedSurrenderCents: Int? = nil
    var confirmedValueDate: String? = nil
    var openingBalanceThroughYear: Int = 0
    var openingDeclaredBonusCents: Int = 0
    var openingPaidCapitalCents: Int = 0
    var maturityBaseCents: Int? = nil
    var years: [InsuranceYearTerms]

    private static let calendar = Calendar(identifier: .gregorian)
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.isLenient = false
        return formatter
    }()

    static func date(_ text: String) -> Date? { dateFormatter.date(from: text) }
    static func dateString(_ date: Date) -> String { dateFormatter.string(from: date) }

    var termYears: Int? {
        guard let start = Self.date(startDate), let end = Self.date(endDate),
              let endExclusive = Self.calendar.date(byAdding: .day, value: 1, to: end),
              endExclusive > start else { return nil }
        let years = Self.calendar.dateComponents([.year], from: start, to: endExclusive).year
        guard let years, years > 0,
              Self.calendar.date(byAdding: .year, value: years, to: start) == endExclusive else { return nil }
        return years
    }

    var isValid: Bool {
        guard let termYears else { return false }
        return (0...termYears).contains(openingBalanceThroughYear) &&
            years.allSatisfy { $0.isValid && $0.year > openingBalanceThroughYear && $0.year <= termYears } &&
            Set(years.map(\.year)).count == years.count &&
            openingDeclaredBonusCents >= 0 && openingPaidCapitalCents >= 0 &&
            (maturityBaseCents.map { $0 >= 0 } ?? true) &&
            (confirmedGuaranteedSurrenderCents.map { $0 >= 0 } ?? true) &&
            (confirmedValueDate.map { Self.date($0) != nil } ?? true) &&
            (guaranteeBasis != .manual ||
             (confirmedGuaranteedSurrenderCents == nil && confirmedValueDate == nil) ||
             (confirmedGuaranteedSurrenderCents != nil && confirmedValueDate != nil))
    }

    /// False when a date is missing or unreadable, or the dates do not give whole years. Schedule rows cannot
    /// be saved then.
    var hasUsableDates: Bool {
        guard termYears != nil else { return false }
        guard let confirmedValueDate else {
            return guaranteeBasis != .manual || confirmedGuaranteedSurrenderCents == nil
        }
        return Self.date(confirmedValueDate) != nil
    }

    /// True when a row is wrong whatever the terms are, so only correcting the schedule helps.
    var hasScheduleErrors: Bool {
        !years.allSatisfy(\.isValid) || Set(years.map(\.year)).count != years.count
    }

    /// Contract years that can have a schedule row; nil when there are none.
    var scheduleYears: ClosedRange<Int>? {
        guard let termYears, openingBalanceThroughYear >= 0, openingBalanceThroughYear < termYears else { return nil }
        return openingBalanceThroughYear + 1...termYears
    }

    /// What the user has to correct before the contract can be saved; nil when it is valid.
    var problem: String? {
        if isValid { return nil }
        if !hasUsableDates && hasScheduleErrors {
            return "Umowa inwestycyjna ma jednocześnie błędne daty i harmonogram, więc nie da się jej poprawić w aplikacji. Przywróć kopię zapasową albo dodaj polisę od nowa."
        }
        if !hasUsableDates {
            return "Brakuje daty w warunkach umowy inwestycyjnej albo daty są nieczytelne lub nie wyznaczają pełnych lat. Popraw je."
        }
        if hasScheduleErrors {
            return "Harmonogram umowy inwestycyjnej ma powtórzony rok lub nieprawidłowe wartości. Popraw go na karcie polisy."
        }
        return "Warunki umowy inwestycyjnej są nieprawidłowe. Sprawdź kwoty, salda początkowe i lata harmonogramu."
    }

    /// Removes only this row, even when a damaged file repeats its year.
    mutating func removeYear(_ row: InsuranceYearTerms) {
        if let index = years.firstIndex(of: row) { years.remove(at: index) }
    }

    /// Replaces `row`, or adds a new one when it is nil. False when another row already has that year.
    mutating func saveYear(_ updated: InsuranceYearTerms, replacing row: InsuranceYearTerms?) -> Bool {
        var changed = self
        if let row { changed.removeYear(row) }
        guard !changed.years.contains(where: { $0.year == updated.year }) else { return false }
        changed.years.append(updated)
        self = changed
        return true
    }

    func cumulativeBonusCents(through year: Int) -> Int? {
        let value = Decimal(openingDeclaredBonusCents) + years
            .filter { $0.year > openingBalanceThroughYear && $0.year <= year }
            .reduce(Decimal(0)) { $0 + Decimal($1.declaredAnnualBonusCents ?? 0) }
        return InsuranceMath.roundedCents(value)
    }

    func paidCapitalCents(through year: Int, monthsInYear: Int) -> Int? {
        guard (0...12).contains(monthsInYear) else { return nil }
        let value = Decimal(openingPaidCapitalCents) + years
            .filter { $0.year > openingBalanceThroughYear && $0.year <= year }
            .reduce(Decimal(0)) { total, row in
                total + Decimal(row.monthlyContributionCents ?? 0) *
                    Decimal(row.year == year ? monthsInYear : 12)
            }
        return InsuranceMath.roundedCents(value)
    }

    func policyValueCents(for year: InsuranceYearTerms, monthsElapsed: Int) -> Int? {
        guard let bonus = cumulativeBonusCents(through: year.year) else { return nil }
        return year.policyValueCents(monthsElapsed: monthsElapsed, cumulativeBonusCents: bonus)
    }

    /// Non-guaranteed profit share is a standing value: the latest one entered up to `year`, never a sum.
    func lastKnownNonGuaranteedProfitCents(through year: Int) -> Int {
        years.filter { $0.year <= year && $0.nonGuaranteedProfitCents != nil }
            .max { $0.year < $1.year }?.nonGuaranteedProfitCents ?? 0
    }

    func terminationBenefitCents(for year: InsuranceYearTerms, monthsElapsed: Int) -> Int? {
        guard let bonus = cumulativeBonusCents(through: year.year) else { return nil }
        return year.terminationBenefitCents(monthsElapsed: monthsElapsed, cumulativeBonusCents: bonus,
            nonGuaranteedProfitCents: lastKnownNonGuaranteedProfitCents(through: year.year))
    }

    var maturityValueCents: Int? {
        guard let maturityBaseCents, let termYears,
              let bonus = cumulativeBonusCents(through: termYears) else { return nil }
        return InsuranceMath.roundedCents(Decimal(maturityBaseCents) + Decimal(bonus))
    }

    /// Calendar span of contract year `year` ("yyyy-MM-dd"), from the start date plus whole years.
    func yearPeriod(_ year: Int) -> (start: String, end: String)? {
        guard year >= 1, let start = Self.date(startDate),
              let from = Self.calendar.date(byAdding: .year, value: year - 1, to: start),
              let next = Self.calendar.date(byAdding: .year, value: year, to: start),
              let last = Self.calendar.date(byAdding: .day, value: -1, to: next) else { return nil }
        return (Self.dateString(from), Self.dateString(last))
    }

    /// True once the last day of the contract has passed.
    func hasEnded(on date: Date = Date()) -> Bool {
        guard let end = Self.date(endDate),
              let endExclusive = Self.calendar.date(byAdding: .day, value: 1, to: end) else { return false }
        return date >= endExclusive
    }

    /// Whether the schedule row of `year` is already over. With no running contract year, a finished
    /// contract has only past years and one that has not started has none.
    func isPastYear(_ year: Int, on date: Date = Date()) -> Bool {
        if let current = snapshot(on: date)?.currentYear { return year < current }
        return hasEnded(on: date)
    }

    func snapshot(on date: Date = Date()) -> InsuranceInvestmentSnapshot? {
        guard isValid, let start = Self.date(startDate), let end = Self.date(endDate),
              let endExclusive = Self.calendar.date(byAdding: .day, value: 1, to: end),
              date >= start, date < endExclusive,
              let yearsTotal = termYears else { return nil }
        let elapsedYears = Self.calendar.dateComponents([.year], from: start, to: date).year ?? 0
        let currentYear = min(max(elapsedYears + 1, 1), yearsTotal)
        guard let yearStart = Self.calendar.date(byAdding: .year, value: currentYear - 1, to: start) else {
            return nil
        }
        let months = min(12, max(0, Self.calendar.dateComponents([.month], from: yearStart, to: date).month ?? 0))
        let progress = min(1, max(0, date.timeIntervalSince(start) / endExclusive.timeIntervalSince(start)))
        let remainingDays = max(0, Self.calendar.dateComponents([.day], from: date, to: endExclusive).day ?? 0)
        let terms = years.first(where: { $0.year == currentYear })
        let incompletePaidCapital = currentYear > openingBalanceThroughYear &&
            (openingBalanceThroughYear + 1...currentYear).contains { year in
                years.first(where: { $0.year == year })?.monthlyContributionCents == nil
            }
        let guaranteed: Int?
        switch guaranteeBasis {
        case .manual: guaranteed = confirmedGuaranteedSurrenderCents
        case .baseWithMonthlyIncrease: guaranteed = terms?.baseWithMonthlyIncreaseCents(monthsElapsed: months)
        case .policyValue: guaranteed = terms.flatMap { policyValueCents(for: $0, monthsElapsed: months) }
        }
        return InsuranceInvestmentSnapshot(currentYear: currentYear, completedMonthsInYear: months,
                                           progress: progress, remainingDays: remainingDays,
                                           terms: terms,
                                           policyValueCents: terms.flatMap { policyValueCents(for: $0, monthsElapsed: months) },
                                           terminationBenefitCents: terms.flatMap {
                                               terminationBenefitCents(for: $0, monthsElapsed: months)
                                           },
                                           paidCapitalCents: paidCapitalCents(through: currentYear, monthsInYear: months),
                                           paidCapitalIsIncomplete: incompletePaidCapital,
                                           guaranteedSurrenderCents: guaranteed)
    }
}

struct InsuranceInvestmentSnapshot {
    let currentYear: Int
    let completedMonthsInYear: Int
    let progress: Double
    let remainingDays: Int
    let terms: InsuranceYearTerms?
    let policyValueCents: Int?
    let terminationBenefitCents: Int?
    let paidCapitalCents: Int?
    let paidCapitalIsIncomplete: Bool
    let guaranteedSurrenderCents: Int?

    var benefitToPaidBasisPoints: Int? {
        guard let terminationBenefitCents, let paidCapitalCents, paidCapitalCents > 0 else {
            return nil
        }
        var source = Decimal(terminationBenefitCents) * 10_000 / Decimal(paidCapitalCents)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 0, .plain)
        guard rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }
}
