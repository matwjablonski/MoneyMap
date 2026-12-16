import Foundation
import Testing
@testable import MyWallet

private func ok(_ value: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(value, sourceLocation: sourceLocation)
}

private final class ScriptedCryptoClient: CryptoPriceFetching, @unchecked Sendable {
    var prices: [Result<Int, CryptoPriceError>] = []
    private(set) var calls = 0
    func fetchPrice(symbol: String) async throws -> CryptoPriceQuote {
        defer { calls += 1 }
        let next = prices[min(calls, prices.count - 1)]
        return CryptoPriceQuote(symbol: symbol, pricePerUnitPLNUnits: try next.get(),
                                fetchedAt: "2026-12-03T20:00:00Z")
    }
}

@MainActor private final class RecordingNotifier: PriceAlertNotifying {
    var delivered: [(title: String, body: String)] = []
    var status: PriceAlertAuthorization = .authorized
    func authorization() async -> PriceAlertAuthorization { status }
    func requestAuthorization() async -> PriceAlertAuthorization { status }
    func deliver(title: String, body: String, id: String) async -> Bool { delivered.append((title, body)); return true }
}

/// One BTC bought for 50 000 zł: average price 500 000 000 ticks.
@MainActor private func makeStore(client: any CryptoPriceFetching, notifier: RecordingNotifier,
                                  source: CryptoQuoteSource = .coinbase,
                                  watch: PriceWatch = PriceWatch(id: "w", kind: .crypto, assetID: "btc",
                                                                 alertBelowAverage: true, thresholdTicks: nil))
    -> (BudgetStore, URL) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = BudgetStore(fileURL: directory.appendingPathComponent("budget.json"),
                            cryptoPriceClient: client, priceAlertNotifier: notifier,
                            preferences: UserDefaults(suiteName: UUID().uuidString)!)
    let created = store.upsertCryptoAsset(CryptoAsset(id: "btc", symbol: "BTC", name: "Bitcoin",
        trades: [CryptoTrade(id: "c1", date: "2026-01-01", kind: .buy, quantityUnits: 100_000_000,
                             amountCents: 5_000_000)],
        holdings: [], pricePerUnitPLNUnits: 5_500_000_000_000, quoteSource: source))
    #expect(created)
    #expect(store.savePriceWatch(watch))
    return (store, directory)
}

/// Holds a crypto request until the test releases it, so a refresh can be kept running.
private actor CryptoHold {
    private var held: CheckedContinuation<Int, Never>?
    func wait() async -> Int { await withCheckedContinuation { held = $0 } }
    func waitUntilHeld() async { while held == nil { await Task.yield() } }
    func release(_ units: Int) {
        held?.resume(returning: units)
        held = nil
    }
}

private struct HeldCryptoClient: CryptoPriceFetching {
    let hold = CryptoHold()
    func fetchPrice(symbol: String) async throws -> CryptoPriceQuote {
        CryptoPriceQuote(symbol: symbol, pricePerUnitPLNUnits: await hold.wait(), fetchedAt: "2026-12-03T20:00:00Z")
    }
}

private func encoded(_ document: BudgetDocument?) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try encoder.encode(try #require(document))
}

private func btc(_ plnPrice: Int) -> Result<Int, CryptoPriceError> { .success(plnPrice * 100_000_000) }

@Test @MainActor func monitorAlertsOncePerCrossingAndAgainAfterRecovery() async {
    let client = ScriptedCryptoClient()
    client.prices = [btc(55_000), btc(45_000), btc(44_000), btc(51_000), btc(49_000)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier)
    defer { try? FileManager.default.removeItem(at: directory) }

    await store.checkPriceWatches()
    #expect(notifier.delivered.isEmpty)
    await store.checkPriceWatches()
    #expect(notifier.delivered.count == 1)
    #expect(notifier.delivered[0].title.contains("BTC"))
    await store.checkPriceWatches()
    #expect(notifier.delivered.count == 1)
    await store.checkPriceWatches()
    await store.checkPriceWatches()
    #expect(notifier.delivered.count == 2)
    #expect(store.document.allPriceWatches[0].history.count == 2)
    #expect(store.priceWatchLastChecked != nil)
}

@Test @MainActor func failedRefreshNeverAlertsAndReportsTheError() async {
    let client = ScriptedCryptoClient()
    client.prices = [.failure(.unavailable)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier)
    defer { try? FileManager.default.removeItem(at: directory) }
    await store.checkPriceWatches()
    #expect(notifier.delivered.isEmpty)
    #expect(store.priceWatchErrors["w"] != nil)
    #expect(store.document.allCryptoAssets[0].pricePerUnitPLNUnits == 5_500_000_000_000)
}

@Test @MainActor func manualCryptoPriceIsNeitherFetchedNorOverwritten() async {
    let client = ScriptedCryptoClient()
    client.prices = [btc(1_000)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier, source: .manual)
    defer { try? FileManager.default.removeItem(at: directory) }
    await store.checkPriceWatches()
    #expect(client.calls == 0)
    #expect(store.document.allCryptoAssets[0].pricePerUnitPLNUnits == 5_500_000_000_000)
    #expect(notifier.delivered.isEmpty)
}

