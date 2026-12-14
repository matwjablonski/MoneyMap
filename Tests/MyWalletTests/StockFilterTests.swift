import Foundation
import Testing
@testable import MyWallet

private func company(_ symbol: String, country: String? = nil, sector: StockSector? = nil) -> StockInstrument {
    StockInstrument(id: symbol, symbol: symbol, name: "\(symbol) SA", pricePerShareTenThousandthPLN: 0,
                    countryCode: country, sector: sector)
}

private func trade(_ id: String, _ kind: StockTradeKind, _ date: String) -> StockTrade {
    StockTrade(id: id, date: date, kind: kind,
               quantityHundredMillionthShares: 100_000_000, amountCents: 10_000)
}

private func emptyDocument() -> BudgetDocument {
    BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
}

@Test func accountStockListHasOnlyCompaniesTradedThereWithSoldOnesApart() {
    var document = emptyDocument()
    for symbol in ["ZZZ", "AAA", "SOLD", "OTHER", "NONE"] {
        let added = document.upsertStockInstrument(company(symbol))
        #expect(added)
    }
    let booked = [
        document.upsertStockTrade(trade("1", .buy, "2026-01-01"), instrumentID: "ZZZ", account: .ike),
        document.upsertStockTrade(trade("2", .buy, "2026-01-01"), instrumentID: "AAA", account: .ike),
        document.upsertStockTrade(trade("3", .buy, "2026-01-01"), instrumentID: "SOLD", account: .ike),
        document.upsertStockTrade(trade("4", .sell, "2026-02-01"), instrumentID: "SOLD", account: .ike),
        document.upsertStockTrade(trade("5", .buy, "2026-01-01"), instrumentID: "OTHER", account: .ikze)
    ]
    #expect(booked.allSatisfy { $0 })

    let ike = document.stockInstruments(on: .ike)
    #expect(ike.held.map(\.symbol) == ["AAA", "ZZZ"])
    #expect(ike.sold.map(\.symbol) == ["SOLD"])
    #expect(document.stockInstruments(notOn: .ike).map(\.symbol) == ["NONE", "OTHER"])

    let brokerage = document.stockInstruments(on: .brokerage)
    #expect(brokerage.held.isEmpty && brokerage.sold.isEmpty)
    #expect(document.stockInstruments(notOn: .brokerage).map(\.symbol) == ["AAA", "NONE", "OTHER", "SOLD", "ZZZ"])
}

@Test func stockFilterCombinesCountryAndSectorAndFindsUnclassified() {
    let companies = [company("PKO", country: "PL", sector: .finance),
                     company("CDR", country: "PL", sector: .media),
                     company("JPM", country: "US", sector: .finance),
                     company("OLD")]
    func matching(_ filter: StockFilter) -> [String] { companies.filter(filter.matches).map(\.symbol) }

    #expect(matching(StockFilter()) == ["PKO", "CDR", "JPM", "OLD"])
    #expect(matching(StockFilter(country: .value("PL"))) == ["PKO", "CDR"])
    #expect(matching(StockFilter(sector: .value(.finance))) == ["PKO", "JPM"])
    #expect(matching(StockFilter(country: .value("PL"), sector: .value(.finance))) == ["PKO"])
    #expect(matching(StockFilter(country: .missing)) == ["OLD"])
    #expect(matching(StockFilter(sector: .missing)) == ["OLD"])
}

@MainActor @Test func manualPriceKeepsDividendsDownloadedAfterTheSheetOpened() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("budget.json")
    var document = emptyDocument()
    let added = document.upsertStockInstrument(company("PKO"))
    #expect(added)
    try JSONEncoder().encode(document).write(to: file)
    let store = BudgetStore(fileURL: file)

    let openedWith = store.document.allStockInstruments[0]
    var downloaded = openedWith
    downloaded.dividends = DividendHistory(payments: [DividendPayment(date: "2026-05-01",
                                                                      amountTenThousandths: 25_000)],
                                           fetchedAt: "2026-12-14T10:00:00Z")
    let stored = store.upsertStockInstrument(downloaded)
    let saved = store.setManualStockPrice(650_000, for: openedWith)

    #expect(stored && saved)
    #expect(store.document.allStockInstruments[0].pricePerShareTenThousandthPLN == 650_000)
    #expect(store.document.allStockInstruments[0].dividends == downloaded.dividends)
}
