import Foundation
import Testing
@testable import MyWallet

private func cryptoAsset() -> CryptoAsset {
    CryptoAsset(id: "btc", symbol: "BTC", name: "Bitcoin", trades: [], holdings: [],
                pricePerUnitPLNUnits: 20_000_000_000_000)
}

@Test func cryptoSalesReduceOwnedQuantityAndReconcileStorage() {
    var asset = cryptoAsset()
    let buy = CryptoTrade(id: "buy", date: "2026-01-01", kind: .buy,
                          quantityUnits: 200_000_000, amountCents: 40_000_000)
    let bought = asset.upsertTrade(buy)
    let addedWallet = asset.upsertHolding(CryptoHolding(id: "wallet", name: "Portfel", quantityUnits: 0))
    let addedExchange = asset.upsertHolding(CryptoHolding(id: "exchange", name: "Giełda", quantityUnits: 0))
    let allocated = asset.setAllocations(["wallet": 100_000_000, "exchange": 100_000_000])
    #expect(bought && addedWallet && addedExchange && allocated)
    #expect(asset.unallocatedUnits == 0)

    let sell = CryptoTrade(id: "sell", date: "2026-02-01", kind: .sell,
                           quantityUnits: 100_000_000, amountCents: 25_000_000,
                           sourceHoldingID: "exchange")
    let sold = asset.upsertTrade(sell)
    #expect(sold)
    #expect(asset.remainingUnits == 100_000_000)
    #expect(asset.heldUnits == 100_000_000)
    #expect(asset.holdings.first(where: { $0.id == "wallet" })?.quantityUnits == 100_000_000)
    #expect(asset.holdings.first(where: { $0.id == "exchange" })?.quantityUnits == 0)
    #expect(asset.unallocatedUnits == 0)
    #expect(asset.valueCents == 20_000_000)
    let overallocated = asset.setAllocations(["wallet": 100_000_001, "exchange": 0])
    let removedBuy = asset.removeTrade(id: "buy")
    #expect(!overallocated)
    #expect(!removedBuy)
    #expect(asset.remainingUnits == 100_000_000)
}

@Test func cryptoRejectsSaleBeforePurchaseAndPreservesPreviousState() {
    var asset = cryptoAsset()
    let buy = CryptoTrade(id: "buy", date: "2026-03-01", kind: .buy,
                          quantityUnits: 100_000_000, amountCents: 10_000_000)
    let sell = CryptoTrade(id: "sell", date: "2026-02-01", kind: .sell,
                           quantityUnits: 50_000_000, amountCents: 5_000_000)
    let bought = asset.upsertTrade(buy)
    let sold = asset.upsertTrade(sell)
    #expect(bought)
    #expect(!sold)
    #expect(asset.trades == [buy])
    #expect(CryptoQuantity.parse("0,00000001") == 1)
    #expect(CryptoQuantity.parse("0,000000001") == nil)
}

@Test func reducingAndDeletingSaleRestoresUnitsToItsSource() {
    var asset = cryptoAsset()
    let buy = CryptoTrade(id: "buy", date: "2026-01-01", kind: .buy,
                          quantityUnits: 200_000_000, amountCents: 40_000_000)
    let bought = asset.upsertTrade(buy)
    let added = asset.upsertHolding(CryptoHolding(id: "exchange", name: "Giełda",
                                               quantityUnits: 0))
    let allocated = asset.setAllocations(["exchange": 100_000_000])
    let sale = CryptoTrade(id: "sale", date: "2026-02-01", kind: .sell,
                           quantityUnits: 100_000_000, amountCents: 25_000_000,
                           sourceHoldingID: "exchange")
    let sold = asset.upsertTrade(sale)
    #expect(bought && added && allocated && sold)
    #expect(asset.holdings[0].quantityUnits == 0)
    var reduced = sale
    reduced.quantityUnits = 50_000_000
    let edited = asset.upsertTrade(reduced)
    #expect(edited)
    #expect(asset.holdings[0].quantityUnits == 50_000_000)
    #expect(asset.unallocatedUnits == 100_000_000)
    let removed = asset.removeTrade(id: sale.id)
    #expect(removed)
    #expect(asset.holdings[0].quantityUnits == 100_000_000)
    #expect(asset.unallocatedUnits == 100_000_000)
}

@Test func cryptoValuesCoinsPricedBelowOneGrosz() {
    var asset = CryptoAsset(id: "small", symbol: "SMALL", name: "Mała waluta",
                            trades: [], holdings: [], pricePerUnitPLNUnits: 1_000)
    let bought = asset.upsertTrade(CryptoTrade(id: "buy", date: "2026-01-01", kind: .buy,
                                               quantityUnits: 10_000_000_000_000,
                                               amountCents: 100))
    #expect(bought)
    #expect(CryptoQuantity.format(asset.pricePerUnitPLNUnits) == "0,00001")
    #expect(asset.valueCents == 100)
}

@Test @MainActor func cryptoAssetsPersistAndAppearInOverview() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("budget.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = BudgetStore(fileURL: url)
    var asset = cryptoAsset()
    asset.pricePerUnitPLNUnits = 0
    #expect(store.upsertCryptoAsset(asset))
    let recorded = store.updateCryptoAsset(id: asset.id) {
        $0.upsertTrade(CryptoTrade(id: "buy", date: "2026-01-01", kind: .buy,
                                  quantityUnits: 100_000_000, amountCents: 10_000_000))
    }
    #expect(recorded)
    let withoutQuote = OverviewFinanceSnapshot(document: store.document)
    #expect(withoutQuote.assetsWithoutQuote.contains("BTC"))
    let quoted = store.updateCryptoAsset(id: asset.id) {
        $0.pricePerUnitPLNUnits = 20_000_000_000_000
        return true
    }
    #expect(quoted)
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.allCryptoAssets.count == 1)
    #expect(reloaded.document.allCryptoAssets[0].remainingUnits == 100_000_000)
    #expect(OverviewFinanceSnapshot(document: reloaded.document).assets.contains {
        $0.name == "Kryptowaluty" && $0.valueCents == 20_000_000
    })
}
