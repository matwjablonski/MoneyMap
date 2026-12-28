import Foundation

enum StockFilterChoice<Value: Hashable>: Hashable {
    case all
    /// Companies with this classification not filled in yet.
    case missing
    case value(Value)

    func matches(_ candidate: Value?) -> Bool {
        switch self {
        case .all: return true
        case .missing: return candidate == nil
        case .value(let value): return candidate == value
        }
    }
}

struct StockFilter: Equatable {
    var country: StockFilterChoice<String> = .all
    var sector: StockFilterChoice<StockSector> = .all

    func matches(_ instrument: StockInstrument) -> Bool {
        country.matches(instrument.countryCode) && sector.matches(instrument.sector)
    }
}

extension BudgetDocument {
    /// Companies with transactions on the account, split into those still held and those fully sold.
    func stockInstruments(on account: StockAccount) -> (held: [StockInstrument], sold: [StockInstrument]) {
        var held: [StockInstrument] = []
        var sold: [StockInstrument] = []
        for instrument in allStockInstruments.sorted(by: { $0.symbol < $1.symbol }) {
            guard let position = stockPosition(instrumentID: instrument.id, account: account),
                  !position.trades.isEmpty else { continue }
            if position.remainingShares > 0 { held.append(instrument) } else { sold.append(instrument) }
        }
        return (held, sold)
    }

    /// Companies from the shared catalog that have no transactions on the account yet.
    func stockInstruments(notOn account: StockAccount) -> [StockInstrument] {
        let traded = Set(allStockPositions.filter { $0.account == account && !$0.trades.isEmpty }
            .compactMap(\.instrumentID))
        return allStockInstruments.filter { !traded.contains($0.id) }.sorted { $0.symbol < $1.symbol }
    }
}
