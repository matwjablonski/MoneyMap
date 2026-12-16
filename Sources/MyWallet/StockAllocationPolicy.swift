import Foundation

enum AllocationTint {
    case red, green, blue, yellow
}

/// The six position sizes of the policy, from the smallest.
enum AllocationLevel: Int, CaseIterable, Comparable {
    case review, standard, significant, conviction, limit, risk

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .review: return "Do weryfikacji"
        case .standard: return "Standardowa"
        case .significant: return "Istotna"
        case .conviction: return "Wysokie przekonanie"
        case .limit: return "Wstrzymanie zakupów"
        case .risk: return "Weryfikacja ryzyka"
        }
    }

    var action: String {
        switch self {
        case .review: return "Weryfikacja zasadności pozycji"
        case .standard: return "Standardowa pozycja"
        case .significant: return "Istotna pozycja"
        case .conviction: return "Pozycja o wysokim przekonaniu"
        case .limit: return "Wstrzymanie lub ograniczenie zakupów"
        case .risk: return "Szczegółowa weryfikacja ryzyka"
        }
    }

    var tint: AllocationTint {
        switch self {
        case .review, .risk: return .red
        case .standard, .significant: return .green
        case .conviction: return .blue
        case .limit: return .yellow
        }
    }
}

/// Where each level of a single company's share begins.
struct StockAllocationPolicy: Codable, Equatable {
    /// Five growing thresholds in tenths of a percent. A share equal to one of the first four belongs
    /// to the level above it; the last one is still a purchase limit, only more than it is a risk.
    var boundaryTenths: [Int]

    static let example = StockAllocationPolicy(boundaryTenths: [10, 30, 50, 70, 100])

    var isValid: Bool {
        boundaryTenths.count == 5 && boundaryTenths[0] > 0 && boundaryTenths[4] <= 1_000
            && zip(boundaryTenths, boundaryTenths.dropFirst()).allSatisfy(<)
    }

    /// The share is the rounded one that is displayed, so the label never contradicts the number.
    func level(shareTenths: Int) -> AllocationLevel {
        if shareTenths > boundaryTenths[4] { return .risk }
        let reached = boundaryTenths.prefix(4).filter { shareTenths >= $0 }.count
        return AllocationLevel(rawValue: reached) ?? .limit
    }
}

struct AllocationMark: Equatable {
    let level: AllocationLevel
    let shareTenths: Int

    var shareText: String { "\(shareTenths / 10),\(shareTenths % 10)%" }
}

extension BudgetDocument {
    /// Nil removes the policy.
    @discardableResult
    mutating func setStockAllocationPolicy(_ policy: StockAllocationPolicy?) -> Bool {
        guard policy?.isValid ?? true else { return false }
        stockAllocationPolicy = policy
        return true
    }

    /// Held and priced companies by their id, measured against the priced shares of all accounts.
    func stockAllocationMarks() -> [String: AllocationMark] {
        guard let policy = stockAllocationPolicy, policy.isValid else { return [:] }
        let concentration = StockAllocationSnapshot(document: self, account: nil).concentration
        return Dictionary(uniqueKeysWithValues: concentration.holdings.map { holding in
            let share = concentration.shareTenths(holding.valueCents)
            return (holding.id, AllocationMark(level: policy.level(shareTenths: share), shareTenths: share))
        })
    }
}
