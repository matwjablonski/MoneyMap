import Foundation

enum InvestmentIncomeKind: String, CaseIterable, Codable, Identifiable {
    case dividend
    case interest
    case depositInterest
    case bondCoupon
    case cryptoSaleProceeds

    var id: String { rawValue }
    var title: String {
        switch self {
        case .dividend: return "Dywidenda"
        case .interest: return "Odsetki"
        case .depositInterest: return "Lokata"
        case .bondCoupon: return "Kupon obligacji"
        case .cryptoSaleProceeds: return "Sprzedaż krypto (wpływ)"
        }
    }
}

struct InvestmentIncome: Identifiable, Codable, Equatable {
    var id: String
    var date: String
    var kind: InvestmentIncomeKind
    var name: String
    var currency: CashCurrency
    var amountCents: Int
    var amountPLNCents: Int?
    var fxRateDate: String? = nil
    var fxRateTenThousandthsPLN: Int? = nil
    var account: StockAccount?
    var platform: String?
    /// Tax taken before the dividend arrived, in its currency; the amount stays what was received.
    var withheldTaxCents: Int? = nil

    var year: String { String(date.prefix(4)) }
    var effectivePLNCents: Int? { currency == .pln ? amountCents : amountPLNCents }
    var isValid: Bool {
        date.count == 10 && PropertyPeriod.isValid(date) && date <= LoanDates.format(Date()) &&
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && amountCents > 0 &&
        (currency != .pln || amountPLNCents == nil || amountPLNCents == amountCents) &&
        (withheldTaxCents ?? 0) >= 0 &&
        (amountPLNCents.map { $0 >= 0 } ?? true) &&
        (fxRateDate == nil && fxRateTenThousandthsPLN == nil ||
            (currency != .pln && fxRateDate?.count == 10 &&
             PropertyPeriod.isValid(fxRateDate ?? "") && fxRateDate! <= date &&
             (fxRateTenThousandthsPLN ?? 0) > 0 &&
             amountPLNCents == CashRate.valueCents(amountCents: amountCents,
                 rateTenThousandthsPLN: fxRateTenThousandthsPLN ?? 0))) &&
        (platform == nil || (account != nil && !platform!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)) &&
        (kind != .dividend || account != nil)
    }
}

struct InvestmentIncomeYearSummary: Identifiable {
    let year: String
    let entries: [InvestmentIncome]
    var id: String { year }
    var knownPLNCents: Int { entries.compactMap(\.effectivePLNCents).reduce(0, +) }
    var missingPLNCount: Int { entries.filter { $0.effectivePLNCents == nil }.count }
    var amountsByKind: [(kind: InvestmentIncomeKind, knownPLNCents: Int, missingPLNCount: Int)] {
        InvestmentIncomeKind.allCases.map { kind in
            let matching = entries.filter { $0.kind == kind }
            return (kind, matching.compactMap(\.effectivePLNCents).reduce(0, +),
                    matching.filter { $0.effectivePLNCents == nil }.count)
        }
    }
    var foreignAmounts: [(currency: CashCurrency, amountCents: Int)] {
        CashCurrency.allCases.filter { $0 != .pln }.map { currency in
            (currency, entries.filter { $0.currency == currency }.reduce(0) { $0 + $1.amountCents })
        }.filter { $0.amountCents > 0 }
    }
}

enum BrokerCashMovementKind: String, Codable, CaseIterable, Identifiable {
    case deposit
    case withdrawal

    var id: String { rawValue }
    var title: String { self == .deposit ? "Wpłata" : "Wypłata" }
}

struct BrokerCashMovement: Identifiable, Codable, Equatable {
    var id: String
    var date: String
    var kind: BrokerCashMovementKind
    var amountCents: Int
    var note: String
}

struct BrokerCashAccount: Identifiable, Codable, Equatable {
    var id: String
    var account: StockAccount
    var platform: String
    var currency: CashCurrency
    var openingDate: String
    var openingBalanceCents: Int
    var movements: [BrokerCashMovement]

