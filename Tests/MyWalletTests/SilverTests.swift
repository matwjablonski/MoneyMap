import Foundation
import Testing
@testable import MyWallet

private enum MockSilverError: Error { case unavailable }

private struct MockSilverClient: SilverPriceFetching {
    let result: Result<SilverSpotQuote, MockSilverError>
    func fetchLatest() async throws -> SilverSpotQuote { try result.get() }
}

@Test func silverSpotAndNBPExchangeRateProducePLNQuote() throws {
    let spot = Data(#"{"currency":"USD","name":"Silver","price":46.273499,"symbol":"XAG","updatedAt":"2026-12-03T17:23:12Z"}"#.utf8)
    let usd = Data(#"{"table":"A","code":"USD","rates":[{"effectiveDate":"2026-12-03","mid":3.75}]}"#.utf8)
    let quote = try SilverSpotClient.decode(spotData: spot, exchangeData: usd)
    #expect(quote.updatedAt == "2026-12-03T17:23:12Z")
    #expect(quote.exchangeRateDate == "2026-12-03")
    #expect(quote.pricePerOunceCents == 17_353)
    #expect(throws: SilverPriceError.self) {
        try SilverSpotClient.decode(
            spotData: Data(#"{"currency":"USD","price":46.27,"symbol":"XAU","updatedAt":"2026-12-03T17:23:12Z"}"#.utf8),
            exchangeData: usd)
    }
    #expect(throws: SilverPriceError.self) {
        try SilverSpotClient.decode(
            spotData: spot,
            exchangeData: Data(#"{"table":"A","code":"USD","rates":[{"effectiveDate":"2026-12-03","mid":-1}]}"#.utf8))
    }
}

@Test @MainActor func silverPortfolioIsIndependentAndQuotePersists() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let quote = SilverSpotQuote(updatedAt: "2026-12-03T17:23:12Z",
                                exchangeRateDate: "2026-12-03", pricePerOunceCents: 17_353)
    let store = BudgetStore(fileURL: url, silverPriceClient: MockSilverClient(result: .success(quote)))
    let goldBefore = store.document.gold
    let budgetBefore = store.document.total(in: "2026-11")
    #expect(store.document.silver?.purchases.isEmpty == true)
    #expect(store.document.silver?.holdings.isEmpty == true)
    #expect(store.document.silver?.pricePerOunceCents == 0)
    #expect(GoldQuantity.ounces(fromGrams: 311_035) == 10_000)
    store.upsertSilverPurchase(MetalPurchase(id: "silver-buy", date: "2026-12-03",
                                             quantityTenThousandthGrams: 311_035,
                                             pricePerGramCents: 500, amountCents: 15_000))
    store.upsertSilverHolding(MetalHolding(id: "silver-safe", name: "Sejf",
                                           quantityTenThousandthGrams: 311_035,
                                           quantityTenThousandthOunces: 10_000))
    await store.refreshSilverPriceIfNeeded()
    #expect(store.document.silver?.valueCents == 17_353)
    #expect(store.document.silver?.gainCents == 2_353)
    #expect(store.document.silver?.quoteDate == "2026-12-03T17:23:12Z")
    #expect(store.document.silver?.exchangeRateDate == "2026-12-03")
    #expect(store.document.gold == goldBefore)
    #expect(store.document.total(in: "2026-11") == budgetBefore)
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.silver?.purchases.count == 1)
    #expect(reloaded.document.silver?.holdings.count == 1)
    #expect(reloaded.document.silver?.valueCents == 17_353)
}

@Test @MainActor func silverManualRateAndNetworkFailureKeepSavedValue() async {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let quote = SilverSpotQuote(updatedAt: "2026-12-03T17:23:12Z",
                                exchangeRateDate: "2026-12-03", pricePerOunceCents: 17_353)
    let store = BudgetStore(fileURL: url, silverPriceClient: MockSilverClient(result: .success(quote)))
    store.setSilverPricePerOunce(20_000)
    await store.refreshSilverPriceIfNeeded()
    #expect(store.document.silver?.pricePerOunceCents == 20_000)
    #expect(store.document.silver?.effectiveQuoteSource == .manual)
    await store.refreshSilverPrice()
    #expect(store.document.silver?.pricePerOunceCents == 17_353)
    let failing = BudgetStore(fileURL: url, silverPriceClient: MockSilverClient(result: .failure(.unavailable)))
    await failing.refreshSilverPrice()
    #expect(failing.document.silver?.pricePerOunceCents == 17_353)
    #expect(failing.silverPriceError?.contains("Zachowano zapisany kurs") == true)
}

@Test @MainActor func addingSilverToExistingFileCreatesBackup() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let initial = BudgetStore(fileURL: url)
    initial.document.silver = nil
    initial.save()
    let before = try Data(contentsOf: url)
    let goldBefore = initial.document.gold
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.silver != nil)
    #expect(reloaded.document.gold == goldBefore)
    let backup = url.deletingLastPathComponent().appendingPathComponent("budget-before-silver-addition.json")
    #expect(try Data(contentsOf: backup) == before)
}
