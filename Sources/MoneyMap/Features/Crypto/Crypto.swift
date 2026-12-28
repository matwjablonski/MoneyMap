import Foundation

enum CryptoTradeKind: String, Codable, CaseIterable {
    case buy
    case sell

    var title: String { self == .buy ? "Zakup" : "Sprzedaż" }
}

struct CryptoTrade: Identifiable, Codable, Equatable {
    var id: String
    var date: String
    var kind: CryptoTradeKind
    var quantityUnits: Int
    var amountCents: Int
    var sourceHoldingID: String? = nil
}

struct CryptoHolding: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var quantityUnits: Int
}

enum CryptoQuoteSource: String, Codable {
    case manual
    case coinbase
}

struct CryptoAsset: Identifiable, Codable, Equatable {
    var id: String
    var symbol: String
    var name: String
    var trades: [CryptoTrade]
    var holdings: [CryptoHolding]
    var pricePerUnitPLNUnits: Int
    var quoteSource: CryptoQuoteSource? = nil
    var quoteFetchedAt: String? = nil

    var boughtUnits: Int { trades.filter { $0.kind == .buy }.reduce(0) { $0 + $1.quantityUnits } }
    var soldUnits: Int { trades.filter { $0.kind == .sell }.reduce(0) { $0 + $1.quantityUnits } }
    var remainingUnits: Int { boughtUnits - soldUnits }
    var heldUnits: Int { holdings.reduce(0) { $0 + $1.quantityUnits } }
    var unallocatedUnits: Int { max(0, remainingUnits - heldUnits) }
    var valueCents: Int {
        MetalUnits.rounded(Decimal(remainingUnits) * Decimal(pricePerUnitPLNUnits)
                           / 100_000_000_000_000) ?? 0
    }

    private func validTrades(_ candidate: [CryptoTrade]) -> Bool {
        guard candidate.allSatisfy({ $0.quantityUnits > 0 && $0.amountCents >= 0 && !$0.date.isEmpty }) else {
            return false
        }
        var balance = 0
        for trade in candidate.sorted(by: {
            $0.date == $1.date ? $0.kind == .buy && $1.kind == .sell : $0.date < $1.date
        }) {
            if trade.kind == .buy {
                guard balance <= Int.max - trade.quantityUnits else { return false }
                balance += trade.quantityUnits
            } else {
                guard trade.quantityUnits <= balance else { return false }
                balance -= trade.quantityUnits
            }
        }
        return true
    }

    mutating func upsertTrade(_ trade: CryptoTrade) -> Bool {
        var candidate = trades
        if let index = candidate.firstIndex(where: { $0.id == trade.id }) {
            if candidate[index].kind != trade.kind ||
                (trade.kind == .sell && candidate[index].sourceHoldingID != trade.sourceHoldingID) {
                return false
            }
            candidate[index] = trade
        } else {
            candidate.append(trade)
        }
        guard validTrades(candidate) else { return false }
        let nextBalance = candidate.filter { $0.kind == .buy }.reduce(0) { $0 + $1.quantityUnits }
            - candidate.filter { $0.kind == .sell }.reduce(0) { $0 + $1.quantityUnits }
        guard adjustStorageForBalanceChange(nextBalance: nextBalance,
                                            sourceHoldingID: trade.kind == .sell ? trade.sourceHoldingID : nil)
        else { return false }
        trades = candidate
        return true
    }

    mutating func removeTrade(id: String) -> Bool {
        guard let index = trades.firstIndex(where: { $0.id == id }) else { return false }
        var candidate = trades
        let removed = candidate[index]
        candidate.remove(at: index)
        guard validTrades(candidate) else { return false }
        let nextBalance = candidate.filter { $0.kind == .buy }.reduce(0) { $0 + $1.quantityUnits }
            - candidate.filter { $0.kind == .sell }.reduce(0) { $0 + $1.quantityUnits }
        guard adjustStorageForBalanceChange(nextBalance: nextBalance,
                                            sourceHoldingID: removed.kind == .sell ? removed.sourceHoldingID : nil)
        else { return false }
        trades = candidate
        return true
    }

