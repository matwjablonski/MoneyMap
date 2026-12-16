import Foundation

enum CashCurrency: String, CaseIterable, Codable, Identifiable {
    case pln = "PLN"
    case eur = "EUR"
    case usd = "USD"
    case gbp = "GBP"
    case chf = "CHF"

    var id: String { rawValue }
    var stockCurrency: StockCurrency { StockCurrency(rawValue: rawValue)! }
}

enum CashQuoteSource: String, Codable {
    case manual
    case nbp
}

struct CashQuote: Codable, Equatable {
    var currency: CashCurrency
    var rateTenThousandthsPLN: Int
    var effectiveDate: String
    var source: CashQuoteSource

    var isValid: Bool {
        currency != .pln && rateTenThousandthsPLN > 0 &&
        effectiveDate.count == 10 && PropertyPeriod.isValid(effectiveDate) &&
        effectiveDate <= LoanDates.format(Date())
    }
}

enum CashRate {
    static func parse(_ text: String) -> Int? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty,
              normalized.filter({ $0 == "." }).count <= 1,
              normalized.allSatisfy({ $0.isNumber || $0 == "." }),
              let value = Decimal(string: normalized), value > 0 else { return nil }
        let units = value * 10_000
        guard units <= Decimal(Int.max),
              units == Decimal(Int(truncating: NSDecimalNumber(decimal: units))) else { return nil }
        return NSDecimalNumber(decimal: units).intValue
    }

    static func format(_ units: Int, fractionDigits: Int = 4) -> String {
        (Decimal(units) / 10_000).formatted(.number.locale(Locale(identifier: "pl_PL"))
            .precision(.fractionLength(fractionDigits)))
    }

    static func valueCents(amountCents: Int, rateTenThousandthsPLN: Int) -> Int? {
        guard amountCents >= 0, rateTenThousandthsPLN > 0 else { return nil }
        var amount = Decimal(amountCents) * Decimal(rateTenThousandthsPLN) / 10_000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &amount, 0, .plain)
        guard rounded >= 0, rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }

    static func units(from quote: StockFXQuote) -> Int? {
        let value = quote.plnPerUnit * 10_000
        guard value > 0, value <= Decimal(Int.max) else { return nil }
        var rounded = Decimal()
        var source = value
        NSDecimalRound(&rounded, &source, 0, .plain)
        guard rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

struct CashPurchase: Identifiable, Codable, Equatable {
    var id: String
    var date: String
    var amountCents: Int
    var purchaseRateTenThousandthsPLN: Int?
    var costPLNCents: Int?
}

struct CashWithdrawal: Identifiable, Codable, Equatable {
    var id: String
    var date: String
    var amountCents: Int
}

struct CashPosition: Identifiable, Codable, Equatable {
    var id: String
    var currency: CashCurrency
    var location: String
    var purchases: [CashPurchase]
    var withdrawals: [CashWithdrawal]? = nil

    var allWithdrawals: [CashWithdrawal] { withdrawals ?? [] }

    var isValid: Bool {
        guard !location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              Set(purchases.map(\.id)).count == purchases.count else { return false }
        var purchased = 0
        var totalCost = 0
        for purchase in purchases {
            guard purchase.date.count == 10, PropertyPeriod.isValid(purchase.date),
                  purchase.date <= LoanDates.format(Date()),
                  purchase.amountCents > 0,
                  (purchase.purchaseRateTenThousandthsPLN == nil) == (purchase.costPLNCents == nil),
                  purchase.purchaseRateTenThousandthsPLN.map({ $0 > 0 }) ?? true,
                  purchase.costPLNCents.map({ $0 >= 0 }) ?? true else { return false }
            if currency == .pln &&
                (purchase.purchaseRateTenThousandthsPLN != 10_000 ||
                 purchase.costPLNCents != purchase.amountCents) { return false }
            let (newTotal, overflow) = purchased.addingReportingOverflow(purchase.amountCents)
            guard !overflow else { return false }
            purchased = newTotal
            if let cost = purchase.costPLNCents {
                let (newCost, costOverflow) = totalCost.addingReportingOverflow(cost)
                guard !costOverflow else { return false }
                totalCost = newCost
            }
        }
        guard Set(allWithdrawals.map(\.id)).count == allWithdrawals.count else { return false }
        var available = 0
        let purchasesByDate = purchases.sorted { $0.date < $1.date }
        let withdrawalsByDate = allWithdrawals.sorted { $0.date < $1.date }
        var purchaseIndex = 0
        for withdrawal in withdrawalsByDate {
            guard withdrawal.date.count == 10, PropertyPeriod.isValid(withdrawal.date),
                  withdrawal.date <= LoanDates.format(Date()), withdrawal.amountCents > 0 else { return false }
            while purchaseIndex < purchasesByDate.count &&
                purchasesByDate[purchaseIndex].date <= withdrawal.date {
                available += purchasesByDate[purchaseIndex].amountCents
                purchaseIndex += 1
            }
            guard withdrawal.amountCents <= available else { return false }
            available -= withdrawal.amountCents
        }
        return true
    }

    var purchasedAmountCents: Int { purchases.reduce(0) { $0 + $1.amountCents } }
    var withdrawnAmountCents: Int { allWithdrawals.reduce(0) { $0 + $1.amountCents } }
    var amountCents: Int { purchasedAmountCents - withdrawnAmountCents }
    var costPLNCents: Int? {
        var amount = 0
        var cost = Decimal(0)
        var amountWithoutCost = Decimal(0)
        let purchasesByDate = purchases.sorted { $0.date < $1.date }
        let withdrawalsByDate = allWithdrawals.sorted { $0.date < $1.date }
        var purchaseIndex = 0
        for withdrawal in withdrawalsByDate {
            while purchaseIndex < purchasesByDate.count &&
                purchasesByDate[purchaseIndex].date <= withdrawal.date {
                amount += purchasesByDate[purchaseIndex].amountCents
                if let purchaseCost = purchasesByDate[purchaseIndex].costPLNCents {
                    cost += Decimal(purchaseCost)
                } else {
                    amountWithoutCost += Decimal(purchasesByDate[purchaseIndex].amountCents)
                }
                purchaseIndex += 1
            }
            guard withdrawal.amountCents <= amount else { return nil }
            let remainingShare = Decimal(amount - withdrawal.amountCents) / Decimal(amount)
            cost *= remainingShare
            amountWithoutCost *= remainingShare
            amount -= withdrawal.amountCents
            if amount == 0 { cost = 0; amountWithoutCost = 0 }
        }
        for purchase in purchasesByDate.dropFirst(purchaseIndex) {
            if let purchaseCost = purchase.costPLNCents {
                cost += Decimal(purchaseCost)
            } else {
                amountWithoutCost += Decimal(purchase.amountCents)
            }
        }
        guard amountWithoutCost == 0 else { return nil }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &cost, 0, .plain)
        guard rounded >= 0, rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }
    var averagePurchaseRateTenThousandthsPLN: Int? {
        guard !purchases.isEmpty,
              purchases.allSatisfy({ $0.purchaseRateTenThousandthsPLN != nil }) else { return nil }
        let total = purchases.reduce(Decimal(0)) {
            $0 + Decimal($1.purchaseRateTenThousandthsPLN ?? 0)
        }
        var average = total / Decimal(purchases.count)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &average, 0, .plain)
        guard rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }
    var averagePurchaseCostCents: Int? {
        guard !purchases.isEmpty, purchases.allSatisfy({ $0.costPLNCents != nil }) else { return nil }
        let cost = purchases.reduce(0) { $0 + ($1.costPLNCents ?? 0) }
        var average = Decimal(cost) / Decimal(purchases.count)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &average, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }
    func valueCents(quote: CashQuote?) -> Int? {
        guard amountCents > 0 else { return nil }
        guard currency == .pln || quote?.currency == currency else { return nil }
        return CashRate.valueCents(amountCents: amountCents,
            rateTenThousandthsPLN: currency == .pln ? 10_000 : (quote?.rateTenThousandthsPLN ?? 0))
    }
    func gainCents(quote: CashQuote?) -> Int? {
        guard let value = valueCents(quote: quote), let cost = costPLNCents else { return nil }
        return value - cost
    }
}

