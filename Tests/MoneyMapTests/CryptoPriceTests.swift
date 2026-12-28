import Foundation
import Testing
@testable import MoneyMap

private enum MockCryptoPriceError: Error { case unavailable }

private struct MockCryptoPriceClient: CryptoPriceFetching {
    let result: Result<CryptoPriceQuote, MockCryptoPriceError>

    func fetchPrice(symbol: String) async throws -> CryptoPriceQuote { try result.get() }
}

private actor SuspendedCryptoPriceClient: CryptoPriceFetching {
    private var pending: [String: CheckedContinuation<CryptoPriceQuote, Error>] = [:]

    func fetchPrice(symbol: String) async throws -> CryptoPriceQuote {
        try await withCheckedThrowingContinuation { continuation in
            pending[symbol] = continuation
        }
    }

    func waitForRequest(_ symbol: String) async {
        while pending[symbol] == nil { await Task.yield() }
    }

    func succeed(_ quote: CryptoPriceQuote) {
        pending.removeValue(forKey: quote.symbol)?.resume(returning: quote)
    }

    func fail(_ symbol: String) {
        pending.removeValue(forKey: symbol)?.resume(throwing: MockCryptoPriceError.unavailable)
    }
}

@Test func coinbaseRateDecoderPreservesSubGroszPLNPrecision() throws {
    let response = Data(#"{"data":{"currency":"SMALL","rates":{"PLN":"0.00001000"}}}"#.utf8)
    let quote = try CoinbaseCryptoPriceClient.decode(response, symbol: "SMALL",
                                                     fetchedAt: "2026-12-03T20:00:00Z")
    #expect(quote.pricePerUnitPLNUnits == 1_000)
    #expect(quote.fetchedAt == "2026-12-03T20:00:00Z")
    #expect(throws: CryptoPriceError.self) {
        try CoinbaseCryptoPriceClient.decode(response, symbol: "BTC", fetchedAt: "2026-12-03T20:00:00Z")
    }
    #expect(throws: CryptoPriceError.self) {
        try CoinbaseCryptoPriceClient.decode(Data(#"{"data":{"currency":"BTC","rates":{}}}"#.utf8),
                                             symbol: "BTC", fetchedAt: "2026-12-03T20:00:00Z")
    }
}

@Test @MainActor func cryptoFetchedRatePersistsAndManualRatePreventsAutomaticOverwrite() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let quote = CryptoPriceQuote(symbol: "BTC", pricePerUnitPLNUnits: 20_000_000_000_000,
                                 fetchedAt: "2026-12-03T20:00:00Z")
    let client = MockCryptoPriceClient(result: .success(quote))
    let store = BudgetStore(fileURL: url, cryptoPriceClient: client)
    let asset = CryptoAsset(id: "btc", symbol: "BTC", name: "Bitcoin", trades: [],
                            holdings: [], pricePerUnitPLNUnits: 0)
    #expect(store.upsertCryptoAsset(asset))
    await store.refreshCryptoPriceIfNeeded(id: asset.id)
    #expect(store.document.allCryptoAssets[0].pricePerUnitPLNUnits == quote.pricePerUnitPLNUnits)
    #expect(store.document.allCryptoAssets[0].quoteSource == .coinbase)
    #expect(store.document.allCryptoAssets[0].quoteFetchedAt == quote.fetchedAt)
    #expect(BudgetStore(fileURL: url).document.allCryptoAssets[0].quoteFetchedAt == quote.fetchedAt)

    #expect(store.setCryptoPrice(id: asset.id, priceUnits: 21_000_000_000_000))
    let reopened = BudgetStore(fileURL: url, cryptoPriceClient: client)
    await reopened.refreshCryptoPriceIfNeeded(id: asset.id)
    #expect(reopened.document.allCryptoAssets[0].pricePerUnitPLNUnits == 21_000_000_000_000)
    #expect(reopened.document.allCryptoAssets[0].quoteSource == .manual)
    await reopened.refreshCryptoPrice(id: asset.id)
    #expect(reopened.document.allCryptoAssets[0].quoteSource == .coinbase)
    #expect(reopened.document.allCryptoAssets[0].pricePerUnitPLNUnits == quote.pricePerUnitPLNUnits)
}

