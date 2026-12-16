import Foundation
import Testing
@testable import MyWallet

private enum GatedClientError: Error { case unavailable }

/// Holds each request until the test releases it, so the test can switch contexts in between.
private actor Gate<Value: Sendable> {
    private var pending: [String: [CheckedContinuation<Value, Error>]] = [:]

    func wait(_ key: String) async throws -> Value {
        try await withCheckedThrowingContinuation { pending[key, default: []].append($0) }
    }

    func waitForRequest(_ key: String, count: Int = 1) async {
        while pending[key, default: []].count < count { await Task.yield() }
    }

    /// Releases the oldest request, or the newest one.
    func succeed(_ key: String, with value: Value, newest: Bool = false) {
        take(key, newest: newest)?.resume(returning: value)
    }

    func fail(_ key: String) {
        take(key, newest: false)?.resume(throwing: GatedClientError.unavailable)
    }

    private func take(_ key: String, newest: Bool) -> CheckedContinuation<Value, Error>? {
        guard var queue = pending[key], !queue.isEmpty else { return nil }
        let continuation = newest ? queue.removeLast() : queue.removeFirst()
        pending[key] = queue
        return continuation
    }
}

private struct GatedGoldClient: GoldPriceFetching {
    let gate = Gate<NBPGoldQuote>()
    func fetchLatest() async throws -> NBPGoldQuote { try await gate.wait("gold") }
}

private struct GatedSilverClient: SilverPriceFetching {
    let gate = Gate<SilverSpotQuote>()
    func fetchLatest() async throws -> SilverSpotQuote { try await gate.wait("silver") }
}

private struct GatedCryptoClient: CryptoPriceFetching {
    let gate = Gate<CryptoPriceQuote>()
    func fetchPrice(symbol: String) async throws -> CryptoPriceQuote { try await gate.wait(symbol) }
}

private struct GatedStockClient: StockMarketPriceFetching {
    let gate = Gate<StockMarketQuote>()
    let dividends: [DividendPayment]
    func fetchQuote(symbol: String) async throws -> StockMarketQuote { try await gate.wait(symbol) }
    func fetchDividends(symbol: String) async throws -> [DividendPayment] { dividends }
}

private struct GatedFXClient: StockFXRateFetching {
    let gate = Gate<StockFXQuote>()
    func fetchRate(currency: StockCurrency, on date: Date) async throws -> StockFXQuote {
        try await gate.wait(currency.rawValue)
    }
}

private struct IsolationFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var url: URL { root.appendingPathComponent("budget.json") }
    let defaults = UserDefaults(suiteName: UUID().uuidString)!

    func savedFile() throws -> MoneyMapFile { try decodedFile(Data(contentsOf: url)) }
    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

private func same(_ lhs: BudgetDocument?, _ rhs: BudgetDocument) throws -> Bool {
    guard let lhs else { return false }
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try encoder.encode(lhs) == encoder.encode(rhs)
}

private func gold(pricePerOunceCents: Int) -> GoldPortfolio {
    GoldPortfolio(purchases: [], holdings: [], pricePerOunceCents: pricePerOunceCents,
                  sourceDescription: nil, quoteSource: .spreadsheet, allocationVersion: 1)
}

/// Adds a context, lets `prepare` fill it, saves, and returns to the personal context.
@MainActor private func addContext(_ kind: FinanceContextKind, to store: BudgetStore,
                                   _ prepare: (inout BudgetDocument) -> Void = { _ in }) throws -> String {
    let id = try #require(store.addContext(name: kind.title, kind: kind))
    prepare(&store.document)
    store.save()
    #expect(!store.hasPendingSave)
    #expect(store.switchContext(to: FinanceContext.personalID))
    return id
}

