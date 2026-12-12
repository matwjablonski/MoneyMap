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
    #expect(item.valueCents(on: day("2025-12-01")) == 1_000_000)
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