@Test @MainActor func failedCryptoRefreshKeepsStoredPrice() async {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = BudgetStore(fileURL: url,
                            cryptoPriceClient: MockCryptoPriceClient(result: .failure(.unavailable)))
    let asset = CryptoAsset(id: "btc", symbol: "BTC", name: "Bitcoin", trades: [],
                            holdings: [], pricePerUnitPLNUnits: 20_000_000_000_000)
    #expect(store.upsertCryptoAsset(asset))
    await store.refreshCryptoPrice(id: asset.id)
    #expect(store.document.allCryptoAssets[0].pricePerUnitPLNUnits == asset.pricePerUnitPLNUnits)
    #expect(store.cryptoPriceErrors[asset.id]?.contains("Zachowano zapisany kurs") == true)
    #expect(!store.refreshingCryptoIDs.contains(asset.id))
}

@Test @MainActor func changingCryptoSymbolClearsOldQuoteAndAllowsAutomaticRefresh() async {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let quote = CryptoPriceQuote(symbol: "ETH", pricePerUnitPLNUnits: 1_000_000_000_000,
                                 fetchedAt: "2026-12-03T20:00:00Z")
    let store = BudgetStore(fileURL: url, cryptoPriceClient: MockCryptoPriceClient(result: .success(quote)))
    var asset = CryptoAsset(id: "crypto", symbol: "BTC", name: "Bitcoin", trades: [],
                            holdings: [], pricePerUnitPLNUnits: 20_000_000_000_000)
    #expect(store.upsertCryptoAsset(asset))
    asset.symbol = "ETH"
    asset.name = "Ethereum"
    #expect(store.upsertCryptoAsset(asset))
    #expect(store.document.allCryptoAssets[0].pricePerUnitPLNUnits == 0)
    await store.refreshCryptoPriceIfNeeded(id: asset.id)
    #expect(store.document.allCryptoAssets[0].symbol == "ETH")
    #expect(store.document.allCryptoAssets[0].pricePerUnitPLNUnits == quote.pricePerUnitPLNUnits)
    #expect(store.document.allCryptoAssets[0].quoteSource == .coinbase)
}

@Test @MainActor func changingSymbolDuringFetchIgnoresOldResponseAndFetchesNewSymbol() async {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let client = SuspendedCryptoPriceClient()
    let store = BudgetStore(fileURL: url, cryptoPriceClient: client)
    var asset = CryptoAsset(id: "crypto", symbol: "BTC", name: "Bitcoin", trades: [],
                            holdings: [], pricePerUnitPLNUnits: 0)
    #expect(store.upsertCryptoAsset(asset))
    let oldRequest = Task { await store.refreshCryptoPrice(id: asset.id) }
    await client.waitForRequest("BTC")
    asset.symbol = "ETH"
    #expect(store.upsertCryptoAsset(asset))
    let newRequest = Task { await store.refreshCryptoPriceIfNeeded(id: asset.id) }
    await client.waitForRequest("ETH")
    let quote = CryptoPriceQuote(symbol: "ETH", pricePerUnitPLNUnits: 1_000_000_000_000,
                                 fetchedAt: "2026-12-03T20:00:00Z")
    await client.succeed(quote)
    await newRequest.value
    await client.fail("BTC")
    #expect(await oldRequest.value == BudgetStore.discardedQuoteMessage)
    #expect(store.document.allCryptoAssets[0].symbol == "ETH")
    #expect(store.document.allCryptoAssets[0].pricePerUnitPLNUnits == quote.pricePerUnitPLNUnits)
    #expect(store.cryptoPriceErrors[asset.id] == nil)
    #expect(!store.refreshingCryptoIDs.contains(asset.id))
}
