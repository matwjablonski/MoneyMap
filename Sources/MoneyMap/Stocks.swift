import Foundation

enum StockAccount: String, CaseIterable, Codable, Identifiable {
    case ike
    case ikze
    case brokerage

    var id: String { rawValue }
    var title: String {
        switch self {
        case .ike: return "IKE"
        case .ikze: return "IKZE"
        case .brokerage: return "Rachunek zwykły"
        }
    }
}

enum StockTradeKind: String, Codable {
    case buy
    case sell

    var title: String { self == .buy ? "Zakup" : "Sprzedaż" }
}

enum StockCurrency: String, CaseIterable, Codable, Identifiable {
    case pln = "PLN"
    case eur = "EUR"
    case usd = "USD"
    case gbp = "GBP"
    case chf = "CHF"
    case gbpPence = "GBp"

    var id: String { rawValue }
    var nbpCode: String { self == .gbpPence ? "GBP" : rawValue }
}

enum StockSector: String, CaseIterable, Codable, Identifiable {
    case technology, finance, energy, realEstate, telecommunications, consumer
    case healthcare, industry, materials, utilities, transport, renewableEnergy
    case media, esg

    var id: String { rawValue }
    var title: String {
        switch self {
        case .technology: return "Technologia"
        case .finance: return "Finanse"
        case .energy: return "Energetyka"
        case .realEstate: return "Nieruchomości"
        case .telecommunications: return "Telekomunikacja"
        case .consumer: return "Konsumpcja"
        case .healthcare: return "Ochrona zdrowia"
        case .industry: return "Przemysł"
        case .materials: return "Surowce"
        case .utilities: return "Usługi publiczne"
        case .transport: return "Transport i logistyka"
        case .renewableEnergy: return "Energia odnawialna i zielone technologie"
        case .media: return "Media i rozrywka"
        case .esg: return "ESG (Environmental, Social, Governance)"
        }
    }
}

struct StockTrade: Identifiable, Equatable {
    var id: String
    var date: String
    var kind: StockTradeKind
    var quantityHundredMillionthShares: Int
    var amountCents: Int
    var platform: String? = nil
    var currency: StockCurrency? = nil
    var amountPLNCents: Int? = nil
    /// Commission already contained in the amount, in the transaction currency.
    var feeCents: Int? = nil

    var effectiveCurrency: StockCurrency { currency ?? .pln }
    var effectiveAmountPLNCents: Int { amountPLNCents ?? amountCents }
}

extension StockTrade: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, date, kind, quantityHundredMillionthShares, quantityTenThousandthShares
        case amountCents, platform, currency, amountPLNCents, feeCents
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        date = try container.decode(String.self, forKey: .date)
        kind = try container.decode(StockTradeKind.self, forKey: .kind)
        if let quantity = try container.decodeIfPresent(Int.self, forKey: .quantityHundredMillionthShares) {
            quantityHundredMillionthShares = quantity
        } else {
            let oldQuantity = try container.decode(Int.self, forKey: .quantityTenThousandthShares)
            let (converted, overflow) = oldQuantity.multipliedReportingOverflow(by: 10_000)
            guard !overflow else {
                throw DecodingError.dataCorruptedError(forKey: .quantityTenThousandthShares,
                                                       in: container, debugDescription: "Ilość akcji jest zbyt duża.")
            }
            quantityHundredMillionthShares = converted
        }
        amountCents = try container.decode(Int.self, forKey: .amountCents)
        platform = try container.decodeIfPresent(String.self, forKey: .platform)
        currency = try container.decodeIfPresent(StockCurrency.self, forKey: .currency)
        amountPLNCents = try container.decodeIfPresent(Int.self, forKey: .amountPLNCents)
        feeCents = try container.decodeIfPresent(Int.self, forKey: .feeCents)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(date, forKey: .date)
        try container.encode(kind, forKey: .kind)
        try container.encode(quantityHundredMillionthShares, forKey: .quantityHundredMillionthShares)
        try container.encode(amountCents, forKey: .amountCents)
        try container.encodeIfPresent(platform, forKey: .platform)
        try container.encodeIfPresent(currency, forKey: .currency)
        try container.encodeIfPresent(amountPLNCents, forKey: .amountPLNCents)
        try container.encodeIfPresent(feeCents, forKey: .feeCents)
    }
}

struct StockFinancialResult {
    let remainingCostCents: Int
    let realizedProfitCents: Int
    let unrealizedProfitCents: Int?

    var totalProfitCents: Int? {
        guard let unrealizedProfitCents else { return nil }
        let (total, overflow) = realizedProfitCents.addingReportingOverflow(unrealizedProfitCents)
        return overflow ? nil : total
    }
}