@Test @MainActor func customThresholdAlertsWithoutAverage() async {
    let client = ScriptedCryptoClient()
    client.prices = [btc(60_000), btc(54_000)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier,
        watch: PriceWatch(id: "w", kind: .crypto, assetID: "btc", alertBelowAverage: false,
                          thresholdTicks: 550_000_000))
    defer { try? FileManager.default.removeItem(at: directory) }
    await store.checkPriceWatches()
    #expect(notifier.delivered.isEmpty)
    await store.checkPriceWatches()
    #expect(notifier.delivered.count == 1)
    #expect(notifier.delivered[0].title.contains("progu"))
}

@Test @MainActor func monitoringLoopChecksRepeatedlyAndStopsOnCancel() async {
    let client = ScriptedCryptoClient()
    client.prices = [btc(55_000)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier)
    defer { try? FileManager.default.removeItem(at: directory) }
    var sleeps: [TimeInterval] = []
    store.priceWatchSleep = { seconds in
        sleeps.append(seconds)
        await Task.yield()
    }
    store.startPriceWatchMonitoring()
    var spins = 0
    while client.calls < 3 && spins < 10_000 { await Task.yield(); spins += 1 }
    #expect(client.calls >= 3)
    store.stopPriceWatchMonitoring()
    #expect(sleeps.allSatisfy { $0 == 1_800 })
    #expect(BudgetStore.priceWatchInterval == 1_800)
}

@Test @MainActor func nothingRunsWhenNoAssetIsWatched() async {
    let client = ScriptedCryptoClient()
    client.prices = [btc(1)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier)
    defer { try? FileManager.default.removeItem(at: directory) }
    store.removePriceWatch(id: "w")
    await store.checkPriceWatches()
    #expect(client.calls == 0 && store.priceWatchLastChecked == nil)
}

@Test @MainActor func armedStateSurvivesRestartSoTheSameCrossingDoesNotAlertTwice() async {
    let client = ScriptedCryptoClient()
    client.prices = [btc(45_000)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier)
    defer { try? FileManager.default.removeItem(at: directory) }
    await store.checkPriceWatches()
    #expect(notifier.delivered.count == 1)

    let reopenedNotifier = RecordingNotifier()
    let reopened = BudgetStore(fileURL: directory.appendingPathComponent("budget.json"),
                               cryptoPriceClient: client, priceAlertNotifier: reopenedNotifier)
    #expect(reopened.document.allPriceWatches.first?.averageAlertActive == true)
    await reopened.checkPriceWatches()
    #expect(reopenedNotifier.delivered.isEmpty)
}

@Test @MainActor func soldAssetStopsPollingAndRearmsTheWatch() async {
    let client = ScriptedCryptoClient()
    client.prices = [btc(45_000)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier)
    defer { try? FileManager.default.removeItem(at: directory) }
    await store.checkPriceWatches()
    #expect(client.calls == 1)
    var sold = store.document.allCryptoAssets[0]
    sold.trades.append(CryptoTrade(id: "s", date: "2026-02-01", kind: .sell, quantityUnits: 100_000_000,
                                   amountCents: 100))
    #expect(store.upsertCryptoAsset(sold))
    await store.checkPriceWatches()
    #expect(client.calls == 1)
    #expect(store.priceWatchErrors["w"] == "Aktywo nie jest już w portfelu.")
    #expect(store.document.allPriceWatches[0].averageAlertActive == false)
}

@Test @MainActor func busyStoreSkipsTheCycleAndTotalFailureAsksForARetry() async {
    let client = ScriptedCryptoClient()
    client.prices = [.failure(.unavailable)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier)
    defer { try? FileManager.default.removeItem(at: directory) }
    let outcome = await store.checkPriceWatches()
    #expect(outcome == .allFailed)
    #expect(store.priceWatchLastChecked == nil)
}

@Test func editorCopyNeverOverwritesArmedStateOrHistoryAndAssetChangeResetsThem() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    for id in ["btc", "eth"] {
        ok(document.upsertCryptoAsset(CryptoAsset(id: id, symbol: id.uppercased(), name: id,
            trades: [CryptoTrade(id: "c-\(id)", date: "2026-01-01", kind: .buy, quantityUnits: 100_000_000,
                                 amountCents: 100)],
            holdings: [], pricePerUnitPLNUnits: 1)))
    }
    let draft = PriceWatch(id: "w", kind: .crypto, assetID: "btc", alertBelowAverage: true, thresholdTicks: nil)
    ok(document.upsertPriceWatch(draft))
    var live = document.allPriceWatches[0]
    _ = live.evaluate(assetName: "BTC", priceTicks: 1, averageTicks: 100, now: Date())
    document.replacePriceWatch(live)
    #expect(document.allPriceWatches[0].averageAlertActive == true)

    var staleSave = draft
    staleSave.thresholdTicks = 50
    ok(document.upsertPriceWatch(staleSave))
    #expect(document.allPriceWatches[0].averageAlertActive == true)
    #expect(document.allPriceWatches[0].history.count == 1)

    var other = staleSave
    other.assetID = "eth"
    ok(document.upsertPriceWatch(other))
    #expect(document.allPriceWatches[0].history.isEmpty)
    #expect(document.allPriceWatches[0].averageAlertActive == nil)
}

