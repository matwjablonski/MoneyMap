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

    var effectiveCurrency: CashCurrency { currency ?? .pln }

    func valuePLNCents(in document: BudgetDocument) -> Int? {
        SavingsCurrency.pln(amountCents: currentValueCents, currency: effectiveCurrency, document: document)
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && units > 0 && costCents >= 0
            && currentValueCents >= 0 && SavingsDates.date(valueDate) != nil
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
        guard bond.isValid,
              !allBondPositions.contains(where: {
                  $0.id != bond.id && $0.kind == bond.kind
                      && $0.name.localizedCaseInsensitiveCompare(bond.name) == .orderedSame
              }) else { return false }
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