@Test @MainActor func goldRefreshFinishingAfterSwitchUpdatesOnlyItsOwnContext() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedGoldClient()
    let store = BudgetStore(fileURL: fixture.url, goldPriceClient: client, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    store.document.gold = gold(pricePerOunceCents: 1_000_000)
    store.save()
    let jdgID = try addContext(.soleProprietorship, to: store) { $0.gold = gold(pricePerOunceCents: 2_000_000) }

    let refresh = Task { await store.refreshGoldPrice() }
    await client.gate.waitForRequest("gold")
    #expect(store.isRefreshingGoldPrice)
    #expect(store.switchContext(to: jdgID))
    #expect(!store.isRefreshingGoldPrice)
    await client.gate.succeed("gold", with: NBPGoldQuote(date: "2026-12-03", pricePerGramCents: 47_533))
    let message = await refresh.value

    #expect(message == nil)
    #expect(store.activeContextID == jdgID)
    #expect(store.document.gold?.pricePerOunceCents == 2_000_000)
    #expect(store.document.gold?.quoteDate == nil)
    #expect(store.goldPriceError == nil)
    #expect(!store.isRefreshingGoldPrice)
    #expect(store.file.personal.gold?.pricePerOunceCents == 1_478_443)
    #expect(store.file.personal.gold?.quoteDate == "2026-12-03")
    let saved = try fixture.savedFile()
    #expect(saved.personal.gold?.pricePerOunceCents == 1_478_443)
    #expect(saved[document: jdgID]?.gold?.pricePerOunceCents == 2_000_000)
}

@Test @MainActor func failedGoldRefreshStartedInPersonalShowsNoErrorInJDG() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedGoldClient()
    let store = BudgetStore(fileURL: fixture.url, goldPriceClient: client, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    store.document.gold = gold(pricePerOunceCents: 1_000_000)
    store.save()
    let jdgID = try addContext(.soleProprietorship, to: store) { $0.gold = gold(pricePerOunceCents: 2_000_000) }

    let refresh = Task { await store.refreshGoldPrice() }
    await client.gate.waitForRequest("gold")
    #expect(store.switchContext(to: jdgID))
    await client.gate.fail("gold")
    let message = await refresh.value

    // The caller still learns about the failure; the JDG view does not.
    #expect(message?.contains("Zachowano zapisany kurs") == true)
    #expect(store.goldPriceError == nil)
    #expect(!store.isRefreshingGoldPrice)
    #expect(store.document.gold?.pricePerOunceCents == 2_000_000)
    #expect(store.file.personal.gold?.pricePerOunceCents == 1_000_000)
}

@Test @MainActor func goldRefreshForContextThatLostItsGoldWritesNothing() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedGoldClient()
    let store = BudgetStore(fileURL: fixture.url, goldPriceClient: client, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    let jdgID = try addContext(.soleProprietorship, to: store) { $0.gold = gold(pricePerOunceCents: 2_000_000) }
    #expect(store.switchContext(to: jdgID))

    let refresh = Task { await store.refreshGoldPrice() }
    await client.gate.waitForRequest("gold")
    #expect(store.switchContext(to: FinanceContext.personalID))
    #expect(store.removeContext(id: jdgID))
    await client.gate.succeed("gold", with: NBPGoldQuote(date: "2026-12-03", pricePerGramCents: 47_533))
    _ = await refresh.value

    #expect(store.file.personal.gold == nil)
    #expect(try fixture.savedFile().personal.gold == nil)
}

@Test @MainActor func silverRefreshFinishingAfterSwitchUpdatesOnlyItsOwnContext() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedSilverClient()
    let store = BudgetStore(fileURL: fixture.url, silverPriceClient: client, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    store.document.silver = gold(pricePerOunceCents: 10_000)
    store.save()
    let companyID = try addContext(.limitedCompany, to: store) { $0.silver = gold(pricePerOunceCents: 20_000) }

    let refresh = Task { await store.refreshSilverPrice() }
    await client.gate.waitForRequest("silver")
    #expect(store.switchContext(to: companyID))
    await client.gate.succeed("silver", with: SilverSpotQuote(updatedAt: "2026-12-03T17:23:12Z",
                                                              exchangeRateDate: "2026-12-03",
                                                              pricePerOunceCents: 15_000))
    #expect(await refresh.value == nil)

    #expect(store.document.silver?.pricePerOunceCents == 20_000)
    #expect(store.silverPriceError == nil)
    #expect(store.file.personal.silver?.pricePerOunceCents == 15_000)
}

