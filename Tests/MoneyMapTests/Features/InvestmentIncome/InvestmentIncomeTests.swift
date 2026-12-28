import Foundation
import Testing
@testable import MoneyMap

private struct IncomeHistoricalFXClient: StockFXRateFetching {
    let expectedDate: String
    let quote: StockFXQuote

    func fetchRate(currency: StockCurrency, on date: Date) async throws -> StockFXQuote {
        guard LoanDates.format(date) == expectedDate, currency == quote.currency else {
            throw StockFXError.invalidResponse
        }
        return quote
    }
}

@Test func brokerCashBalanceUsesSnapshotThenTradesAndIncomeInMatchingAccountPlatformCurrency() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.stockPositions = [StockPosition(id: "apple", symbol: "AAPL", name: "Apple",
        account: .brokerage, trades: [
            StockTrade(id: "before", date: "2026-01-01", kind: .buy,
                quantityHundredMillionthShares: 100_000_000, amountCents: 2_000, platform: "XTB", currency: .usd),
            StockTrade(id: "buy", date: "2026-02-01", kind: .buy,
                quantityHundredMillionthShares: 100_000_000, amountCents: 3_000, platform: "XTB", currency: .usd),
            StockTrade(id: "sell", date: "2026-03-01", kind: .sell,
                quantityHundredMillionthShares: 100_000_000, amountCents: 4_000, platform: "XTB", currency: .usd),
            StockTrade(id: "other", date: "2026-03-01", kind: .buy,
                quantityHundredMillionthShares: 100_000_000, amountCents: 9_000, platform: "Bossa", currency: .usd)
        ], pricePerShareTenThousandthPLN: 0)]
    document.investmentIncomeEntries = [
        InvestmentIncome(id: "div", date: "2026-03-02", kind: .dividend, name: "AAPL", currency: .usd,
            amountCents: 500, account: .brokerage, platform: "XTB"),
        InvestmentIncome(id: "other-platform", date: "2026-03-02", kind: .dividend, name: "AAPL", currency: .usd,
            amountCents: 700, account: .brokerage, platform: "Bossa"),
        InvestmentIncome(id: "other-account", date: "2026-03-02", kind: .dividend, name: "AAPL", currency: .usd,
            amountCents: 800, account: .ike, platform: "XTB")
    ]
    let account = BrokerCashAccount(id: "cash", account: .brokerage, platform: "XTB", currency: .usd,
        openingDate: "2026-01-15", openingBalanceCents: 10_000,
        movements: [BrokerCashMovement(id: "deposit", date: "2026-02-15", kind: .deposit,
            amountCents: 2_000, note: ""), BrokerCashMovement(id: "withdraw", date: "2026-03-03",
            kind: .withdrawal, amountCents: 1_000, note: "")])
    let added = document.upsertBrokerCashAccount(account)
    #expect(added)
    #expect(account.balanceCents(in: document, asOf: LoanDates.parse("2026-03-05")!) == 12_500)
    #expect(account.balanceCents(in: document, asOf: LoanDates.parse("2026-02-16")!) == 9_000)
    #expect(account.valuePLNCents(in: document) == nil)
}

@Test func importAssignsDividendPlatformOnlyWhenHoldingWasUnambiguousOnPaymentDate() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.stockPositions = [StockPosition(id: "apple", symbol: "AAPL", name: "Apple",
        account: .brokerage, trades: [
            StockTrade(id: "bossa", date: "2025-01-01", kind: .buy,
                quantityHundredMillionthShares: 100_000_000, amountCents: 10_000, platform: "Bossa"),
            StockTrade(id: "xtb", date: "2025-06-01", kind: .buy,
                quantityHundredMillionthShares: 100_000_000, amountCents: 10_000, platform: "XTB")
        ], pricePerShareTenThousandthPLN: 0)]
    let dividends = [
        InvestmentIncome(id: "first", date: "2025-03-01", kind: .dividend, name: "AAPL",
            currency: .pln, amountCents: 100, account: .brokerage),
        InvestmentIncome(id: "second", date: "2025-09-01", kind: .dividend, name: "AAPL",
            currency: .pln, amountCents: 100, account: .brokerage)
    ]
    let imported = document.importInvestmentIncomeIfNeeded(dividends)
    #expect(imported)
    #expect(document.allInvestmentIncome.first?.platform == "Bossa")
    #expect(document.allInvestmentIncome.last?.platform == nil)
}

@Test func brokerCashIsCountedInOverviewAndFamilyOnlyWithCurrencyValuation() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let account = BrokerCashAccount(id: "a", account: .ike, platform: "Bossa", currency: .pln,
        openingDate: "2026-01-01", openingBalanceCents: 123_45, movements: [])
    let added = document.upsertBrokerCashAccount(account)
    #expect(added)
    #expect(OverviewFinanceSnapshot(document: document).assetTotalCents == 123_45)
    #expect(FamilyBalanceSnapshot(document: document).assetTotalCents == 123_45)
}

