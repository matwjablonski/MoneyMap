import Foundation
import Testing
@testable import MyWallet

private func sampleMetalPortfolio() -> MetalPortfolio {
    MetalPortfolio(
        purchases: [
            MetalPurchase(id: "first", date: "2026-01-01", quantityTenThousandthGrams: 622_070,
                          pricePerGramCents: 400, amountCents: 24_846),
            MetalPurchase(id: "second", date: "2026-02-01", quantityTenThousandthGrams: 622_070,
                          pricePerGramCents: 400, amountCents: 24_846)
        ],
        holdings: [MetalHolding(id: "safe", name: "Sejf", quantityTenThousandthGrams: 0,
                                quantityTenThousandthOunces: 0)],
        pricePerOunceCents: 17_353
    )
}

@Test func allocationsAcceptPercentGramsAndOuncesWithoutExceedingPurchases() {
    var portfolio = sampleMetalPortfolio()
    #expect(portfolio.purchasedTenThousandthGrams == 1_244_140)
    #expect(portfolio.unallocatedTenThousandthGrams == 1_244_140)
    #expect(portfolio.valueCents > 0)
    let percent = MetalAllocationCalculator.amounts(for: portfolio, inputs: ["safe": "100"], mode: .percent)
    let grams = MetalAllocationCalculator.amounts(for: portfolio, inputs: ["safe": "124,414"], mode: .grams)
    let ounces = MetalAllocationCalculator.amounts(for: portfolio, inputs: ["safe": "4"], mode: .ounces)
    #expect(percent == ["safe": 1_244_140])
    #expect(grams == percent)
    #expect(ounces == percent)
    #expect(MetalAllocationCalculator.amounts(for: portfolio, inputs: ["safe": "5"], mode: .ounces) == nil)
    let accepted = portfolio.setAllocations(percent!)
    #expect(accepted)
    #expect(portfolio.heldTenThousandthGrams == portfolio.purchasedTenThousandthGrams)
    #expect(portfolio.unallocatedTenThousandthGrams == 0)
    #expect(portfolio.holdings[0].quantityTenThousandthOunces == 40_000)
    let rejected = portfolio.setAllocations(["safe": 1_244_141])
    #expect(!rejected)
    #expect(portfolio.heldTenThousandthGrams == 1_244_140)
}

@Test func changingPurchasesReconcilesStorageAndDeletionReturnsToUnallocated() {
    var portfolio = sampleMetalPortfolio()
    let allocated = portfolio.setAllocations(["safe": 1_244_140])
    #expect(allocated)
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.silver = portfolio
    let removed = document.removeSilverPurchase(id: "first")
    #expect(removed)
    #expect(document.silver?.purchasedTenThousandthGrams == 622_070)
    #expect(document.silver?.heldTenThousandthGrams == 622_070)
    #expect(document.silver?.unallocatedTenThousandthGrams == 0)
    let inserted = document.upsertSilverPurchase(MetalPurchase(id: "third", date: "2026-03-01",
                                                               quantityTenThousandthGrams: 311_035,
                                                               pricePerGramCents: 400, amountCents: 12_423))
    #expect(inserted)
    #expect(document.silver?.unallocatedTenThousandthGrams == 311_035)
    let removedHolding = document.removeSilverHolding(id: "safe")
    #expect(removedHolding)
    #expect(document.silver?.heldTenThousandthGrams == 0)
    #expect(document.silver?.unallocatedTenThousandthGrams == 933_105)
}

@Test func percentEditorOpensWithValidFullAllocationAfterRounding() {
    var portfolio = sampleMetalPortfolio()
    portfolio.holdings = [
        MetalHolding(id: "first", name: "Pierwsze", quantityTenThousandthGrams: 414_713,
                     quantityTenThousandthOunces: 0),
        MetalHolding(id: "second", name: "Drugie", quantityTenThousandthGrams: 414_713,
                     quantityTenThousandthOunces: 0),
        MetalHolding(id: "third", name: "Trzecie", quantityTenThousandthGrams: 414_714,
                     quantityTenThousandthOunces: 0)
    ]
    let inputs = MetalAllocationCalculator.initialInputs(for: portfolio, mode: .percent)
    let amounts = MetalAllocationCalculator.amounts(for: portfolio, inputs: inputs, mode: .percent)
    #expect(amounts != nil)
    #expect(amounts?.values.reduce(0, +) == portfolio.purchasedTenThousandthGrams)
}

@Test func ounceEditorRoundTripsSmallGramAllocationExactly() {
    var portfolio = sampleMetalPortfolio()
    portfolio.purchases = [MetalPurchase(id: "small", date: "2026-01-01",
                                         quantityTenThousandthGrams: 10_000,
                                         pricePerGramCents: 400, amountCents: 400)]
    let accepted = portfolio.setAllocations(["safe": 10_000])
    #expect(accepted)
    let inputs = MetalAllocationCalculator.initialInputs(for: portfolio, mode: .ounces)
    #expect(MetalAllocationCalculator.amounts(for: portfolio, inputs: inputs, mode: .ounces)
            == ["safe": 10_000])
}

@Test func percentEditorRoundTripsPartialGramAllocationExactly() {
    var portfolio = sampleMetalPortfolio()
    let accepted = portfolio.setAllocations(["safe": 10_000])
    #expect(accepted)
    let inputs = MetalAllocationCalculator.initialInputs(for: portfolio, mode: .percent)
    #expect(MetalAllocationCalculator.amounts(for: portfolio, inputs: inputs, mode: .percent)
            == ["safe": 10_000])
}
