import Foundation
import Testing
@testable import MoneyMap

private enum MockGoldPriceError: Error { case unavailable }

private struct MockGoldPriceClient: GoldPriceFetching {
    let result: Result<NBPGoldQuote, MockGoldPriceError>

    func fetchLatest() async throws -> NBPGoldQuote { try result.get() }
}

@MainActor private func sampleGoldStore(at url: URL, client: MockGoldPriceClient) -> BudgetStore {
    let store = BudgetStore(fileURL: url, goldPriceClient: client)
    store.document.gold = GoldPortfolio(purchases: [], holdings: [], pricePerOunceCents: 1_000_000,
                                        sourceDescription: nil, quoteSource: .spreadsheet, allocationVersion: 1)
    store.save()
    return store
}

@Test func goldQuantityParsingKeepsFourDecimalPlaces() {
    #expect(GoldQuantity.parse("31,1035") == 311_035)
    #expect(GoldQuantity.parse("0,3453") == 3_453)
    #expect(GoldQuantity.parse("0,34535") == nil)
    #expect(GoldQuantity.parse("-1") == nil)
}

@Test func nbpQuoteDecodesPriceAndPublicationDate() throws {
    let response = Data(#"[{"data":"2026-12-03","cena":475.33}]"#.utf8)
    let quote = try NBPGoldPriceClient.decode(response)
    #expect(quote.date == "2026-12-03")
    #expect(quote.pricePerGramCents == 47_533)
    #expect(quote.pricePerOunceCents == 1_478_443)
    #expect(throws: NBPGoldPriceError.self) {
        try NBPGoldPriceClient.decode(Data(#"[{"data":"2026-02-31","cena":475.33}]"#.utf8))
    }
    #expect(throws: NBPGoldPriceError.self) {
        try NBPGoldPriceClient.decode(Data(#"[{"data":"2026-12-03","cena":-1}]"#.utf8))
    }
}

@Test @MainActor func nbpRefreshPersistsQuoteAndManualRateStopsAutomaticOverwrite() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let quote = NBPGoldQuote(date: "2026-12-03", pricePerGramCents: 47_533)
    let store = sampleGoldStore(at: url, client: MockGoldPriceClient(result: .success(quote)))
    await store.refreshGoldPriceIfNeeded()
    #expect(store.document.gold?.pricePerOunceCents == 1_478_443)
    #expect(store.document.gold?.pricePerGramCents == 47_533)
    #expect(store.document.gold?.quoteDate == "2026-12-03")
    #expect(store.document.gold?.effectiveQuoteSource == .nbp)
    #expect(BudgetStore(fileURL: url).document.gold?.quoteDate == "2026-12-03")

    store.setGoldPricePerOunce(1_600_000)
    #expect(store.document.gold?.effectiveQuoteSource == .manual)
    #expect(store.document.gold?.quoteDate == nil)
    let reopened = BudgetStore(fileURL: url, goldPriceClient: MockGoldPriceClient(result: .success(quote)))
    await reopened.refreshGoldPriceIfNeeded()
    #expect(reopened.document.gold?.pricePerOunceCents == 1_600_000)
    await reopened.refreshGoldPrice()
    #expect(reopened.document.gold?.pricePerOunceCents == 1_478_443)
    #expect(reopened.document.gold?.effectiveQuoteSource == .nbp)
}

@Test @MainActor func failedNBPRefreshKeepsSavedRateAndShowsError() async {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = sampleGoldStore(at: url, client: MockGoldPriceClient(result: .failure(.unavailable)))
    let before = store.document.gold?.pricePerOunceCents
    await store.refreshGoldPrice()
    #expect(store.document.gold?.pricePerOunceCents == before)
    #expect(store.goldPriceError?.contains("Zachowano zapisany kurs") == true)
    #expect(store.isRefreshingGoldPrice == false)
}