struct StockPlatformHolding: Identifiable {
    let id: String
    let name: String
    let shares: Int
}

struct StockInstrument: Identifiable, Codable, Equatable {
    var id: String
    var symbol: String
    var name: String
    var pricePerShareTenThousandthPLN: Int
    var countryCode: String? = nil
    var sector: StockSector? = nil
    var quoteSymbol: String? = nil
    var quotePriceTenThousandthCurrencyUnits: Int? = nil
    var quoteCurrency: StockCurrency? = nil
    var quotePriceUnit: StockQuotePriceUnit? = nil
    var quoteTimestamp: String? = nil
    var quoteExchange: String? = nil
    var exchangeRateDate: String? = nil
    var dividends: DividendHistory? = nil
}

struct StockPosition: Identifiable, Codable, Equatable {
    var id: String
    var symbol: String
    var name: String
    var account: StockAccount
    var trades: [StockTrade]
    var pricePerShareTenThousandthPLN: Int
    var instrumentID: String? = nil

    var boughtShares: Int {
        trades.filter { $0.kind == .buy }.reduce(0) { $0 + $1.quantityHundredMillionthShares }
    }
    var soldShares: Int {
        trades.filter { $0.kind == .sell }.reduce(0) { $0 + $1.quantityHundredMillionthShares }
    }
    var remainingShares: Int { boughtShares - soldShares }
    static func platformKey(_ name: String?) -> String {
        (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    var platformHoldings: [StockPlatformHolding] {
        var balances: [String: Int] = [:]
        var names: [String: String] = [:]
        for trade in trades.sorted(by: { $0.date < $1.date }) {
            let key = Self.platformKey(trade.platform)
            names[key] = names[key] ?? (key.isEmpty ? "Nieokreślona"
                                         : trade.platform!.trimmingCharacters(in: .whitespacesAndNewlines))
            balances[key, default: 0] += trade.kind == .buy
                ? trade.quantityHundredMillionthShares : -trade.quantityHundredMillionthShares
        }
        return balances.keys.sorted { (names[$0] ?? "") < (names[$1] ?? "") }.map {
            StockPlatformHolding(id: $0, name: names[$0] ?? "Nieokreślona", shares: balances[$0] ?? 0)
        }
    }
    var valueCents: Int {
        MetalUnits.rounded(Decimal(remainingShares) * Decimal(pricePerShareTenThousandthPLN)
                           / 10_000_000_000) ?? 0
    }

    var financialResult: StockFinancialResult? {
        var balances: [String: (shares: Int, cost: Decimal)] = [:]
        var realized = Decimal.zero
        for trade in trades.sorted(by: {
            $0.date == $1.date ? $0.kind == .buy && $1.kind == .sell : $0.date < $1.date
        }) {
            let key = Self.platformKey(trade.platform)
            var balance = balances[key] ?? (0, .zero)
            if trade.kind == .buy {
                balance.shares += trade.quantityHundredMillionthShares
                balance.cost += Decimal(trade.effectiveAmountPLNCents)
            } else {
                guard balance.shares >= trade.quantityHundredMillionthShares else { return nil }
                let soldCost = balance.cost * Decimal(trade.quantityHundredMillionthShares)
                    / Decimal(balance.shares)
                realized += Decimal(trade.effectiveAmountPLNCents) - soldCost
                balance.shares -= trade.quantityHundredMillionthShares
                balance.cost = balance.shares == 0 ? .zero : balance.cost - soldCost
            }
            balances[key] = balance
        }
        let cost = balances.values.reduce(Decimal.zero) { $0 + $1.cost }
        guard let remainingCost = Self.signedRounded(cost),
              let realizedProfit = Self.signedRounded(realized) else { return nil }
        let unrealized = pricePerShareTenThousandthPLN > 0
            ? Self.signedRounded(Decimal(valueCents) - cost) : nil
        return StockFinancialResult(remainingCostCents: remainingCost,
                                    realizedProfitCents: realizedProfit,
                                    unrealizedProfitCents: unrealized)
    }

    private static func signedRounded(_ value: Decimal) -> Int? {
        var source = value
        var result = Decimal()
        NSDecimalRound(&result, &source, 0, .plain)
        guard result >= Decimal(Int.min), result <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: result).intValue
    }

    private func validTrades(_ candidate: [StockTrade]) -> Bool {
        guard candidate.allSatisfy({ $0.quantityHundredMillionthShares > 0 && $0.amountCents >= 0
                                     && !$0.date.isEmpty && ($0.amountPLNCents ?? 0) >= 0
                                     && ($0.feeCents ?? 0) >= 0
                                     && ($0.effectiveCurrency == .pln || $0.amountPLNCents != nil) })
        else { return false }
        var balances: [String: Int] = [:]
        for trade in candidate.sorted(by: {
            $0.date == $1.date ? $0.kind == .buy && $1.kind == .sell : $0.date < $1.date
        }) {
            let key = Self.platformKey(trade.platform)
            let balance = balances[key, default: 0]
            if trade.kind == .buy {
                guard balance <= Int.max - trade.quantityHundredMillionthShares else { return false }
                balances[key] = balance + trade.quantityHundredMillionthShares
            } else {
                guard trade.quantityHundredMillionthShares <= balance else { return false }
                balances[key] = balance - trade.quantityHundredMillionthShares
            }
        }
        return true
    }

    mutating func upsertTrade(_ trade: StockTrade) -> Bool {
        var candidate = trades
        if let index = candidate.firstIndex(where: { $0.id == trade.id }) {
            guard candidate[index].kind == trade.kind else { return false }
            candidate[index] = trade
        } else {
            candidate.append(trade)
        }
        guard validTrades(candidate) else { return false }
        trades = candidate
        return true
    }

    mutating func removeTrade(id: String) -> Bool {
        guard let index = trades.firstIndex(where: { $0.id == id }) else { return false }
        var candidate = trades
        candidate.remove(at: index)
        guard validTrades(candidate) else { return false }
        trades = candidate
        return true
    }
}

private enum StockFixedDecimal {
    static func parse(_ text: String, scale: Int) -> Int? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty,
              normalized.filter({ $0 == "." }).count <= 1,
              normalized.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              let value = Decimal(string: normalized), value >= 0 else { return nil }
        let units = value * Decimal(scale)
        guard units <= Decimal(Int.max),
              units == Decimal(Int(truncating: NSDecimalNumber(decimal: units))) else { return nil }
        return NSDecimalNumber(decimal: units).intValue
    }