@Test @MainActor func cryptoRefreshForAssetRemovedByContextSwitchWritesNothing() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedCryptoClient()
    let store = BudgetStore(fileURL: fixture.url, cryptoPriceClient: client, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    #expect(store.upsertCryptoAsset(CryptoAsset(id: "btc", symbol: "BTC", name: "Bitcoin", trades: [],
                                                holdings: [], pricePerUnitPLNUnits: 1)))
    let companyID = try addContext(.limitedCompany, to: store)
    let companyBefore = try #require(store.file[document: companyID])

    let refresh = Task { await store.refreshCryptoPrice(id: "btc") }
    await client.gate.waitForRequest("BTC")
    #expect(store.refreshingCryptoIDs.contains("btc"))
    #expect(store.switchContext(to: companyID))
    #expect(store.refreshingCryptoIDs.isEmpty)
    await client.gate.succeed("BTC", with: CryptoPriceQuote(symbol: "BTC", pricePerUnitPLNUnits: 20_000,
                                                            fetchedAt: "2026-12-03T20:00:00Z"))
    #expect(await refresh.value == nil)

    #expect(try same(store.document, companyBefore))
    #expect(store.refreshingCryptoIDs.isEmpty)
    #expect(store.cryptoPriceErrors.isEmpty)
    #expect(store.file.personal.allCryptoAssets.first?.pricePerUnitPLNUnits == 20_000)
    #expect(store.file.personal.allCryptoAssets.first?.quoteSource == .coinbase)
    let saved = try fixture.savedFile()
    #expect(saved.personal.allCryptoAssets.first?.pricePerUnitPLNUnits == 20_000)
    #expect(try same(saved[document: companyID], companyBefore))
}

@Test @MainActor func stockRefreshAfterSwitchKeepsCompanyCatalogUntouched() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedStockClient(dividends: [DividendPayment(date: "2026-08-04", amountTenThousandths: 61_400)])
    let store = BudgetStore(fileURL: fixture.url, stockMarketPriceClient: client, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    let apple = StockInstrument(id: "apple", symbol: "AAPL", name: "Apple", pricePerShareTenThousandthPLN: 0)
    #expect(store.upsertStockInstrument(apple))
    // The company holds the same instrument under the same id.
    let companyID = try addContext(.limitedCompany, to: store) { _ = $0.upsertStockInstrument(
        StockInstrument(id: "apple", symbol: "AAPL", name: "Apple", pricePerShareTenThousandthPLN: 1_000_000)) }
    let companyBefore = try #require(store.file[document: companyID])

    let refresh = Task { await store.refreshStockPrices() }
    await client.gate.waitForRequest("AAPL")
    #expect(store.isRefreshingStockPrices)
    #expect(store.stockPriceProgress != nil)
    #expect(store.switchContext(to: companyID))
    #expect(!store.isRefreshingStockPrices)
    await client.gate.succeed("AAPL", with: StockMarketQuote(symbol: "AAPL", currency: .pln, price: 200,
                                                             marketTime: Date().addingTimeInterval(-60),
                                                             exchange: "WSE"))
    #expect(await refresh.value == nil)
    await store.waitForDividendRefreshes()

    #expect(try same(store.document, companyBefore))
    #expect(!store.isRefreshingStockPrices)
    #expect(store.stockPriceProgress == nil)
    #expect(store.stockPriceErrors.isEmpty)
    let personal = try #require(store.file.personal.allStockInstruments.first)
    #expect(personal.pricePerShareTenThousandthPLN == 2_000_000)
    #expect(personal.dividends?.payments.count == 1)
    let saved = try fixture.savedFile()
    #expect(saved.personal.allStockInstruments.first?.dividends?.payments.count == 1)
    #expect(try same(saved[document: companyID], companyBefore))
}

