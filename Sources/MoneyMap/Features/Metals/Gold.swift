import Foundation

struct GoldPurchase: Identifiable, Codable, Equatable {
    var id: String
    var date: String
    var quantityTenThousandthGrams: Int
    var pricePerGramCents: Int
    var amountCents: Int
}

struct GoldHolding: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var quantityTenThousandthGrams: Int
    var quantityTenThousandthOunces: Int
}

enum MetalUnits {
    static let gramsPerOunce = Decimal(string: "31.1035")!

    static func ounces(fromGrams units: Int) -> Int? {
        rounded(Decimal(units) / gramsPerOunce)
    }

    static func grams(fromOunces units: Int) -> Int? {
        rounded(Decimal(units) * gramsPerOunce)
    }

    static func valueCents(grams: Int, pricePerOunceCents: Int) -> Int {
        rounded(Decimal(grams) * Decimal(pricePerOunceCents) / (10_000 * gramsPerOunce)) ?? 0
    }

    static func rounded(_ value: Decimal, mode: NSDecimalNumber.RoundingMode = .plain) -> Int? {
        var source = value
        var result = Decimal()
        NSDecimalRound(&result, &source, 0, mode)
        guard result >= 0, result <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: result).intValue
    }
}

enum GoldQuantity {
    private static let gramsPerOunce = Decimal(string: "31.1035")!

    static func format(_ units: Int) -> String {
        let value = Double(units) / 10_000
        return value.formatted(.number.locale(Locale(identifier: "pl_PL")).precision(.fractionLength(0...4)))
    }

    static func parse(_ text: String) -> Int? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty,
              normalized.filter({ $0 == "." }).count <= 1,
              normalized.allSatisfy({ $0.isNumber || $0 == "." }),
              let value = Decimal(string: normalized), value >= 0 else { return nil }
        let units = value * 10_000
        guard units <= Decimal(Int.max),
              units == Decimal(Int(truncating: NSDecimalNumber(decimal: units))) else { return nil }
        return NSDecimalNumber(decimal: units).intValue
    }

    static func grams(fromOunces units: Int) -> Int? {
        roundedUnits(Decimal(units) * gramsPerOunce)
    }

    static func ounces(fromGrams units: Int) -> Int? {
        roundedUnits(Decimal(units) / gramsPerOunce)
    }

    private static func roundedUnits(_ value: Decimal) -> Int? {
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 0, .plain)
        guard rounded >= 0, rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

enum GoldQuoteSource: String, Codable {
    case spreadsheet
    case nbp
    case manual
    case silverSpot
}

struct GoldPortfolio: Codable, Equatable {
    var purchases: [GoldPurchase]
    var holdings: [GoldHolding]
    var pricePerOunceCents: Int
    var sourceDescription: String?
    var quoteSource: GoldQuoteSource? = nil
    var quoteDate: String? = nil
    var quotedPricePerGramCents: Int? = nil
    var exchangeRateDate: String? = nil
    var allocationVersion: Int? = nil

    var effectiveQuoteSource: GoldQuoteSource {
        quoteSource ?? .manual
    }

    var purchasedTenThousandthGrams: Int { purchases.reduce(0) { $0 + $1.quantityTenThousandthGrams } }
    var heldTenThousandthGrams: Int { holdings.reduce(0) { $0 + $1.quantityTenThousandthGrams } }
    var unallocatedTenThousandthGrams: Int { max(0, purchasedTenThousandthGrams - heldTenThousandthGrams) }
    var spentCents: Int { purchases.reduce(0) { $0 + $1.amountCents } }
    var averagePricePerGramCents: Int? {
        guard !purchases.isEmpty else { return nil }
        return Int((Double(purchases.reduce(0) { $0 + $1.pricePerGramCents }) / Double(purchases.count)).rounded())
    }
    var weightedPricePerGramCents: Int? {
        guard purchasedTenThousandthGrams > 0 else { return nil }
        return Int((Double(spentCents) * 10_000 / Double(purchasedTenThousandthGrams)).rounded())
    }
    func valueCents(of holding: GoldHolding) -> Int {
        MetalUnits.valueCents(grams: holding.quantityTenThousandthGrams,
                              pricePerOunceCents: pricePerOunceCents)
    }
    var valueCents: Int {
        holdings.reduce(0) { $0 + valueCents(of: $1) }
        + MetalUnits.valueCents(grams: unallocatedTenThousandthGrams,
                                pricePerOunceCents: pricePerOunceCents)
    }
    var gainCents: Int { valueCents - spentCents }
    var pricePerGramCents: Int {
        quotedPricePerGramCents ?? Int((Double(pricePerOunceCents) / 31.1035).rounded())
    }

