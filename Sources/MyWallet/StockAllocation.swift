import Foundation

struct StockAllocationSlice: Identifiable, Equatable {
    let id: String
    let valueCents: Int
    let companyCount: Int
}

enum StockAllocationDimension: String, Codable, Identifiable {
    case sector, country
    var id: String { rawValue }
}

struct StockAllocationTarget: Codable, Equatable {
    let id: String
    let basisPoints: Int
}

struct StockAllocationTargetPlan: Codable, Equatable {
    let account: StockAccount
    let dimension: StockAllocationDimension
    let targets: [StockAllocationTarget]
}

enum StockTargetStatus: Equatable {
    case above, below, onTarget

    static func actualTenthsPercent(valueCents: Int, totalCents: Int) -> Int {
        guard valueCents > 0, totalCents > 0 else { return 0 }
        var amount = Decimal(valueCents) * 1_000 / Decimal(totalCents)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &amount, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    static func compare(valueCents: Int, totalCents: Int, targetBasisPoints: Int) -> Self {
        let actual = actualTenthsPercent(valueCents: valueCents, totalCents: totalCents)
        let target = (targetBasisPoints + 5) / 10
        if actual > target { return .above }
        if actual < target { return .below }
        return .onTarget
    }
}

private let initialIKESectorShares: [(StockSector, Int)] = [
    (.technology, 1_800), (.finance, 1_500), (.energy, 900), (.realEstate, 800),
    (.telecommunications, 500), (.consumer, 900), (.healthcare, 900), (.industry, 700),
    (.materials, 500), (.utilities, 400), (.transport, 300), (.renewableEnergy, 300),
    (.media, 300), (.esg, 200)
]
private let initialIKESectorTargets = initialIKESectorShares.map {
    StockAllocationTarget(id: $0.0.rawValue, basisPoints: $0.1)
}

extension BudgetDocument {
    func stockTargets(account: StockAccount, dimension: StockAllocationDimension) -> [StockAllocationTarget] {
        if stockAllocationTargets == nil && account == .ike && dimension == .sector {
            return initialIKESectorTargets
        }
        return stockAllocationTargets?.first(where: { $0.account == account && $0.dimension == dimension })?.targets ?? []
    }

    @discardableResult
    mutating func setStockTargets(_ targets: [StockAllocationTarget], account: StockAccount,
                                  dimension: StockAllocationDimension) -> Bool {
        guard targets.isEmpty || targets.reduce(0, { $0 + $1.basisPoints }) == 10_000 else { return false }
        guard Set(targets.map(\.id)).count == targets.count,
              targets.allSatisfy({ target in
                  target.basisPoints > 0 && (dimension == .sector
                      ? StockSector(rawValue: target.id) != nil
                      : Locale.Region.isoRegions.contains(Locale.Region(target.id)))
              }) else { return false }
        if stockAllocationTargets == nil {
            stockAllocationTargets = [StockAllocationTargetPlan(account: .ike,
                dimension: .sector, targets: initialIKESectorTargets)]
        }
        stockAllocationTargets?.removeAll(where: { $0.account == account && $0.dimension == dimension })
        if !targets.isEmpty {
            stockAllocationTargets?.append(StockAllocationTargetPlan(account: account,
                                                                      dimension: dimension, targets: targets))
        }
        return true
    }
}

struct StockAllocationSnapshot {
    static let missingClassification = "unclassified"

    let sectorSlices: [StockAllocationSlice]
    let countrySlices: [StockAllocationSlice]
    let totalValueCents: Int
    let excludedSymbols: [String]
    let ownedPositionCount: Int

    init(document: BudgetDocument, account: StockAccount) {
        let instruments = Dictionary(document.allStockInstruments.map { ($0.id, $0) },
                                     uniquingKeysWith: { first, _ in first })
        let owned = document.allStockPositions.filter {
            $0.account == account && $0.remainingShares > 0
        }
        var sectorValues: [String: Int] = [:]
        var countryValues: [String: Int] = [:]
        var sectorCompanies: [String: Set<String>] = [:]
        var countryCompanies: [String: Set<String>] = [:]
        var excluded: [String] = []
        var total = 0

        for position in owned {
            let instrument = position.instrumentID.flatMap { instruments[$0] }
            let sector = instrument?.sector?.rawValue ?? Self.missingClassification
            let country = instrument?.countryCode ?? Self.missingClassification
            let companyKey = position.instrumentID ?? position.symbol
            sectorCompanies[sector, default: []].insert(companyKey)
            countryCompanies[country, default: []].insert(companyKey)
            guard position.pricePerShareTenThousandthPLN > 0, position.valueCents > 0 else {
                excluded.append(position.symbol)
                continue
            }
            sectorValues[sector, default: 0] += position.valueCents
            countryValues[country, default: 0] += position.valueCents
            total += position.valueCents
        }

        sectorSlices = Self.slices(sectorValues, companies: sectorCompanies)
        countrySlices = Self.slices(countryValues, companies: countryCompanies)
        totalValueCents = total
        excludedSymbols = Array(Set(excluded)).sorted()
        ownedPositionCount = owned.count
    }

    private static func slices(_ values: [String: Int], companies: [String: Set<String>]) -> [StockAllocationSlice] {
        Set(values.keys).union(companies.keys).map {
            StockAllocationSlice(id: $0, valueCents: values[$0] ?? 0, companyCount: companies[$0]?.count ?? 0)
        }
            .sorted { $0.valueCents == $1.valueCents ? $0.id < $1.id : $0.valueCents > $1.valueCents }
    }
}