@Test @MainActor func investmentIncomeRateAfterSwitchLandsInItsOwnContext() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedFXClient()
    let store = BudgetStore(fileURL: fixture.url, stockFXRateClient: client, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    store.document.investmentIncomeEntries = [
        InvestmentIncome(id: "div", date: "2026-03-02", kind: .dividend, name: "AAPL", currency: .usd,
                         amountCents: 1_000, account: .brokerage)
    ]
    store.save()
    let jdgID = try addContext(.soleProprietorship, to: store)
    let jdgBefore = try #require(store.file[document: jdgID])

    let refresh = Task { await store.refreshInvestmentIncomeRate(id: "div") }
    await client.gate.waitForRequest(StockCurrency.usd.rawValue)
    #expect(store.refreshingInvestmentIncomeRateIDs.contains("div"))
    #expect(store.switchContext(to: jdgID))
    #expect(store.refreshingInvestmentIncomeRateIDs.isEmpty)
    await client.gate.succeed(StockCurrency.usd.rawValue,
                              with: StockFXQuote(currency: .usd, effectiveDate: "2026-02-27", plnPerUnit: 4))
    #expect(await refresh.value == nil)

    #expect(try same(store.document, jdgBefore))
    #expect(store.investmentIncomeRateErrors.isEmpty)
    #expect(store.refreshingInvestmentIncomeRateIDs.isEmpty)
    #expect(store.file.personal.allInvestmentIncome.first?.amountPLNCents == 4_000)
}

@Test @MainActor func overlappingGoldRefreshesInTwoContextsBothLand() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedGoldClient()
    let store = BudgetStore(fileURL: fixture.url, goldPriceClient: client, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    store.document.gold = gold(pricePerOunceCents: 1_000_000)
    store.save()
    let jdgID = try addContext(.soleProprietorship, to: store) { $0.gold = gold(pricePerOunceCents: 2_000_000) }

    let personalRefresh = Task { await store.refreshGoldPrice() }
    await client.gate.waitForRequest("gold")
    #expect(store.switchContext(to: jdgID))
    let jdgRefresh = Task { await store.refreshGoldPrice() }
    await client.gate.waitForRequest("gold", count: 2)
    #expect(store.isRefreshingGoldPrice)
    await client.gate.succeed("gold", with: NBPGoldQuote(date: "2026-12-03", pricePerGramCents: 47_533), newest: true)
    #expect(await jdgRefresh.value == nil)
    await client.gate.succeed("gold", with: NBPGoldQuote(date: "2026-12-04", pricePerGramCents: 48_000))
    #expect(await personalRefresh.value == nil)

    #expect(store.document.gold?.pricePerGramCents == 47_533)
    #expect(store.document.gold?.quoteDate == "2026-12-03")
    #expect(store.file.personal.gold?.pricePerGramCents == 48_000)
    #expect(store.file.personal.gold?.quoteDate == "2026-12-04")
    #expect(!store.isRefreshingGoldPrice)
    let saved = try fixture.savedFile()
    #expect(saved.personal.gold?.quoteDate == "2026-12-04")
    #expect(saved[document: jdgID]?.gold?.quoteDate == "2026-12-03")
}