    mutating func applyNBPQuote(_ quote: NBPGoldQuote) {
        pricePerOunceCents = quote.pricePerOunceCents
        quotedPricePerGramCents = quote.pricePerGramCents
        quoteDate = quote.date
        quoteSource = .nbp
        exchangeRateDate = nil
    }

    mutating func applySilverQuote(_ quote: SilverSpotQuote) {
        pricePerOunceCents = quote.pricePerOunceCents
        quotedPricePerGramCents = nil
        quoteDate = quote.updatedAt
        exchangeRateDate = quote.exchangeRateDate
        quoteSource = .silverSpot
    }

    @discardableResult
    mutating func migrateAllocationsIfNeeded() -> Bool {
        guard allocationVersion != 1 else { return false }
        fitHoldingsToPurchases()
        allocationVersion = 1
        return true
    }

    mutating func fitHoldingsToPurchases() {
        let total = purchasedTenThousandthGrams
        let allocated = heldTenThousandthGrams
        if allocated > total, allocated > 0 {
            var remaining = total
            for index in holdings.indices {
                let amount = index == holdings.count - 1 ? remaining :
                    (MetalUnits.rounded(Decimal(holdings[index].quantityTenThousandthGrams)
                                        * Decimal(total) / Decimal(allocated), mode: .down) ?? 0)
                holdings[index].quantityTenThousandthGrams = amount
                remaining -= amount
            }
        }
        for index in holdings.indices {
            holdings[index].quantityTenThousandthOunces =
                MetalUnits.ounces(fromGrams: holdings[index].quantityTenThousandthGrams) ?? 0
        }
    }

    mutating func setAllocations(_ amounts: [String: Int]) -> Bool {
        guard amounts.count == holdings.count,
              Set(amounts.keys) == Set(holdings.map(\.id)),
              amounts.values.allSatisfy({ $0 >= 0 }) else { return false }
        var remaining = purchasedTenThousandthGrams
        for holding in holdings {
            guard let amount = amounts[holding.id], amount <= remaining else { return false }
            remaining -= amount
        }
        for index in holdings.indices {
            let amount = amounts[holdings[index].id]!
            holdings[index].quantityTenThousandthGrams = amount
            holdings[index].quantityTenThousandthOunces = MetalUnits.ounces(fromGrams: amount) ?? 0
        }
        return true
    }
}

typealias MetalPortfolio = GoldPortfolio
typealias MetalPurchase = GoldPurchase
typealias MetalHolding = GoldHolding

enum InvestmentMetal: String, CaseIterable, Identifiable {
    case gold = "Złoto"
    case silver = "Srebro"

    var id: String { rawValue }
    var purchaseName: String { self == .gold ? "złota" : "srebra" }
}

extension BudgetDocument {
    @discardableResult
    mutating func importGoldIfNeeded(_ source: GoldPortfolio) -> Bool {
        guard didImportGold != true else { return false }
        if gold == nil { gold = source }
        didImportGold = true
        return true
    }

    @discardableResult
    mutating func upsertGoldPurchase(_ purchase: GoldPurchase) -> Bool {
        guard purchase.quantityTenThousandthGrams > 0, purchase.pricePerGramCents >= 0,
              purchase.amountCents >= 0, !purchase.date.isEmpty, gold != nil else { return false }
        if let index = gold?.purchases.firstIndex(where: { $0.id == purchase.id }) {
            gold?.purchases[index] = purchase
        } else {
            gold?.purchases.append(purchase)
        }
        gold?.fitHoldingsToPurchases()
        return true
    }

    @discardableResult
    mutating func removeGoldPurchase(id: String) -> Bool {
        guard let index = gold?.purchases.firstIndex(where: { $0.id == id }) else { return false }
        gold?.purchases.remove(at: index)
        gold?.fitHoldingsToPurchases()
        return true
    }