    var isValid: Bool {
        guard !platform.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              openingDate.count == 10, PropertyPeriod.isValid(openingDate),
              openingDate <= LoanDates.format(Date()), openingBalanceCents >= 0,
              Set(movements.map(\.id)).count == movements.count else { return false }
        return movements.allSatisfy {
            $0.date.count == 10 && PropertyPeriod.isValid($0.date) &&
            $0.date > openingDate && $0.date <= LoanDates.format(Date()) && $0.amountCents > 0
        }
    }

    func balanceCents(in document: BudgetDocument, asOf: Date = Date()) -> Int? {
        let cutoff = LoanDates.format(asOf)
        guard openingDate <= cutoff else { return nil }
        guard !hasUnassignedTrades(in: document, asOf: asOf),
              !hasUnassignedIncome(in: document, asOf: asOf) else { return nil }
        var balance = Decimal(openingBalanceCents)
        for movement in movements where movement.date <= cutoff {
            balance += Decimal(movement.amountCents) * (movement.kind == .deposit ? 1 : -1)
        }
        let platformKey = StockPosition.platformKey(platform)
        for position in document.allStockPositions where position.account == account {
            for trade in position.trades where trade.date > openingDate && trade.date <= cutoff &&
                StockPosition.platformKey(trade.platform) == platformKey {
                let tradeAmount: Decimal
                if trade.effectiveCurrency.rawValue == currency.rawValue {
                    tradeAmount = Decimal(trade.amountCents)
                } else if trade.effectiveCurrency == .gbpPence && currency == .gbp {
                    tradeAmount = Decimal(trade.amountCents) / 100
                } else { continue }
                balance += tradeAmount * (trade.kind == .sell ? 1 : -1)
            }
        }
        for income in document.allInvestmentIncome where income.date > openingDate && income.date <= cutoff &&
            income.account == account && income.currency == currency &&
            StockPosition.platformKey(income.platform) == platformKey {
            balance += Decimal(income.amountCents)
        }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &balance, 0, .plain)
        guard rounded >= Decimal(Int.min), rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }

    func valuePLNCents(in document: BudgetDocument, asOf: Date = Date()) -> Int? {
        guard !hasCashLocationOverlap(in: document),
              let balance = balanceCents(in: document, asOf: asOf), balance >= 0 else { return nil }
        return CashRate.valueCents(amountCents: balance,
            rateTenThousandthsPLN: currency == .pln ? 10_000 :
                (document.cashQuote(for: currency)?.rateTenThousandthsPLN ?? 0))
    }

    func hasUnassignedTrades(in document: BudgetDocument, asOf: Date = Date()) -> Bool {
        let cutoff = LoanDates.format(asOf)
        return document.allStockPositions.contains { position in
            position.account == account && position.trades.contains { trade in
                trade.date > openingDate && trade.date <= cutoff &&
                StockPosition.platformKey(trade.platform).isEmpty &&
                (trade.effectiveCurrency.rawValue == currency.rawValue ||
                 (trade.effectiveCurrency == .gbpPence && currency == .gbp))
            }
        }
    }

    func hasUnassignedIncome(in document: BudgetDocument, asOf: Date = Date()) -> Bool {
        let cutoff = LoanDates.format(asOf)
        return document.allInvestmentIncome.contains {
            $0.date > openingDate && $0.date <= cutoff && $0.account == account &&
            $0.currency == currency && StockPosition.platformKey($0.platform).isEmpty
        }
    }

    func hasCashLocationOverlap(in document: BudgetDocument) -> Bool {
        document.allCashPositions.contains {
            $0.currency == currency && StockPosition.platformKey($0.location) == StockPosition.platformKey(platform)
        }
    }
}

extension BudgetDocument {
    var allInvestmentIncome: [InvestmentIncome] { investmentIncomeEntries ?? [] }
    var allBrokerCashAccounts: [BrokerCashAccount] { brokerCashAccounts ?? [] }

    var investmentIncomeYears: [InvestmentIncomeYearSummary] {
        let grouped = Dictionary(grouping: allInvestmentIncome, by: \.year)
        return grouped.keys.sorted(by: >).map {
            InvestmentIncomeYearSummary(year: $0, entries: grouped[$0] ?? [])
        }
    }