    static func format(_ units: Int, scale: Int) -> String {
        NSDecimalNumber(decimal: Decimal(units) / Decimal(scale)).stringValue
            .replacingOccurrences(of: ".", with: ",")
    }
}

enum StockDecimal {
    static func parse(_ text: String) -> Int? { StockFixedDecimal.parse(text, scale: 10_000) }
    static func format(_ units: Int) -> String { StockFixedDecimal.format(units, scale: 10_000) }
}

enum StockShares {
    static func parse(_ text: String) -> Int? { StockFixedDecimal.parse(text, scale: 100_000_000) }
    static func format(_ units: Int) -> String { StockFixedDecimal.format(units, scale: 100_000_000) }
}

extension BudgetDocument {
    var allStockInstruments: [StockInstrument] { stockInstruments ?? [] }
    var allStockPositions: [StockPosition] { stockPositions ?? [] }

    @discardableResult
    mutating func repairNationalGridPenceQuoteIfNeeded() -> Bool {
        var repaired = false
        for index in (stockInstruments ?? []).indices {
            guard var instrument = stockInstruments?[index],
                  (instrument.quoteSymbol ?? instrument.symbol).caseInsensitiveCompare("NG.L") == .orderedSame,
                  instrument.quoteCurrency == .gbp,
                  instrument.quoteExchange?.caseInsensitiveCompare("LSE") == .orderedSame,
                  instrument.quoteTimestamp != nil,
                  (instrument.quotePriceTenThousandthCurrencyUnits ?? 0) > 0,
                  instrument.pricePerShareTenThousandthPLN > 0 else { continue }
            if instrument.quotePriceUnit != .pence {
                guard let corrected = MetalUnits.rounded(
                    Decimal(instrument.pricePerShareTenThousandthPLN) / 100), corrected > 0 else { continue }
                instrument.pricePerShareTenThousandthPLN = corrected
            }
            instrument.quoteCurrency = .gbpPence
            instrument.quotePriceUnit = nil
            stockInstruments?[index] = instrument
            syncStockMetadata(for: instrument)
            repaired = true
        }
        return repaired
    }

    @discardableResult
    mutating func migrateStockCatalogIfNeeded() -> Bool {
        guard stockInstruments == nil else { return false }
        var catalog: [StockInstrument] = []
        for index in (stockPositions ?? []).indices {
            let position = stockPositions![index]
            let symbol = position.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if let existing = catalog.firstIndex(where: { $0.symbol == symbol }) {
                if catalog[existing].pricePerShareTenThousandthPLN == 0 &&
                    position.pricePerShareTenThousandthPLN > 0 {
                    catalog[existing].pricePerShareTenThousandthPLN = position.pricePerShareTenThousandthPLN
                }
                stockPositions?[index].instrumentID = catalog[existing].id
            } else {
                let instrument = StockInstrument(id: UUID().uuidString, symbol: symbol,
                                                 name: position.name,
                                                 pricePerShareTenThousandthPLN:
                                                    position.pricePerShareTenThousandthPLN)
                catalog.append(instrument)
                stockPositions?[index].instrumentID = instrument.id
            }
        }
        stockInstruments = catalog
        for instrument in catalog { syncStockMetadata(for: instrument) }
        return !catalog.isEmpty
    }

