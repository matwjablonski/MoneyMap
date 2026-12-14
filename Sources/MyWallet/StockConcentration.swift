import Foundation

/// How much of the priced value sits in single companies.
struct StockConcentration: Equatable {
    struct Holding: Equatable {
        let id: String
        let symbol: String
        let valueCents: Int
    }

    struct Segment: Identifiable, Equatable {
        enum Kind: Equatable { case company, nextFive, rest }

        let kind: Kind
        let symbols: [String]
        let valueCents: Int
        var id: String { symbols.joined(separator: " ") }
    }

    /// Priced companies, from the largest.
    let holdings: [Holding]
    let totalValueCents: Int

    init(holdings: [Holding]) {
        self.holdings = holdings.sorted {
            $0.valueCents == $1.valueCents ? $0.symbol < $1.symbol : $0.valueCents > $1.valueCents
        }
        totalValueCents = holdings.reduce(0) { $0 + $1.valueCents }
    }

    var companyCount: Int { holdings.count }

    func shareTenths(_ valueCents: Int) -> Int {
        StockTargetStatus.actualTenthsPercent(valueCents: valueCents, totalCents: totalValueCents)
    }

    func topShareTenths(_ count: Int) -> Int {
        shareTenths(holdings.prefix(count).reduce(0) { $0 + $1.valueCents })
    }

    /// The five largest companies one by one, then the next five and all the others together.
    var segments: [Segment] {
        func group(_ kind: Segment.Kind, _ members: ArraySlice<Holding>) -> [Segment] {
            members.isEmpty ? [] : [Segment(kind: kind, symbols: members.map(\.symbol),
                                            valueCents: members.reduce(0) { $0 + $1.valueCents })]
        }
        return holdings.prefix(5).flatMap { group(.company, [$0]) }
            + group(.nextFive, holdings.dropFirst(5).prefix(5))
            + group(.rest, holdings.dropFirst(10))
    }

    var medianCents: Int {
        guard !holdings.isEmpty else { return 0 }
        let middle = holdings.count / 2
        if holdings.count % 2 == 1 { return holdings[middle].valueCents }
        let lower = holdings[middle].valueCents
        return lower + (holdings[middle - 1].valueCents - lower) / 2
    }

    private var sumOfSquaredWeights: Double {
        guard totalValueCents > 0 else { return 0 }
        return holdings.reduce(0) {
            let weight = Double($1.valueCents) / Double(totalValueCents)
            return $0 + weight * weight
        }
    }

    /// Herfindahl–Hirschman index on the 0–10 000 scale.
    var herfindahlIndex: Int { Int((sumOfSquaredWeights * 10_000).rounded()) }

    /// How many equally sized positions would be this concentrated.
    var effectiveCompanyCount: Double {
        sumOfSquaredWeights > 0 ? 1 / sumOfSquaredWeights : 0
    }
}