@Test func unassignedTradeAndOverlappingCashBlockBrokerValuation() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let account = BrokerCashAccount(id: "a", account: .brokerage, platform: "XTB", currency: .pln,
        openingDate: "2026-01-01", openingBalanceCents: 20_000, movements: [])
    document.stockPositions = [StockPosition(id: "stock", symbol: "ABC", name: "ABC",
        account: .brokerage, trades: [StockTrade(id: "trade", date: "2026-02-01", kind: .buy,
            quantityHundredMillionthShares: 100_000_000, amountCents: 2_000)],
        pricePerShareTenThousandthPLN: 0)]
    #expect(account.hasUnassignedTrades(in: document))
    #expect(account.balanceCents(in: document) == nil)
    document.stockPositions = []
    document.investmentIncomeEntries = [InvestmentIncome(id: "income", date: "2026-03-01",
        kind: .dividend, name: "ABC", currency: .pln, amountCents: 500, account: .brokerage)]
    #expect(account.hasUnassignedIncome(in: document))
    #expect(account.balanceCents(in: document) == nil)
    document.investmentIncomeEntries = []
    document.cashPositions = [CashPosition(id: "cash", currency: .pln, location: "XTB",
        purchases: [CashPurchase(id: "purchase", date: "2026-01-01", amountCents: 10_000,
            purchaseRateTenThousandthsPLN: nil, costPLNCents: nil)])]
    #expect(account.hasCashLocationOverlap(in: document))
    #expect(account.valuePLNCents(in: document) == nil)
}

@Test @MainActor func inlineHistoricalRateConvertsDividendAndUpdatesYearReport() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let quote = StockFXQuote(currency: .usd, effectiveDate: "2026-09-30", plnPerUnit: 4)
    let store = BudgetStore(fileURL: url, stockFXRateClient: IncomeHistoricalFXClient(
        expectedDate: "2026-10-01", quote: quote))
    let dividend = InvestmentIncome(id: "test-dividend", date: "2026-10-01", kind: .dividend,
        name: "PEP", currency: .usd, amountCents: 65, account: .brokerage, platform: "Revolut")
    #expect(store.upsertStockInstrument(StockInstrument(id: "pep", symbol: "PEP", name: "PepsiCo",
                                                         pricePerShareTenThousandthPLN: 1_000_000)))
    let added = store.document.upsertInvestmentIncome(dividend)
    #expect(added)
    store.save()
    let beforeKnown = store.document.investmentIncomeYears.first { $0.year == "2026" }?.knownPLNCents
    await store.refreshInvestmentIncomeRate(id: dividend.id)
    #expect(store.document.allInvestmentIncome.first { $0.id == dividend.id }?.amountPLNCents == 260)
    #expect(store.document.allInvestmentIncome.first { $0.id == dividend.id }?.fxRateDate == "2026-09-30")
    #expect(store.document.allInvestmentIncome.first { $0.id == dividend.id }?.fxRateTenThousandthsPLN == 40_000)
    #expect(store.investmentIncomeRateErrors[dividend.id] == nil)
    #expect(BudgetStore(fileURL: url).document.allInvestmentIncome.first { $0.id == dividend.id }?.amountPLNCents == 260)
    let year = try #require(store.document.investmentIncomeYears.first { $0.year == "2026" })
    #expect(year.knownPLNCents == (beforeKnown ?? 0) + 260)
    await store.refreshInvestmentIncomeRate(id: dividend.id)
    #expect(store.document.allInvestmentIncome.first { $0.id == dividend.id }?.amountPLNCents == 260)
}

@Test func dividendEntriesMustNameACompanyFromTheStockListButLegacyEntriesKeepWorking() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let dividend = InvestmentIncome(id: "d", date: "2026-10-01", kind: .dividend, name: "PKO",
                                    currency: .pln, amountCents: 100, account: .ike)
    let rejectedUnknown = document.upsertInvestmentIncome(dividend)
    #expect(!rejectedUnknown)
    _ = document.upsertStockInstrument(StockInstrument(id: "pko", symbol: "PKO.WA", name: "PKO BP",
                                                        pricePerShareTenThousandthPLN: 800_000))
    let accepted = document.upsertInvestmentIncome(dividend)
    #expect(accepted)
    var typo = dividend; typo.name = "PKX"
    let rejectedTypo = document.upsertInvestmentIncome(typo)
    #expect(!rejectedTypo)
    // Interest keeps a free-text name.
    let interest = document.upsertInvestmentIncome(InvestmentIncome(id: "i", date: "2026-10-01", kind: .interest,
        name: "Konto Premium", currency: .pln, amountCents: 100, account: nil))
    #expect(interest)
    // An older entry with an unknown name can still be updated without renaming it.
    document.investmentIncomeEntries = [typo]
    var refreshed = typo; refreshed.amountCents = 150
    let keptWorking = document.upsertInvestmentIncome(refreshed)
    #expect(keptWorking)
    var renamed = typo; renamed.name = "Nieznana"
    let rejectedRename = document.upsertInvestmentIncome(renamed)
    #expect(!rejectedRename)
    #expect(document.dividendCompany(named: "pko")?.id == "pko")
    #expect(document.dividendCompany(named: "PKX") == nil)
}
