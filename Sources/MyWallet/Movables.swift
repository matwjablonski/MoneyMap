import Foundation

enum MovableCategory: String, Codable, CaseIterable, Identifiable {
    case car, computer, other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .car: return "Samochód"
        case .computer: return "Komputer"
        case .other: return "Inne"
        }
    }
    var symbol: String {
        switch self {
        case .car: return "car"
        case .computer: return "laptopcomputer"
        case .other: return "shippingbox"
        }
    }
}

struct MovableValuation: Identifiable, Codable, Equatable {
    var id: String
    var date: String // YYYY-MM-DD, the day the value was entered or valid.
    var amountCents: Int
}

struct MovableAsset: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var category: MovableCategory
    var purchaseDate: String // YYYY-MM-DD
    var purchaseValueCents: Int
    var valuations: [MovableValuation]

    static func isValidDay(_ value: String) -> Bool {
        value.count == 10 && PropertyPeriod.isValid(value)
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        Self.isValidDay(purchaseDate) && purchaseValueCents > 0 &&
        Set(valuations.map(\.id)).count == valuations.count &&
        Set(valuations.map(\.date)).count == valuations.count &&
        valuations.allSatisfy { Self.isValidDay($0.date) && $0.amountCents > 0 }
    }

    /// Latest valuation dated no later than `date`. The purchase value is never used as a current value.
    func latestValuation(on date: Date = Date()) -> MovableValuation? {
        valuations.filter { PropertyPeriod.isCurrent($0.date, on: date) }.max { $0.date < $1.date }
    }

    func changeSincePurchaseCents(on date: Date = Date()) -> Int? {
        latestValuation(on: date).map { $0.amountCents - purchaseValueCents }
    }

    /// Change relative to the purchase value, as a fraction (-0.25 = lost a quarter of its value).
    func changeSincePurchaseFraction(on date: Date = Date()) -> Double? {
        changeSincePurchaseCents(on: date).map { Double($0) / Double(purchaseValueCents) }
    }
}

extension BudgetDocument {
    var allMovableAssets: [MovableAsset] { movableAssets ?? [] }

    @discardableResult
    mutating func upsertMovableAsset(_ asset: MovableAsset) -> Bool {
        guard asset.isValid else { return false }
        if movableAssets == nil { movableAssets = [] }
        if let index = movableAssets?.firstIndex(where: { $0.id == asset.id }) {
            movableAssets?[index] = asset
        } else {
            movableAssets?.append(asset)
        }
        return true
    }

    @discardableResult
    mutating func removeMovableAsset(id: String) -> Bool {
        guard let index = movableAssets?.firstIndex(where: { $0.id == id }) else { return false }
        movableAssets?.remove(at: index)
        return true
    }

    @discardableResult
    mutating func upsertMovableValuation(_ valuation: MovableValuation, assetID: String) -> Bool {
        guard MovableAsset.isValidDay(valuation.date), valuation.amountCents > 0,
              let assetIndex = movableAssets?.firstIndex(where: { $0.id == assetID }),
              !(movableAssets?[assetIndex].valuations.contains(where: {
                  $0.id != valuation.id && $0.date == valuation.date
              }) ?? false) else { return false }
        if let index = movableAssets?[assetIndex].valuations.firstIndex(where: { $0.id == valuation.id }) {
            movableAssets?[assetIndex].valuations[index] = valuation
        } else {
            movableAssets?[assetIndex].valuations.append(valuation)
        }
        return true
    }

    @discardableResult
    mutating func removeMovableValuation(id: String, assetID: String) -> Bool {
        guard let assetIndex = movableAssets?.firstIndex(where: { $0.id == assetID }),
              let index = movableAssets?[assetIndex].valuations.firstIndex(where: { $0.id == id })
        else { return false }
        movableAssets?[assetIndex].valuations.remove(at: index)
        return true
    }
}