    @discardableResult
    mutating func upsertInvestmentIncome(_ entry: InvestmentIncome) -> Bool {
        // A new or renamed dividend must name a company from the Akcje list, so the entries can be tied
        // to holdings. An existing entry keeps working unchanged (for example when its rate is refreshed).
        let existing = allInvestmentIncome.first { $0.id == entry.id }
        let sameCompany = existing.map { $0.kind == entry.kind && $0.name == entry.name } ?? false
        guard entry.isValid,
              entry.kind != .dividend || sameCompany || dividendCompany(named: entry.name) != nil
        else { return false }
        if investmentIncomeEntries == nil { investmentIncomeEntries = [] }
        if let index = investmentIncomeEntries?.firstIndex(where: { $0.id == entry.id }) {
            investmentIncomeEntries?[index] = entry
        } else { investmentIncomeEntries?.append(entry) }
        return true
    }

    @discardableResult
    mutating func removeInvestmentIncome(id: String) -> Bool {
        guard let index = investmentIncomeEntries?.firstIndex(where: { $0.id == id }) else { return false }
        investmentIncomeEntries?.remove(at: index)
        return true
    }

    @discardableResult
    mutating func upsertBrokerCashAccount(_ account: BrokerCashAccount) -> Bool {
        guard account.isValid, !allBrokerCashAccounts.contains(where: {
            $0.id != account.id && $0.account == account.account && $0.currency == account.currency &&
            StockPosition.platformKey($0.platform) == StockPosition.platformKey(account.platform)
        }) else { return false }
        if brokerCashAccounts == nil { brokerCashAccounts = [] }
        if let index = brokerCashAccounts?.firstIndex(where: { $0.id == account.id }) {
            brokerCashAccounts?[index] = account
        } else { brokerCashAccounts?.append(account) }
        return true
    }

    @discardableResult
    mutating func removeBrokerCashAccount(id: String) -> Bool {
        guard let index = brokerCashAccounts?.firstIndex(where: { $0.id == id }) else { return false }
        brokerCashAccounts?.remove(at: index)
        return true
    }

    @discardableResult
    mutating func upsertBrokerCashMovement(_ movement: BrokerCashMovement, accountID: String) -> Bool {
        guard let index = brokerCashAccounts?.firstIndex(where: { $0.id == accountID }) else { return false }
        var account = brokerCashAccounts![index]
        if let movementIndex = account.movements.firstIndex(where: { $0.id == movement.id }) {
            account.movements[movementIndex] = movement
        } else { account.movements.append(movement) }
        return upsertBrokerCashAccount(account)
    }

    @discardableResult
    mutating func removeBrokerCashMovement(id: String, accountID: String) -> Bool {
        guard let index = brokerCashAccounts?.firstIndex(where: { $0.id == accountID }),
              let movementIndex = brokerCashAccounts?[index].movements.firstIndex(where: { $0.id == id })
        else { return false }
        brokerCashAccounts?[index].movements.remove(at: movementIndex)
        return true
    }

    @discardableResult
    mutating func importInvestmentIncomeIfNeeded(_ source: [InvestmentIncome]) -> Bool {
        guard didImportInvestmentIncome != true else { return false }
        if investmentIncomeEntries == nil { investmentIncomeEntries = [] }
        for entry in source where entry.isValid && !allInvestmentIncome.contains(where: { $0.id == entry.id }) {
            var imported = entry
            if entry.kind == .dividend, entry.platform == nil, let account = entry.account {
                let matching = allStockPositions.filter {
                    $0.account == account && $0.symbol.caseInsensitiveCompare(entry.name) == .orderedSame
                }
                var sharesByPlatform: [String: Int] = [:]
                var namesByPlatform: [String: String] = [:]
                for position in matching {
                    for trade in position.trades where trade.date <= entry.date {
                        let key = StockPosition.platformKey(trade.platform)
                        guard !key.isEmpty else { continue }
                        sharesByPlatform[key, default: 0] += trade.kind == .buy
                            ? trade.quantityHundredMillionthShares : -trade.quantityHundredMillionthShares
                        namesByPlatform[key] = trade.platform?.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                let owned = sharesByPlatform.filter { $0.value > 0 }
                if owned.count == 1, let key = owned.keys.first { imported.platform = namesByPlatform[key] }
            }
            investmentIncomeEntries?.append(imported)
        }
        didImportInvestmentIncome = true
        return true
    }
}