extension BudgetDocument {
    var allCashPositions: [CashPosition] { cashPositions ?? [] }
    var allCashQuotes: [CashQuote] { cashQuotes ?? [] }

    /// Foreign currencies held in this document, in a stable order; PLN needs no rate.
    var cashCurrenciesToRefresh: [CashCurrency] {
        Array(Set(allCashPositions.map(\.currency))).filter { $0 != .pln }.sorted { $0.rawValue < $1.rawValue }
    }

    func cashQuote(for currency: CashCurrency) -> CashQuote? {
        cashQuotes?.first(where: { $0.currency == currency })
    }

    @discardableResult
    mutating func upsertCashPosition(_ position: CashPosition) -> Bool {
        guard position.isValid,
              !allCashPositions.contains(where: {
                  $0.id != position.id && $0.currency == position.currency &&
                  $0.location.localizedCaseInsensitiveCompare(position.location) == .orderedSame
              }) else { return false }
        if cashPositions == nil { cashPositions = [] }
        if let index = cashPositions?.firstIndex(where: { $0.id == position.id }) {
            cashPositions?[index] = position
        } else { cashPositions?.append(position) }
        return true
    }

    @discardableResult
    mutating func removeCashPosition(id: String) -> Bool {
        guard let index = cashPositions?.firstIndex(where: { $0.id == id }) else { return false }
        cashPositions?.remove(at: index)
        return true
    }