@Test @MainActor func manualGoldQuoteIsNotFetchedByTheMonitor() async {
    let notifier = RecordingNotifier()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = BudgetStore(fileURL: directory.appendingPathComponent("budget.json"),
                            priceAlertNotifier: notifier)
    store.document.gold = GoldPortfolio(purchases: [], holdings: [], pricePerOunceCents: 311_035,
        sourceDescription: nil, quoteSource: .manual)
    ok(store.document.upsertGoldPurchase(GoldPurchase(id: "g", date: "2026-01-01",
        quantityTenThousandthGrams: 100_000, pricePerGramCents: 20_000, amountCents: 200_000)))
    #expect(store.savePriceWatch(PriceWatch(id: "w", kind: .gold, assetID: "gold",
                                            alertBelowAverage: true, thresholdTicks: nil)))
    let outcome = await store.checkPriceWatches()
    #expect(outcome == .completed)
    #expect(notifier.delivered.count == 1)
    #expect(store.document.gold?.pricePerOunceCents == 311_035)
}

@Test @MainActor func watchesInPersonalAreCheckedWhileCompanyIsActive() async throws {
    let client = ScriptedCryptoClient()
    client.prices = [btc(55_000), btc(45_000)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier)
    defer { try? FileManager.default.removeItem(at: directory) }
    let companyID = try #require(store.addContext(name: "Spółka", kind: .limitedCompany))
    #expect(store.activeContextID == companyID)
    let company = try encoded(store.document(in: companyID))

    await store.checkPriceWatches()
    #expect(notifier.delivered.isEmpty)
    await store.checkPriceWatches()
    #expect(notifier.delivered.count == 1)
    let title = try #require(notifier.delivered.first?.title)
    #expect(title.hasPrefix("Prywatny / rodzinny: "))
    #expect(title.contains("BTC"))
    #expect(store.activeContextID == companyID)
    #expect(try encoded(store.document(in: companyID)) == company)
    let personal = try #require(store.document(in: FinanceContext.personalID))
    #expect(personal.allPriceWatches.first?.history.count == 1)
    #expect(personal.allCryptoAssets.first?.pricePerUnitPLNUnits == 4_500_000_000_000)
    #expect(store.priceWatchErrors.isEmpty)
}

@Test @MainActor func singleContextAlertTitleHasNoPrefix() async throws {
    let client = ScriptedCryptoClient()
    client.prices = [btc(45_000)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier)
    defer { try? FileManager.default.removeItem(at: directory) }
    await store.checkPriceWatches()
    let title = try #require(notifier.delivered.first?.title)
    #expect(title.hasPrefix("BTC"))
}

@Test @MainActor func refreshAlreadyRunningSkipsTheWatchWithoutAlertOrError() async {
    let client = HeldCryptoClient()
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier)
    defer { try? FileManager.default.removeItem(at: directory) }
    // Below the 50 000 zł average: evaluating the stale price would alert.
    ok(store.document.updateCryptoAsset(id: "btc") { $0.pricePerUnitPLNUnits = 4_500_000_000_000; return true })
    let running = Task { await store.refreshCryptoPrice(id: "btc") }
    await client.hold.waitUntilHeld()

    let outcome = await store.checkPriceWatches()
    #expect(outcome == .completed)
    #expect(notifier.delivered.isEmpty)
    #expect(store.priceWatchErrors["w"] == nil)
    #expect(store.priceWatchLastChecked == nil)
    #expect(store.document.allPriceWatches[0].history.isEmpty)

    await client.hold.release(5_500_000_000_000)
    _ = await running.value
}

@Test @MainActor func soldAssetInAnotherContextIsRearmedThere() async throws {
    let client = ScriptedCryptoClient()
    client.prices = [btc(45_000)]
    let notifier = RecordingNotifier()
    let (store, directory) = makeStore(client: client, notifier: notifier)
    defer { try? FileManager.default.removeItem(at: directory) }
    await store.checkPriceWatches()
    #expect(store.document.allPriceWatches[0].averageAlertActive == true)
    var sold = store.document.allCryptoAssets[0]
    sold.trades.append(CryptoTrade(id: "s", date: "2026-02-01", kind: .sell, quantityUnits: 100_000_000,
                                   amountCents: 100))
    #expect(store.upsertCryptoAsset(sold))
    let companyID = try #require(store.addContext(name: "Spółka", kind: .limitedCompany))
    let company = try encoded(store.document(in: companyID))

    await store.checkPriceWatches()
    #expect(store.priceWatchErrors["w"] == "Aktywo nie jest już w portfelu.")
    #expect(store.document(in: FinanceContext.personalID)?.allPriceWatches.first?.averageAlertActive == false)
    #expect(try encoded(store.document(in: companyID)) == company)
    let saved = try decodedFile(Data(contentsOf: directory.appendingPathComponent("budget.json")))
    #expect(saved[document: FinanceContext.personalID]?.allPriceWatches.first?.averageAlertActive == false)
}
