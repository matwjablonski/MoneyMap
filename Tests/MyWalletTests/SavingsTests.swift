import Foundation
import Testing
@testable import MyWallet

private func ok(_ value: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(value, sourceLocation: sourceLocation)
}

private func day(_ text: String) -> Date { SavingsDates.date(text)! }

private func deposit(_ capitalization: DepositCapitalization = .yearly, rate: Int = 500,
                     start: String = "2026-01-01", end: String = "2027-01-01") -> TermDeposit {
    TermDeposit(id: "d", name: "Lokata", bank: "Bank", principalCents: 1_000_000, annualRateBasisPoints: rate,
                startDate: start, endDate: end, capitalization: capitalization)
}

@Test func oneYearDepositAtFivePercentPaysFivePercentWithYearlyOrFinalCapitalization() {
    for mode in [DepositCapitalization.yearly, .atMaturity] {
        #expect(deposit(mode).valueAtMaturityCents == 1_050_000)
        #expect(deposit(mode).interestAtMaturityCents == 50_000)
    }
}

@Test func moreFrequentCapitalizationEarnsSlightlyMore() {
    let yearly = deposit(.yearly).valueAtMaturityCents
    let quarterly = deposit(.quarterly).valueAtMaturityCents
    let monthly = deposit(.monthly).valueAtMaturityCents
    #expect(yearly < quarterly && quarterly < monthly)
    #expect((1_051_000...1_051_300).contains(monthly))
}

@Test func valueGrowsWithDaysAndIsCappedAtMaturityAndBeforeStart() {
    let item = deposit(.atMaturity)
    #expect(item.valueCents(on: day("2025-12-01")) == 0)
    #expect(item.valueCents(on: day("2026-01-01")) == 1_000_000)
    // 73 days at 5% on 10 000 zł = 100 zł.
    #expect(item.valueCents(on: day("2026-03-15")) == 1_010_000)
    #expect(item.valueCents(on: day("2030-01-01")) == 1_050_000)
}

@Test func statusFollowsDatesAndClosedDepositsAreWorthNothing() {
    var item = deposit()
    #expect(item.status(on: day("2025-06-01")) == .upcoming)
    #expect(item.status(on: day("2026-06-01")) == .active)
    #expect(item.status(on: day("2027-01-01")) == .matured)
    item.isClosed = true
    #expect(item.status(on: day("2026-06-01")) == .closed)
    #expect(item.valueCents(on: day("2026-06-01")) == 0)
}

@Test func zeroRateKeepsThePrincipal() {
    #expect(deposit(.monthly, rate: 0).valueAtMaturityCents == 1_000_000)
}

@Test func validationRejectsBadDepositsAndAccounts() {
    var item = deposit()
    item.endDate = "2025-01-01"
    #expect(!item.isValid)
    item = deposit(); item.principalCents = 0
    #expect(!item.isValid)
    item = deposit(); item.startDate = "2026-02-30"
    #expect(!item.isValid)
    item = deposit(rate: 10_001)
    #expect(!item.isValid)
    #expect(!SavingsAccount(id: "a", name: " ", bank: "B", balanceCents: 0, balanceDate: "2026-01-01").isValid)
    #expect(!SavingsAccount(id: "a", name: "A", bank: "B", balanceCents: -1, balanceDate: "2026-01-01").isValid)
    #expect(!SavingsAccount(id: "a", name: "A", bank: "B", balanceCents: 1, balanceDate: "bad").isValid)
}

