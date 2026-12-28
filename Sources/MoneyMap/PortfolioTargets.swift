import Foundation

enum PortfolioAssetClass: String, Codable, CaseIterable, Identifiable {
    case stocks, crypto, gold, silver, cash, savings, deposits, bonds, realEstate, insurance

    var id: String { rawValue }
    var title: String {
        switch self {
        case .stocks: return "Akcje"
        case .crypto: return "Kryptowaluty"
        case .gold: return "Złoto"
        case .silver: return "Srebro"
        case .cash: return "Gotówka"
        case .savings: return "Konta oszczędnościowe"
        case .deposits: return "Lokaty"
        case .bonds: return "Obligacje"
        case .realEstate: return "Nieruchomości"
        case .insurance: return "Ubezpieczenia (gwarantowany wykup)"
        }
    }

    /// Maps the asset ids used by `OverviewFinanceSnapshot` to a class.
    init?(overviewAssetID id: String) {
        switch id {
        case "Złoto": self = .gold
        case "Srebro": self = .silver
        case "crypto": self = .crypto
        case "cash", "broker-cash": self = .cash
        case "insurance": self = .insurance
        case "savings": self = .savings
        case "deposits": self = .deposits
        case "bonds": self = .bonds
        case "real-estate": self = .realEstate
        default:
            guard id.hasPrefix("stocks-") else { return nil }
            self = .stocks
        }
    }
}

enum PortfolioCountries {
    /// Real countries only: ISO regions without macro-regions such as "EU" or "142".
    static let codes: [String] = Locale.Region.isoRegions
        .filter { $0.identifier.count == 2 && $0.subRegions.isEmpty && $0.identifier.allSatisfy(\.isLetter) }
        .map(\.identifier)

    static func isCountry(_ code: String) -> Bool { codes.contains(code) }
}

enum PortfolioTargetDimension: String, Codable, CaseIterable, Identifiable {
    case assetClass, sector, country
    var id: String { rawValue }
}

/// Whole-portfolio targets in basis points. Asset classes are measured against the
/// value of the classes that have a target; sectors and countries against the stock
/// portfolio of all accounts together.
struct PortfolioTargetSet: Codable, Equatable {
    var assetClasses: [StockAllocationTarget] = []
    var sectors: [StockAllocationTarget] = []
    var countries: [StockAllocationTarget] = []

    func targets(for dimension: PortfolioTargetDimension) -> [StockAllocationTarget] {
        switch dimension {
        case .assetClass: return assetClasses
        case .sector: return sectors
        case .country: return countries
        }
    }
}

extension BudgetDocument {
    func portfolioTargets(_ dimension: PortfolioTargetDimension) -> [StockAllocationTarget] {
        portfolioTargets?.targets(for: dimension) ?? []
    }

    @discardableResult
    mutating func setPortfolioTargets(_ targets: [StockAllocationTarget],
                                      dimension: PortfolioTargetDimension) -> Bool {
        guard targets.isEmpty || targets.reduce(0, { $0 + $1.basisPoints }) == 10_000,
              Set(targets.map(\.id)).count == targets.count,
              targets.allSatisfy({ target in
                  guard target.basisPoints > 0 else { return false }
                  switch dimension {
                  case .assetClass: return PortfolioAssetClass(rawValue: target.id) != nil
                  case .sector: return StockSector(rawValue: target.id) != nil
                  case .country: return PortfolioCountries.isCountry(target.id)
                  }
              }) else { return false }
        var set = portfolioTargets ?? PortfolioTargetSet()
        switch dimension {
        case .assetClass: set.assetClasses = targets
        case .sector: set.sectors = targets
        case .country: set.countries = targets
        }
        portfolioTargets = set.assetClasses.isEmpty && set.sectors.isEmpty && set.countries.isEmpty ? nil : set
        return true
    }
}

extension BudgetStore {
    @discardableResult
    func savePortfolioTargets(_ targets: [StockAllocationTarget], dimension: PortfolioTargetDimension) -> Bool {
        guard document.setPortfolioTargets(targets, dimension: dimension) else { return false }
        save()
        return true
    }
}
