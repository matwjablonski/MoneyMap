import Foundation

enum CompanyValuationMethod: String, Codable, CaseIterable {
    case assetBased, income, market, other

    var title: String {
        switch self {
        case .assetBased: "Majątkowa"
        case .income: "Dochodowa"
        case .market: "Porównawcza"
        case .other: "Inna"
        }
    }
}

struct CompanyValuation: Codable, Equatable {
    let amountCents: Int
    let day: String
    let method: CompanyValuationMethod

    var isValid: Bool { amountCents >= 0 && SavingsDates.date(day) != nil }

    var description: String { "Wycena ręczna · \(day) · \(method.title)" }
}

struct FamilyCompanyHolding: Identifiable {
    let id: String
    let name: String
    let valuation: CompanyValuation?
    let shares: [OwnershipShare]
    private let allocatedAmounts: [String: Int]
    private(set) var exceedsAssetTotalLimit = false

    var amountsByMember: [String: Int] { exceedsAssetTotalLimit ? [:] : allocatedAmounts }
    var familyValueCents: Int? {
        guard valuation != nil, !exceedsAssetTotalLimit else { return nil }
        return allocatedAmounts.values.reduce(0, +)
    }

    var unavailableValueLabel: String {
        exceedsAssetTotalLimit ? "Wycena przekracza zakres sumy aktywów" : "Bez wyceny"
    }

    init?(company: FinanceContext, asOf: Date) {
        guard company.kind == .limitedCompany, let shares = company.companyShares, !shares.isEmpty
        else { return nil }
        id = company.id
        name = company.name
        self.shares = shares
        let valuation = company.companyValuation.flatMap { value in
            PropertyPeriod.isCurrent(value.day, on: asOf) ? value : nil
        }
        self.valuation = valuation
        allocatedAmounts = valuation.map { Self.allocate($0.amountCents, to: shares) } ?? [:]
    }

    static func fittingInAssetTotals(_ holdings: [Self], for document: BudgetDocument) -> [Self] {
        guard holdings.contains(where: { $0.valuation != nil }) else { return holdings }
        let familyAssets = FamilyBalanceSnapshot(document: document).assetTotalCents
        let overviewAssets = OverviewFinanceSnapshot(document: document).assetTotalCents
        var available = Int.max - max(familyAssets, overviewAssets, 0)
        return holdings.map { holding in
            guard let value = holding.familyValueCents else { return holding }
            var holding = holding
            if value > available {
                holding.exceedsAssetTotalLimit = true
            } else {
                available -= value
            }
            return holding
        }
    }

    private static func allocate(_ value: Int, to shares: [OwnershipShare]) -> [String: Int] {
        let scale = 10_000
        // Separate whole cents from remainders without multiplying the entire value by basis points.
        let parts = shares.map { share in
            let fraction = value % scale * share.basisPoints
            return (id: share.memberID, cents: value / scale * share.basisPoints + fraction / scale,
                    remainder: fraction % scale)
        }
        var amounts = Dictionary(uniqueKeysWithValues: parts.map { ($0.id, $0.cents) })
        let extraCents = (parts.reduce(0) { $0 + $1.remainder } + scale / 2) / scale
        // Allocate rounding cents to the largest remainders, with a stable tie break.
        let ranked = parts.sorted {
            $0.remainder == $1.remainder ? $0.id < $1.id : $0.remainder > $1.remainder
        }
        for part in ranked.prefix(extraCents) { amounts[part.id, default: 0] += 1 }
        return amounts
    }
}