@Test func accountsAndDepositsAreStoredUniquelyAndRoundTripThroughJson() throws {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let account = SavingsAccount(id: "a", name: "Konto", bank: "Bank", balanceCents: 500_000,
                                 balanceDate: "2026-12-01", annualRateBasisPoints: 450)
    ok(document.upsertSavingsAccount(account))
    var duplicate = account; duplicate.id = "b"; duplicate.name = "konto"
    ok(!document.upsertSavingsAccount(duplicate))
    #expect(account.projectedYearlyInterestCents == 22_500)
    ok(document.upsertTermDeposit(deposit()))
    let decoded = try JSONDecoder().decode(BudgetDocument.self, from: JSONEncoder().encode(document))
    #expect(decoded.allSavingsAccounts == document.allSavingsAccounts)
    #expect(decoded.allTermDeposits == document.allTermDeposits)
    ok(document.removeTermDeposit(id: "d"))
    ok(document.removeSavingsAccount(id: "a"))
    #expect(document.allSavingsAccounts.isEmpty && document.allTermDeposits.isEmpty)
    let legacy = Data(#"{"months":[],"entries":[],"income":{},"reserve":{},"sourceTotals":{}}"#.utf8)
    #expect(try JSONDecoder().decode(BudgetDocument.self, from: legacy).allTermDeposits.isEmpty)
}

private func fullDocument() -> BudgetDocument {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    ok(document.upsertSavingsAccount(SavingsAccount(id: "a", name: "Konto", bank: "Bank",
        balanceCents: 500_000, balanceDate: "2026-12-01")))
    ok(document.upsertTermDeposit(deposit(.atMaturity, start: "2026-01-01", end: "2027-01-01")))
    ok(document.upsertBondPosition(BondPosition(id: "b", name: "EDO0634", kind: .treasury, units: 10,
        costCents: 100_000, currentValueCents: 107_140, valueDate: "2026-01-01")))
    return document
}

@Test func overviewCountsSavingsDepositsAndBondsAsSeparateAssets() {
    let asOf = day("2026-03-15")
    let snapshot = OverviewFinanceSnapshot(document: fullDocument(), asOf: asOf)
    let values = Dictionary(uniqueKeysWithValues: snapshot.assets.map { ($0.id, $0.valueCents) })
    #expect(values["savings"] == 500_000)
    #expect(values["deposits"] == 1_010_000)
    #expect(values["bonds"] == 107_140)
    #expect(snapshot.assetTotalCents == 1_617_140)
    #expect(snapshot.staleBonds == ["EDO0634"])
}

@Test func closedDepositsLeaveTheOverviewAndFamilyBalances() {
    var document = fullDocument()
    var closed = document.allTermDeposits[0]
    closed.isClosed = true
    ok(document.upsertTermDeposit(closed))
    let asOf = day("2026-03-15")
    #expect(OverviewFinanceSnapshot(document: document, asOf: asOf).assets.contains { $0.id == "deposits" } == false)
    #expect(!FamilyBalanceSnapshot(document: document, asOf: asOf).items.contains { $0.id == "deposit:d" })
}

@Test func familyTotalsMatchTheOverviewAndOwnershipSplitsTheNewAssets() {
    var document = fullDocument()
    let asOf = day("2026-03-15")
    ok(document.upsertFamilyMember(FamilyMember(id: "m1", name: "Anna")))
    ok(document.upsertFamilyMember(FamilyMember(id: "m2", name: "Jan")))
    ok(document.setOwnership([OwnershipShare(memberID: "m1", basisPoints: 5_000),
                              OwnershipShare(memberID: "m2", basisPoints: 5_000)], for: "savings:a"))
    ok(document.setOwnership([OwnershipShare(memberID: "m1", basisPoints: 10_000)], for: "bond:b"))
    let family = FamilyBalanceSnapshot(document: document, asOf: asOf)
    #expect(family.assetTotalCents == OverviewFinanceSnapshot(document: document, asOf: asOf).assetTotalCents)
    let anna = family.members.first { $0.id == "m1" }
    let jan = family.members.first { $0.id == "m2" }
    #expect(anna?.assetsCents == 250_000 + 107_140)
    #expect(jan?.assetsCents == 250_000)
    #expect(family.unassignedAssetsCents == 1_010_000)
}

@Test func newAssetClassesMapFromOverviewIdsAndCanHaveTargets() {
    #expect(PortfolioAssetClass(overviewAssetID: "savings") == .savings)
    #expect(PortfolioAssetClass(overviewAssetID: "deposits") == .deposits)
    #expect(PortfolioAssetClass(overviewAssetID: "bonds") == .bonds)
    var document = fullDocument()
    ok(document.setPortfolioTargets([StockAllocationTarget(id: "savings", basisPoints: 3_000),
                                     StockAllocationTarget(id: "deposits", basisPoints: 4_000),
                                     StockAllocationTarget(id: "bonds", basisPoints: 3_000)],
                                    dimension: .assetClass))
    let rows = PortfolioAdvisor.advice(for: document, asOf: day("2027-01-01")).rows[.assetClass] ?? []
    #expect(Set(rows.map(\.rawID)) == ["savings", "deposits", "bonds"])
    #expect(rows.allSatisfy { $0.baseCents == 500_000 + 1_050_000 + 107_140 })
}

@Test func monthEndStartsDoNotSkipOrDoubleCapitalizationPeriods() {
    let item = deposit(.monthly, start: "2026-01-31", end: "2026-04-30")
    // Periods end on Feb 28, Mar 31, Apr 30 (28 + 31 + 30 days).
    let expected = 1_000_000.0 * (1 + 0.05 * 28 / 365) * (1 + 0.05 * 31 / 365) * (1 + 0.05 * 30 / 365)
    #expect(abs(Double(item.valueAtMaturityCents) - expected) <= 1)
}

@Test func leapYearSpanPaysForTheExtraDayAndDepositsBeyondFiftyYearsAreRejected() {
    #expect(deposit(.atMaturity, start: "2027-03-01", end: "2028-03-01").valueAtMaturityCents == 1_050_137)
    #expect(!deposit(.monthly, start: "2026-01-01", end: "9999-01-01").isValid)
}

@Test func depositsStartingInTheFutureAreNotYetCounted() {
    #expect(deposit().status(on: day("2025-12-31")) == .upcoming)
    #expect(deposit().valueCents(on: day("2025-12-31")) == 0)
}

@Test func foreignCurrencyAccountsAndBondsAreConvertedWithTheStoredRate() {
    var document = fullDocument()
    ok(document.upsertSavingsAccount(SavingsAccount(id: "usd", name: "Konto USD", bank: "Bank",
        balanceCents: 100_000, balanceDate: "2026-12-01", currency: .usd)))
    ok(document.upsertBondPosition(BondPosition(id: "eur", name: "Bund", kind: .corporate, units: 1,
        costCents: 90_000, currentValueCents: 100_000, valueDate: "2026-03-01", currency: .eur)))
    let asOf = day("2026-03-15")
    // No rates yet: the foreign positions are listed as unvalued and left out of the totals.
    var snapshot = OverviewFinanceSnapshot(document: document, asOf: asOf)
    #expect(snapshot.assetTotalCents == 1_617_140)
    #expect(snapshot.assetsWithoutQuote.contains("Konto USD · Konto USD"))
    #expect(snapshot.assetsWithoutQuote.contains("Obligacja EUR · Bund"))
    ok(document.setCashQuote(CashQuote(currency: .usd, rateTenThousandthsPLN: 40_000,
        effectiveDate: "2026-03-01", source: .manual)))
    ok(document.setCashQuote(CashQuote(currency: .eur, rateTenThousandthsPLN: 43_000,
        effectiveDate: "2026-03-01", source: .manual)))
    snapshot = OverviewFinanceSnapshot(document: document, asOf: asOf)
    let values = Dictionary(uniqueKeysWithValues: snapshot.assets.map { ($0.id, $0.valueCents) })
    #expect(values["savings"] == 500_000 + 400_000)
    #expect(values["bonds"] == 107_140 + 430_000)
    #expect(snapshot.assetsWithoutQuote.isEmpty)
    let family = FamilyBalanceSnapshot(document: document, asOf: asOf)
    #expect(family.assetTotalCents == snapshot.assetTotalCents)
}

@Test func currencyIsOptionalInOlderFilesAndFormatsPerCurrency() throws {
    let legacy = Data(#"{"id":"a","name":"K","bank":"B","balanceCents":100,"balanceDate":"2026-01-01"}"#.utf8)
    let account = try JSONDecoder().decode(SavingsAccount.self, from: legacy)
    #expect(account.effectiveCurrency == .pln)
    #expect(SavingsCurrency.format(123_456, .pln) == Money.format(123_456))
    #expect(SavingsCurrency.format(123_456, .usd).hasSuffix("USD"))
}