    mutating func upsertHolding(_ holding: CryptoHolding) -> Bool {
        guard !holding.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              holding.quantityUnits >= 0 else { return false }
        let other = holdings.filter { $0.id != holding.id }.reduce(0) { $0 + $1.quantityUnits }
        guard other <= remainingUnits, holding.quantityUnits <= remainingUnits - other else { return false }
        if let index = holdings.firstIndex(where: { $0.id == holding.id }) {
            holdings[index] = holding
        } else {
            holdings.append(holding)
        }
        return true
    }

    mutating func removeHolding(id: String) -> Bool {
        guard let index = holdings.firstIndex(where: { $0.id == id }) else { return false }
        holdings.remove(at: index)
        return true
    }

    mutating func setAllocations(_ amounts: [String: Int]) -> Bool {
        guard amounts.count == holdings.count,
              Set(amounts.keys) == Set(holdings.map(\.id)),
              amounts.values.allSatisfy({ $0 >= 0 }) else { return false }
        var remaining = remainingUnits
        for holding in holdings {
            guard let amount = amounts[holding.id], amount <= remaining else { return false }
            remaining -= amount
        }
        for index in holdings.indices {
            holdings[index].quantityUnits = amounts[holdings[index].id]!
        }
        return true
    }

    private mutating func adjustStorageForBalanceChange(nextBalance: Int,
                                                        sourceHoldingID: String?) -> Bool {
        let removedUnits = remainingUnits - nextBalance
        if removedUnits < 0 {
            if let sourceHoldingID, let index = holdings.firstIndex(where: { $0.id == sourceHoldingID }) {
                guard holdings[index].quantityUnits <= Int.max + removedUnits else { return false }
                holdings[index].quantityUnits -= removedUnits
            }
            return true
        }
        guard removedUnits > 0 else { return true }
        if let sourceHoldingID {
            guard let index = holdings.firstIndex(where: { $0.id == sourceHoldingID }),
                  holdings[index].quantityUnits >= removedUnits else { return false }
            holdings[index].quantityUnits -= removedUnits
        } else {
            guard unallocatedUnits >= removedUnits else { return false }
        }
        return true
    }
}

enum CryptoQuantity {
    static func parse(_ text: String) -> Int? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty,
              normalized.filter({ $0 == "." }).count <= 1,
              normalized.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              let value = Decimal(string: normalized), value >= 0 else { return nil }
        let units = value * 100_000_000
        guard units <= Decimal(Int.max),
              units == Decimal(Int(truncating: NSDecimalNumber(decimal: units))) else { return nil }
        return NSDecimalNumber(decimal: units).intValue
    }

    static func format(_ units: Int) -> String {
        let value = Decimal(units) / 100_000_000
        return NSDecimalNumber(decimal: value).stringValue.replacingOccurrences(of: ".", with: ",")
    }
}

extension BudgetDocument {
    var allCryptoAssets: [CryptoAsset] { cryptoAssets ?? [] }

    @discardableResult
    mutating func upsertCryptoAsset(_ asset: CryptoAsset) -> Bool {
        let symbol = asset.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !symbol.isEmpty, !asset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              asset.pricePerUnitPLNUnits >= 0,
              !allCryptoAssets.contains(where: { $0.id != asset.id && $0.symbol == symbol }) else { return false }
        var normalized = asset
        normalized.symbol = symbol
        if cryptoAssets == nil { cryptoAssets = [] }
        if let index = cryptoAssets?.firstIndex(where: { $0.id == asset.id }) {
            if cryptoAssets?[index].symbol != symbol {
                normalized.pricePerUnitPLNUnits = 0
                normalized.quoteSource = nil
                normalized.quoteFetchedAt = nil
            }
            cryptoAssets?[index] = normalized
        } else {
            cryptoAssets?.append(normalized)
        }
        return true
    }

    @discardableResult
    mutating func removeCryptoAsset(id: String) -> Bool {
        guard let index = cryptoAssets?.firstIndex(where: { $0.id == id }) else { return false }
        cryptoAssets?.remove(at: index)
        return true
    }

    @discardableResult
    mutating func updateCryptoAsset(id: String, _ change: (inout CryptoAsset) -> Bool) -> Bool {
        guard let index = cryptoAssets?.firstIndex(where: { $0.id == id }) else { return false }
        var asset = cryptoAssets![index]
        guard change(&asset) else { return false }
        cryptoAssets?[index] = asset
        return true
    }
}