@Test @MainActor func manualPricesInAnotherContextDoNotDiscardRefreshes() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let goldClient = GatedGoldClient()
    let cryptoClient = GatedCryptoClient()
    let store = BudgetStore(fileURL: fixture.url, goldPriceClient: goldClient, cryptoPriceClient: cryptoClient,
                            preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    store.document.gold = gold(pricePerOunceCents: 1_000_000)
    store.save()
    let btc = CryptoAsset(id: "btc", symbol: "BTC", name: "Bitcoin", trades: [], holdings: [],
                          pricePerUnitPLNUnits: 1)
    #expect(store.upsertCryptoAsset(btc))
    let jdgID = try addContext(.soleProprietorship, to: store) { document in
        document.gold = gold(pricePerOunceCents: 2_000_000)
        _ = document.upsertCryptoAsset(btc)
    }

    let goldRefresh = Task { await store.refreshGoldPrice() }
    let cryptoRefresh = Task { await store.refreshCryptoPrice(id: "btc") }
    await goldClient.gate.waitForRequest("gold")
    await cryptoClient.gate.waitForRequest("BTC")
    #expect(store.switchContext(to: jdgID))
    store.setGoldPricePerOunce(2_500_000)
    #expect(store.setCryptoPrice(id: "btc", priceUnits: 5))
    await goldClient.gate.succeed("gold", with: NBPGoldQuote(date: "2026-12-03", pricePerGramCents: 47_533))
    await cryptoClient.gate.succeed("BTC", with: CryptoPriceQuote(symbol: "BTC", pricePerUnitPLNUnits: 20_000,
                                                                  fetchedAt: "2026-12-03T20:00:00Z"))
    #expect(await goldRefresh.value == nil)
    #expect(await cryptoRefresh.value == nil)

    #expect(store.file.personal.gold?.pricePerGramCents == 47_533)
    #expect(store.file.personal.allCryptoAssets.first?.pricePerUnitPLNUnits == 20_000)
    #expect(store.document.gold?.pricePerOunceCents == 2_500_000)
    #expect(store.document.gold?.effectiveQuoteSource == .manual)
    #expect(store.document.allCryptoAssets.first?.pricePerUnitPLNUnits == 5)
    #expect(store.document.allCryptoAssets.first?.quoteSource == .manual)
}

@Test @MainActor func refreshOvertakenByManualPriceReportsDiscardedWithoutPublishedError() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedGoldClient()
    let store = BudgetStore(fileURL: fixture.url, goldPriceClient: client, preferences: fixture.defaults)
    store.document.gold = gold(pricePerOunceCents: 1_000_000)
    store.save()

    let refresh = Task { await store.refreshGoldPrice() }
    await client.gate.waitForRequest("gold")
    #expect(await store.refreshGoldPrice() == BudgetStore.discardedQuoteMessage)
    store.setGoldPricePerOunce(1_600_000)
    await client.gate.succeed("gold", with: NBPGoldQuote(date: "2026-12-03", pricePerGramCents: 47_533))

    #expect(await refresh.value == BudgetStore.discardedQuoteMessage)
    #expect(store.goldPriceError == nil)
    #expect(store.document.gold?.pricePerOunceCents == 1_600_000)
    #expect(store.document.gold?.effectiveQuoteSource == .manual)
}

@Test @MainActor func fallingBackToPersonalClearsTheLostContextsQuoteErrors() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let cloud = fixture.root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    let remote = cloud.appendingPathComponent("budget.json")
    try JSONEncoder().encode(MoneyMapFile(personal: MoneyMapFile.emptyDocument(month: "2026-12"))).write(to: remote)
    let store = BudgetStore(scopedFolder: ScopedBudgetFolder(url: cloud),
                            localBackupDirectory: fixture.root.appendingPathComponent("backups"),
                            localBudgetURL: fixture.url, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    await store.waitForSelectedBudgetLoad()
    #expect(!store.isLoadBlocked)
    // A change on disk makes the next remote save fail and roll the whole file back.
    var changed = try decodedFile(Data(contentsOf: remote))
    changed.personal.reserve["2026-12"] = 7
    try JSONEncoder().encode(changed).write(to: remote)

    let id = try #require(store.addContext(name: "Spółka", kind: .limitedCompany))
    #expect(store.activeContextID == id)
    store.goldPriceError = "błąd złota"
    store.silverPriceError = "błąd srebra"
    store.cashQuoteError = "błąd kursów"
    store.cryptoPriceErrors = ["btc": "błąd"]
    store.stockPriceErrors = ["apple": "błąd"]
    store.investmentIncomeRateErrors = ["div": "błąd"]
    store.stockPriceProgress = "Pobieranie 1/2"
    await store.waitForRemoteSaves()

    #expect(store.file.context(id: id) == nil)
    #expect(store.activeContextID == FinanceContext.personalID)
    #expect(store.goldPriceError == nil)
    #expect(store.silverPriceError == nil)
    #expect(store.cashQuoteError == nil)
    #expect(store.cryptoPriceErrors.isEmpty)
    #expect(store.stockPriceErrors.isEmpty)
    #expect(store.investmentIncomeRateErrors.isEmpty)
    #expect(store.stockPriceProgress == nil)
}

