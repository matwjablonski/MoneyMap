import Foundation

enum BondKind: String, Codable, CaseIterable, Identifiable {
    case treasury, corporate, fund

    var id: String { rawValue }
    var title: String {
        switch self {
        case .treasury: return "Skarbowa detaliczna"
        case .corporate: return "Korporacyjna"
        case .fund: return "Fundusz / ETF obligacji"
        }
    }
}

/// A bond holding valued by hand: the current value is entered with the date it was read
/// from the bank or broker, and it is flagged once it gets older than `staleAfterDays`.
struct BondPosition: Identifiable, Codable, Equatable {
    static let staleAfterDays = 30

    var id: String
    var name: String
    var kind: BondKind
    var units: Int
    var costCents: Int
    var currentValueCents: Int
    /// Date the current value was confirmed, "yyyy-MM-dd".
    var valueDate: String
    var maturityDate: String? = nil
    /// Free text, e.g. "5,95% w pierwszym roku, potem inflacja + 2%".
    var rateDescription: String? = nil
    /// Currency of the cost and the current value; nil means PLN (older files).
    var currency: CashCurrency? = nil
    /// Dirty price (quote plus accrued interest) per unit in 1/10 000 of the currency unit.
    /// When set, `currentValueCents` must equal units × this price. Older files keep a manual value only.
    var dirtyPriceTicks: Int? = nil

    /// Position value in cents for `units` held at a per-unit price in ticks.
    static func valueCents(units: Int, priceTicks: Int) -> Int {
        var amount = Decimal(units) * Decimal(priceTicks) / 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &amount, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    /// The per-unit price, entered or derived from the manual value of an older record.
    var effectivePriceTicks: Int? {
        if let dirtyPriceTicks { return dirtyPriceTicks }
        guard units > 0, currentValueCents > 0 else { return nil }
        var price = Decimal(currentValueCents) * 100 / Decimal(units)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &price, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    /// Per-unit price converted to PLN ticks; nil when the exchange rate is missing.
    func pricePLNTicks(in document: BudgetDocument) -> Int? {
        guard let ticks = effectivePriceTicks else { return nil }
        if effectiveCurrency == .pln { return ticks }
        guard let quote = document.cashQuote(for: effectiveCurrency) else { return nil }
        return SavingsCurrency.plnPriceTicks(ticks, rateTenThousandths: quote.rateTenThousandthsPLN)
    }

    var effectiveCurrency: CashCurrency { currency ?? .pln }

    func valuePLNCents(in document: BudgetDocument) -> Int? {
        SavingsCurrency.pln(amountCents: currentValueCents, currency: effectiveCurrency, document: document)
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && units > 0 && costCents >= 0
            && currentValueCents >= 0
            && (dirtyPriceTicks.map { $0 > 0 && Self.valueCents(units: units, priceTicks: $0) == currentValueCents } ?? true)
            && SavingsDates.date(valueDate) != nil
            && (maturityDate.map { SavingsDates.date($0) != nil } ?? true)
    }

    var gainCents: Int { currentValueCents - costCents }

    func ageInDays(asOf date: Date = SavingsDates.today()) -> Int? {
        SavingsDates.date(valueDate).map { max(0, SavingsDates.days(from: $0, to: SavingsDates.startOfDay(date))) }
    }

    func isStale(asOf date: Date = SavingsDates.today()) -> Bool {
        (ageInDays(asOf: date) ?? Int.max) > Self.staleAfterDays
    }

    func isMatured(on date: Date = SavingsDates.today()) -> Bool {
        guard let maturityDate, let end = SavingsDates.date(maturityDate) else { return false }
        return SavingsDates.startOfDay(date) >= end
    }
}

extension BudgetDocument {
    var allBondPositions: [BondPosition] { bondPositions ?? [] }

    @discardableResult
    mutating func upsertBondPosition(_ bond: BondPosition) -> Bool {
        // Every purchase of the same series is its own position, so names may repeat.
        guard bond.isValid else { return false }
        if bondPositions == nil { bondPositions = [] }
        if let index = bondPositions?.firstIndex(where: { $0.id == bond.id }) {
            bondPositions?[index] = bond
        } else {
            bondPositions?.append(bond)
        }
        return true
    }

    @discardableResult
    mutating func removeBondPosition(id: String) -> Bool {
        guard let index = bondPositions?.firstIndex(where: { $0.id == id }) else { return false }
        bondPositions?.remove(at: index)
        return true
    }
}