    @discardableResult
    mutating func upsertCashPurchase(_ purchase: CashPurchase, in positionID: String) -> Bool {
        guard let index = cashPositions?.firstIndex(where: { $0.id == positionID }) else { return false }
        var position = cashPositions![index]
        if let purchaseIndex = position.purchases.firstIndex(where: { $0.id == purchase.id }) {
            position.purchases[purchaseIndex] = purchase
        } else { position.purchases.append(purchase) }
        return upsertCashPosition(position)
    }

    @discardableResult
    mutating func removeCashPurchase(id: String, from positionID: String) -> Bool {
        guard let index = cashPositions?.firstIndex(where: { $0.id == positionID }),
              let purchaseIndex = cashPositions?[index].purchases.firstIndex(where: { $0.id == id })
        else { return false }
        var position = cashPositions![index]
        position.purchases.remove(at: purchaseIndex)
        return upsertCashPosition(position)
    }

    @discardableResult
    mutating func upsertCashWithdrawal(_ withdrawal: CashWithdrawal, in positionID: String) -> Bool {
        guard let index = cashPositions?.firstIndex(where: { $0.id == positionID }) else { return false }
        var position = cashPositions![index]
        if position.withdrawals == nil { position.withdrawals = [] }
        if let withdrawalIndex = position.withdrawals?.firstIndex(where: { $0.id == withdrawal.id }) {
            position.withdrawals?[withdrawalIndex] = withdrawal
        } else { position.withdrawals?.append(withdrawal) }
        return upsertCashPosition(position)
    }

    @discardableResult
    mutating func removeCashWithdrawal(id: String, from positionID: String) -> Bool {
        guard let index = cashPositions?.firstIndex(where: { $0.id == positionID }),
              let withdrawalIndex = cashPositions?[index].allWithdrawals.firstIndex(where: { $0.id == id })
        else { return false }
        cashPositions?[index].withdrawals?.remove(at: withdrawalIndex)
        return true
    }

    @discardableResult
    mutating func setCashQuote(_ quote: CashQuote) -> Bool {
        guard quote.isValid else { return false }
        if cashQuotes == nil { cashQuotes = [] }
        cashQuotes?.removeAll(where: { $0.currency == quote.currency })
        cashQuotes?.append(quote)
        return true
    }
}