private func euroCash(id: String = "cash-eur") -> CashPosition {
    CashPosition(id: id, currency: .eur, location: "Sejf", purchases: [
        CashPurchase(id: "purchase-1", date: "2026-04-26", amountCents: 10_000,
                     purchaseRateTenThousandthsPLN: 43_000, costPLNCents: 43_000)
    ])
}

@Test @MainActor func cashRateRefreshFinishingAfterSwitchUpdatesOnlyItsOwnContext() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedFXClient()
    let store = BudgetStore(fileURL: fixture.url, stockFXRateClient: client, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    store.document.cashPositions = [euroCash()]
    store.save()
    let manual = CashQuote(currency: .eur, rateTenThousandthsPLN: 50_000, effectiveDate: "2026-11-02", source: .manual)
    let jdgID = try addContext(.soleProprietorship, to: store) {
        $0.cashPositions = [euroCash()]
        _ = $0.setCashQuote(manual)
    }

    let refresh = Task { await store.refreshCashQuotes() }
    await client.gate.waitForRequest(StockCurrency.eur.rawValue)
    #expect(store.isRefreshingCashQuotes)
    #expect(store.switchContext(to: jdgID))
    #expect(!store.isRefreshingCashQuotes)
    await client.gate.succeed(StockCurrency.eur.rawValue,
                              with: StockFXQuote(currency: .eur, effectiveDate: "2026-12-01", plnPerUnit: 4.25))
    #expect(await refresh.value == nil)

    #expect(store.activeContextID == jdgID)
    #expect(store.document.cashQuote(for: .eur) == manual)
    #expect(store.cashQuoteError == nil)
    #expect(!store.isRefreshingCashQuotes)
    let personalQuote = store.file.personal.cashQuote(for: .eur)
    #expect(personalQuote?.source == .nbp)
    #expect(personalQuote?.rateTenThousandthsPLN == 42_500)
    #expect(personalQuote?.effectiveDate == "2026-12-01")
    let saved = try fixture.savedFile()
    #expect(saved.personal.cashQuote(for: .eur)?.rateTenThousandthsPLN == 42_500)
    #expect(saved[document: jdgID]?.cashQuote(for: .eur) == manual)
}

@Test @MainActor func failedCashRateRefreshStartedInPersonalShowsNoErrorInJDG() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedFXClient()
    let store = BudgetStore(fileURL: fixture.url, stockFXRateClient: client, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    store.document.cashPositions = [euroCash()]
    store.save()
    let jdgID = try addContext(.soleProprietorship, to: store) { $0.cashPositions = [euroCash()] }

    let refresh = Task { await store.refreshCashQuotes() }
    await client.gate.waitForRequest(StockCurrency.eur.rawValue)
    #expect(store.switchContext(to: jdgID))
    await client.gate.fail(StockCurrency.eur.rawValue)
    let message = await refresh.value

    #expect(message != nil)
    #expect(store.cashQuoteError == nil)
    #expect(!store.isRefreshingCashQuotes)
    #expect(store.document.cashQuote(for: .eur) == nil)
    #expect(store.file.personal.cashQuote(for: .eur) == nil)
}