    @discardableResult
    mutating func upsertGoldHolding(_ holding: GoldHolding) -> Bool {
        guard !holding.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              holding.quantityTenThousandthGrams >= 0, let gold else { return false }
        let otherAllocated = gold.holdings.filter { $0.id != holding.id }
            .reduce(0) { $0 + $1.quantityTenThousandthGrams }
        guard otherAllocated <= gold.purchasedTenThousandthGrams,
              holding.quantityTenThousandthGrams <= gold.purchasedTenThousandthGrams - otherAllocated,
              let ounces = MetalUnits.ounces(fromGrams: holding.quantityTenThousandthGrams) else { return false }
        var normalized = holding
        normalized.quantityTenThousandthOunces = ounces
        if let index = self.gold?.holdings.firstIndex(where: { $0.id == holding.id }) {
            self.gold?.holdings[index] = normalized
        } else {
            self.gold?.holdings.append(normalized)
        }
        return true
    }

    @discardableResult
    mutating func removeGoldHolding(id: String) -> Bool {
        guard let index = gold?.holdings.firstIndex(where: { $0.id == id }) else { return false }
        gold?.holdings.remove(at: index)
        return true
    }

    mutating func initializeSilverIfNeeded() -> Bool {
        guard silver == nil else { return false }
        silver = MetalPortfolio(purchases: [], holdings: [], pricePerOunceCents: 0,
                                sourceDescription: nil, quoteSource: .silverSpot)
        return true
    }

    /// Gives a business context empty gold and silver portfolios priced from NBP and the silver spot
    /// service, so metals can be added there; the personal context keeps its own import and migrations.
    @discardableResult
    mutating func initializeBusinessMetalsIfNeeded() -> Bool {
        var changed = false
        if gold == nil {
            gold = GoldPortfolio(purchases: [], holdings: [], pricePerOunceCents: 0, sourceDescription: nil,
                                 quoteSource: .nbp, allocationVersion: 1)
            changed = true
        }
        if silver == nil {
            silver = MetalPortfolio(purchases: [], holdings: [], pricePerOunceCents: 0, sourceDescription: nil,
                                    quoteSource: .silverSpot, allocationVersion: 1)
            changed = true
        }
        return changed
    }

    func portfolio(for metal: InvestmentMetal) -> MetalPortfolio? {
        metal == .gold ? gold : silver
    }

    @discardableResult
    mutating func upsertSilverPurchase(_ purchase: MetalPurchase) -> Bool {
        guard purchase.quantityTenThousandthGrams > 0, purchase.pricePerGramCents >= 0,
              purchase.amountCents >= 0, !purchase.date.isEmpty, silver != nil else { return false }
        if let index = silver?.purchases.firstIndex(where: { $0.id == purchase.id }) {
            silver?.purchases[index] = purchase
        } else {
            silver?.purchases.append(purchase)
        }
        silver?.fitHoldingsToPurchases()
        return true
    }

    @discardableResult
    mutating func removeSilverPurchase(id: String) -> Bool {
        guard let index = silver?.purchases.firstIndex(where: { $0.id == id }) else { return false }
        silver?.purchases.remove(at: index)
        silver?.fitHoldingsToPurchases()
        return true
    }

    @discardableResult
    mutating func upsertSilverHolding(_ holding: MetalHolding) -> Bool {
        guard !holding.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              holding.quantityTenThousandthGrams >= 0, let silver else { return false }
        let otherAllocated = silver.holdings.filter { $0.id != holding.id }
            .reduce(0) { $0 + $1.quantityTenThousandthGrams }
        guard otherAllocated <= silver.purchasedTenThousandthGrams,
              holding.quantityTenThousandthGrams <= silver.purchasedTenThousandthGrams - otherAllocated,
              let ounces = MetalUnits.ounces(fromGrams: holding.quantityTenThousandthGrams) else { return false }
        var normalized = holding
        normalized.quantityTenThousandthOunces = ounces
        if let index = self.silver?.holdings.firstIndex(where: { $0.id == holding.id }) {
            self.silver?.holdings[index] = normalized
        } else {
            self.silver?.holdings.append(normalized)
        }
        return true
    }

    @discardableResult
    mutating func removeSilverHolding(id: String) -> Bool {
        guard let index = silver?.holdings.firstIndex(where: { $0.id == id }) else { return false }
        silver?.holdings.remove(at: index)
        return true
    }

    @discardableResult
    mutating func setMetalAllocations(_ amounts: [String: Int], for metal: InvestmentMetal) -> Bool {
        switch metal {
        case .gold: return gold?.setAllocations(amounts) ?? false
        case .silver: return silver?.setAllocations(amounts) ?? false
        }
    }
}
