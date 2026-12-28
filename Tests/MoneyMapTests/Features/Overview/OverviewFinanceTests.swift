import Foundation
import Testing
@testable import MoneyMap

@Test func overviewIncludesOnlyPricedInvestmentsAndDatesKnownLoanBalances() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let purchase = MetalPurchase(id: "purchase", date: "2026-01-01",
                                 quantityTenThousandthGrams: 311_035,
                                 pricePerGramCents: 500, amountCents: 15_552)
    document.gold = MetalPortfolio(purchases: [purchase], holdings: [], pricePerOunceCents: 100_000)
    document.silver = MetalPortfolio(purchases: [purchase], holdings: [], pricePerOunceCents: 0)
    document.loans = [Loan(id: "loan", name: "Kredyt testowy", originalPrincipal: 200_000,
                           openingBalance: 150_000, balanceDate: "2026-10-12",
                           annualRateBasisPoints: nil, monthlyInstallment: 0,
                           linkedExpenseID: nil, payments: [])]

    let snapshot = OverviewFinanceSnapshot(document: document)
    #expect(snapshot.assets == [OverviewAsset(id: "Złoto", name: "Złoto", valueCents: 100_000)])
    #expect(snapshot.assetTotalCents == 100_000)
    #expect(snapshot.assetsWithoutQuote == ["Srebro"])
    #expect(snapshot.liabilityTotalCents == 150_000)
    #expect(snapshot.liabilityStartingTotalCents == 200_000)
    #expect(snapshot.liabilityPaidTotalCents == 50_000)
    #expect(snapshot.liabilityPaidFraction == 0.25)
    #expect(snapshot.liabilities[0].asOfDate == "2026-10-12")
    #expect(!snapshot.liabilities[0].hasUnresolvedPayments)
}

@Test func overviewShowsOneRepaymentProgressAcrossLoansAndLiabilities() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.loans = [Loan(id: "loan", name: "Kredyt", originalPrincipal: 200_000,
        openingBalance: 150_000, balanceDate: "2026-10-12", annualRateBasisPoints: nil,
        monthlyInstallment: 0, linkedExpenseID: nil, payments: [])]
    document.householdLiabilities = [HouseholdLiability(id: "debt", name: "Zobowiązanie",
        openingBalanceCents: 100_000, installments: [LiabilityInstallment(id: "installment",
            name: "Rata", plannedAmountCents: 50_000, parts: [
                LiabilityPaymentPart(id: "paid", name: "Kapitał", dueDate: "2026-01-01",
                    amountCents: 40_000, balanceReductionCents: 40_000, isPaid: true),
                LiabilityPaymentPart(id: "future", name: "Odsetki i kapitał", dueDate: "2027-01-01",
                    amountCents: 10_000, balanceReductionCents: 5_000, isPaid: false)])])]
    let snapshot = OverviewFinanceSnapshot(document: document)
    #expect(snapshot.liabilityStartingTotalCents == 300_000)
    #expect(snapshot.liabilityPaidTotalCents == 90_000)
    #expect(snapshot.liabilityTotalCents == 210_000)
    #expect(snapshot.liabilityPaidFraction == 0.3)
    #expect(snapshot.liabilities.map(\.balanceCents) == [150_000, 60_000])
    #expect(snapshot.liabilities.map(\.paidCents) == [50_000, 40_000])
    #expect(snapshot.liabilities.map(\.paidFraction) == [0.25, 0.4])
}

@Test func individualDebtProgressHandlesFullyPaidAndZeroOpeningAmounts() {
    let paid = OverviewLiability(id: "paid", name: "Spłacony", startingCents: 50_000,
        balanceCents: 0, asOfDate: "2026-12-05", hasUnresolvedPayments: false)
    let empty = OverviewLiability(id: "empty", name: "Pusty", startingCents: 0,
        balanceCents: 0, asOfDate: "planu spłat", hasUnresolvedPayments: false)
    #expect(paid.paidCents == 50_000 && paid.paidFraction == 1)
    #expect(empty.paidCents == 0 && empty.paidFraction == 0)
}

@Test func overviewFlagsLoanBalanceWhenLaterPaymentLacksPrincipalData() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.loans = [Loan(id: "loan", name: "Kredyt testowy", originalPrincipal: 200_000,
                           openingBalance: 150_000, balanceDate: "2026-10-12",
                           annualRateBasisPoints: nil, monthlyInstallment: 0,
                           linkedExpenseID: nil,
                           payments: [LoanPayment(id: "payment", date: "2026-11-12", installment: 10_000,
                                                  overpayment: 0, principalPaid: nil,
                                                  interestPaid: nil, balanceAfter: nil)])]

    let snapshot = OverviewFinanceSnapshot(document: document)
    #expect(snapshot.liabilities[0].balanceCents == 150_000)
    #expect(snapshot.liabilities[0].asOfDate == "2026-10-12")
    #expect(snapshot.liabilities[0].hasUnresolvedPayments)
}

@Test func investmentPolicyWithoutGuaranteedValueIsReportedAsExcluded() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.insurancePolicies = [InsurancePolicy(id: "policy", insuredPerson: "Anna", insurer: "Firma",
        policyNumber: "POL-1", kind: "Inwestycyjne", deathBenefitCents: 0, beneficiaries: [],
        type: .investment, investment: nil)]
    let snapshot = OverviewFinanceSnapshot(document: document)
    #expect(snapshot.insuranceWithoutGuarantee == ["POL-1"])
    #expect(snapshot.assetTotalCents == 0)
}

@Test func overviewGroupsCryptocurrenciesAndStockAccounts() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let buy = CryptoTrade(id: "buy", date: "2026-01-01", kind: .buy,
                          quantityUnits: 100_000_000, amountCents: 100)
    document.cryptoAssets = [
        CryptoAsset(id: "btc", symbol: "BTC", name: "Bitcoin", trades: [buy], holdings: [],
                    pricePerUnitPLNUnits: 100_000_000),
        CryptoAsset(id: "eth", symbol: "ETH", name: "Ether", trades: [buy], holdings: [],
                    pricePerUnitPLNUnits: 200_000_000)
    ]
    let stockBuy = StockTrade(id: "stock-buy", date: "2026-01-01", kind: .buy,
                              quantityHundredMillionthShares: 100_000_000, amountCents: 1_000)
    document.stockPositions = StockAccount.allCases.map { account in
        StockPosition(id: account.id, symbol: "ABC", name: "ABC SA", account: account,
                      trades: [stockBuy], pricePerShareTenThousandthPLN: 100_000)
    }
    let snapshot = OverviewFinanceSnapshot(document: document)
    #expect(snapshot.assets.map(\.name) == ["Kryptowaluty", "Akcje", "IKE", "IKZE"])
    #expect(snapshot.assets.first?.valueCents == document.allCryptoAssets.reduce(0) { $0 + $1.valueCents })
    #expect(snapshot.assets.filter { ["Akcje", "IKE", "IKZE"].contains($0.name) }.count == 3)
}