@Test @MainActor func cashRateRefreshOvertakenByManualRateKeepsTheManualRate() async throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let client = GatedFXClient()
    let store = BudgetStore(fileURL: fixture.url, stockFXRateClient: client, preferences: fixture.defaults)
    store.document.cashPositions = [euroCash()]
    store.save()

    let refresh = Task { await store.refreshCashQuotes() }
    await client.gate.waitForRequest(StockCurrency.eur.rawValue)
    let manual = CashQuote(currency: .eur, rateTenThousandthsPLN: 50_000, effectiveDate: "2026-11-02", source: .manual)
    let setManually = store.document.setCashQuote(manual)
    #expect(setManually)
    store.save()
    await client.gate.succeed(StockCurrency.eur.rawValue,
                              with: StockFXQuote(currency: .eur, effectiveDate: "2026-12-01", plnPerUnit: 4.25))

    #expect(await refresh.value == BudgetStore.discardedQuoteMessage)
    #expect(store.document.cashQuote(for: .eur) == manual)
    #expect(store.cashQuoteError == nil)
}

@Test @MainActor func newContextStartsWithUsableGoldAndSilver() throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    let store = BudgetStore(fileURL: fixture.url, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    store.save()
    let jdgID = try #require(store.addContext(name: "JDG", kind: .soleProprietorship))
    #expect(store.activeContextID == jdgID)
    #expect(store.document.gold?.purchases.isEmpty == true)
    #expect(store.document.silver?.purchases.isEmpty == true)

    store.upsertGoldPurchase(GoldPurchase(id: "g1", date: "2026-12-01", quantityTenThousandthGrams: 311_035,
                                          pricePerGramCents: 45_000, amountCents: 1_399_658))
    store.upsertSilverPurchase(MetalPurchase(id: "s1", date: "2026-12-01", quantityTenThousandthGrams: 311_035,
                                             pricePerGramCents: 500, amountCents: 15_552))
    #expect(store.document.gold?.purchases.map(\.id) == ["g1"])
    #expect(store.document.silver?.purchases.map(\.id) == ["s1"])
    let saved = try fixture.savedFile()
    #expect(saved[document: jdgID]?.gold?.purchases.map(\.id) == ["g1"])
    #expect(saved[document: jdgID]?.silver?.purchases.map(\.id) == ["s1"])
}

@Test func emptyNewContextMetalsAddNoValue() throws {
    var file = MoneyMapFile(personal: MoneyMapFile.emptyDocument(month: "2026-12"))
    let added = file.addContext(name: "Spółka", kind: .limitedCompany, month: "2026-12")
    let id = try #require(added)
    let document = try #require(file[document: id])
    #expect(document.gold != nil)
    #expect(document.silver != nil)

    let overview = OverviewFinanceSnapshot(document: document)
    #expect(overview.assets.isEmpty)
    #expect(overview.assetsWithoutQuote.isEmpty)
    let family = FamilyBalanceSnapshot(document: document)
    #expect(family.assetTotalCents == 0)
    #expect(document.watchableAssets.isEmpty)
}

@Test @MainActor func loadingGivesExistingBusinessContextsMetalsAndLeavesPersonalAlone() throws {
    let fixture = IsolationFixture()
    defer { fixture.cleanUp() }
    try FileManager.default.createDirectory(at: fixture.root, withIntermediateDirectories: true)
    var personal = MoneyMapFile.emptyDocument(month: "2026-12")
    personal.silver = MetalPortfolio(purchases: [], holdings: [], pricePerOunceCents: 0,
                                     sourceDescription: nil, quoteSource: .silverSpot)
    var file = MoneyMapFile(personal: personal)
    file.contexts.append(FinanceContext(id: "jdg", name: "JDG", kind: .soleProprietorship,
                                        document: MoneyMapFile.emptyDocument(month: "2026-12")))
    try JSONEncoder().encode(file).write(to: fixture.url)

    let store = BudgetStore(fileURL: fixture.url, preferences: fixture.defaults)

    #expect(!store.isLoadBlocked)
    #expect(store.file.personal.gold == nil)
    #expect(store.file[document: "jdg"]?.gold?.purchases.isEmpty == true)
    #expect(store.file[document: "jdg"]?.silver?.purchases.isEmpty == true)
}