    @discardableResult
    mutating func upsertStockInstrument(_ instrument: StockInstrument) -> Bool {
        let symbol = instrument.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let rawCountryCode = instrument.countryCode?.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let countryCode = rawCountryCode?.isEmpty == true ? nil : rawCountryCode
        guard !symbol.isEmpty, !instrument.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              instrument.pricePerShareTenThousandthPLN >= 0,
              (countryCode.map { Locale.Region.isoRegions.contains(Locale.Region($0)) } ?? true),
              !allStockInstruments.contains(where: { $0.id != instrument.id && $0.symbol == symbol })
        else { return false }
        var normalized = instrument
        normalized.symbol = symbol
        normalized.countryCode = countryCode
        if stockInstruments == nil { stockInstruments = [] }
        if let index = stockInstruments?.firstIndex(where: { $0.id == instrument.id }) {
            if stockInstruments?[index].symbol != symbol {
                normalized.pricePerShareTenThousandthPLN = 0
                normalized.clearQuoteDetails()
                normalized.dividends = nil
            } else if stockInstruments?[index].quoteSymbol != normalized.quoteSymbol {
                if stockInstruments?[index].quoteTimestamp != nil {
                    normalized.pricePerShareTenThousandthPLN = 0
                }
                normalized.clearQuoteDetails()
                // Dividends belong to the quoted company, so they go when the symbol does.
                normalized.dividends = nil
            }
            stockInstruments?[index] = normalized
        } else {
            stockInstruments?.append(normalized)
        }
        syncStockMetadata(for: normalized)
        return true
    }

    private mutating func syncStockMetadata(for instrument: StockInstrument) {
        for index in (stockPositions ?? []).indices where stockPositions?[index].instrumentID == instrument.id {
            stockPositions?[index].symbol = instrument.symbol
            stockPositions?[index].name = instrument.name
            stockPositions?[index].pricePerShareTenThousandthPLN = instrument.pricePerShareTenThousandthPLN
        }
    }

    func stockPosition(instrumentID: String, account: StockAccount) -> StockPosition? {
        allStockPositions.first { $0.instrumentID == instrumentID && $0.account == account }
    }

    @discardableResult
    mutating func removeStockInstrument(id: String) -> Bool {
        guard let index = stockInstruments?.firstIndex(where: { $0.id == id }) else { return false }
        stockInstruments?.remove(at: index)
        stockPositions?.removeAll(where: { $0.instrumentID == id })
        return true
    }

    @discardableResult
    mutating func upsertStockTrade(_ trade: StockTrade, instrumentID: String,
                                  account: StockAccount) -> Bool {
        guard let instrument = allStockInstruments.first(where: { $0.id == instrumentID }) else { return false }
        if let index = stockPositions?.firstIndex(where: {
            $0.instrumentID == instrumentID && $0.account == account
        }) {
            return stockPositions?[index].upsertTrade(trade) ?? false
        }
        var position = StockPosition(id: UUID().uuidString, symbol: instrument.symbol,
                                     name: instrument.name, account: account, trades: [],
                                     pricePerShareTenThousandthPLN: instrument.pricePerShareTenThousandthPLN,
                                     instrumentID: instrumentID)
        guard position.upsertTrade(trade) else { return false }
        if stockPositions == nil { stockPositions = [] }
        stockPositions?.append(position)
        return true
    }

    @discardableResult
    mutating func removeStockTrade(id: String, instrumentID: String,
                                   account: StockAccount) -> Bool {
        guard let index = stockPositions?.firstIndex(where: {
            $0.instrumentID == instrumentID && $0.account == account
        }) else { return false }
        guard stockPositions?[index].removeTrade(id: id) == true else { return false }
        if stockPositions?[index].trades.isEmpty == true { stockPositions?.remove(at: index) }
        return true
    }
}

extension StockInstrument {
    mutating func clearQuoteDetails() {
        quotePriceTenThousandthCurrencyUnits = nil
        quoteCurrency = nil
        quotePriceUnit = nil
        quoteTimestamp = nil
        quoteExchange = nil
        exchangeRateDate = nil
    }
}
