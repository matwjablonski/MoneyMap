import SwiftUI

struct OverviewAsset: Identifiable, Equatable {
    let id: String
    let name: String
    let valueCents: Int
    var detail: String? = nil
}

struct OverviewLiability: Identifiable, Equatable {
    let id: String
    let name: String
    let startingCents: Int
    let balanceCents: Int
    let asOfDate: String
    let hasUnresolvedPayments: Bool

    var paidCents: Int { max(0, startingCents - balanceCents) }
    var paidFraction: Double {
        startingCents > 0 ? Double(paidCents) / Double(startingCents) : 0
    }
}

struct OverviewFinanceSnapshot {
    let assets: [OverviewAsset]
    let liabilities: [OverviewLiability]
    let assetsWithoutQuote: [String]
    let insuranceWithoutGuarantee: [String]
    let propertiesWithoutValuation: [String]
    let movablesWithoutValuation: [String]
    let staleBonds: [String]

    init(document: BudgetDocument, asOf: Date = Date(), companyHoldings: [FamilyCompanyHolding] = []) {
        var assets: [OverviewAsset] = []
        var assetsWithoutQuote: [String] = []
        for (name, portfolio) in [("Złoto", document.gold), ("Srebro", document.silver)] {
            guard let portfolio, portfolio.purchasedTenThousandthGrams > 0 else { continue }
            if portfolio.pricePerOunceCents > 0 {
                assets.append(OverviewAsset(id: name, name: name, valueCents: portfolio.valueCents))
            } else {
                assetsWithoutQuote.append(name)
            }
        }
        let ownedCrypto = document.allCryptoAssets.filter { $0.remainingUnits > 0 }
        let pricedCrypto = ownedCrypto.filter { $0.pricePerUnitPLNUnits > 0 }
        if !pricedCrypto.isEmpty {
            assets.append(OverviewAsset(id: "crypto", name: "Kryptowaluty",
                                        valueCents: pricedCrypto.reduce(0) { $0 + $1.valueCents }))
        }
        assetsWithoutQuote.append(contentsOf: ownedCrypto.filter {
            $0.pricePerUnitPLNUnits == 0
        }.map(\.symbol))
        for account in [StockAccount.brokerage, .ike, .ikze] {
            let positions = document.allStockPositions.filter {
                $0.account == account && $0.remainingShares > 0
            }
            let priced = positions.filter { $0.pricePerShareTenThousandthPLN > 0 }
            if !priced.isEmpty {
                assets.append(OverviewAsset(id: "stocks-\(account.id)",
                                            name: account == .brokerage ? "Akcje" : account.title,
                                            valueCents: priced.reduce(0) { $0 + $1.valueCents }))
            }
            assetsWithoutQuote.append(contentsOf: positions.filter {
                $0.pricePerShareTenThousandthPLN == 0
            }.map { "\($0.symbol) (\(account.title))" })
        }
        let cashPositions = document.allCashPositions.filter { $0.amountCents > 0 }
        let valuedCash = cashPositions.compactMap { position in
            position.valueCents(quote: document.cashQuote(for: position.currency))
        }
        let cashRegister = document.cashRegisterBalance(asOf: LoanDates.format(asOf)).map { max(0, $0) }
        if !valuedCash.isEmpty || cashRegister != nil {
            assets.append(OverviewAsset(id: "cash", name: "Gotówka",
                valueCents: valuedCash.reduce(0, +) + (cashRegister ?? 0)))
        }
        assetsWithoutQuote.append(contentsOf: cashPositions.filter {
            $0.valueCents(quote: document.cashQuote(for: $0.currency)) == nil
        }.map { "Gotówka \($0.currency.rawValue) · \($0.location)" })
        let brokerCash = document.allBrokerCashAccounts
        let valuedBrokerCash = brokerCash.compactMap { $0.valuePLNCents(in: document, asOf: asOf) }
        if !valuedBrokerCash.isEmpty {
            assets.append(OverviewAsset(id: "broker-cash", name: "Gotówka maklerska",
                valueCents: valuedBrokerCash.reduce(0, +)))
        }
        assetsWithoutQuote.append(contentsOf: brokerCash.filter {
            $0.valuePLNCents(in: document, asOf: asOf) == nil
        }.map { "Saldo \($0.account.title) · \($0.platform) · \($0.currency.rawValue)" })
        var insuranceWithoutGuarantee: [String] = []
        let guaranteedInsurance = document.allInsurancePolicies.compactMap { policy -> Int? in
            guard policy.effectiveType == .investment else { return nil }
            guard let investment = policy.investment else {
                insuranceWithoutGuarantee.append(policy.policyNumber)
                return nil
            }
            guard let amount = investment.snapshot(on: asOf)?.guaranteedSurrenderCents,
                  amount > 0 else {
                insuranceWithoutGuarantee.append(policy.policyNumber)
                return nil
            }
            return amount
        }
        if !guaranteedInsurance.isEmpty {
            assets.append(OverviewAsset(id: "insurance", name: "Ubezpieczenia",
                                        valueCents: guaranteedInsurance.reduce(0, +)))
        }
        let currentProperties = document.allRealEstateProperties.compactMap { property -> Int? in
            property.latestValuation(on: asOf)?.amountCents
        }
        if !currentProperties.isEmpty {
            assets.append(OverviewAsset(id: "real-estate", name: "Nieruchomości",
                                        valueCents: currentProperties.reduce(0, +)))
        }
        let currentMovables = document.allMovableAssets.compactMap { $0.latestValuation(on: asOf)?.amountCents }
        if !currentMovables.isEmpty {
            assets.append(OverviewAsset(id: "movables", name: "Majątek ruchomy",
                                        valueCents: currentMovables.reduce(0, +)))
        }
        let savingsHeld = document.allSavingsAccounts.filter { $0.balanceCents > 0 }
        let savings = savingsHeld.compactMap { $0.valuePLNCents(in: document) }.reduce(0, +)
        if savings > 0 {
            assets.append(OverviewAsset(id: "savings", name: "Konta oszczędnościowe", valueCents: savings))
        }
        assetsWithoutQuote.append(contentsOf: savingsHeld.filter { $0.valuePLNCents(in: document) == nil }
            .map { "Konto \($0.effectiveCurrency.rawValue) · \($0.name)" })
        let deposits = document.allTermDeposits.reduce(0) { $0 + $1.valueCents(on: asOf) }
        if deposits > 0 {
            assets.append(OverviewAsset(id: "deposits", name: "Lokaty", valueCents: deposits))
        }
        let bondsHeld = document.allBondPositions.filter { $0.currentValueCents > 0 }
        let bonds = bondsHeld.compactMap { $0.valuePLNCents(in: document) }.reduce(0, +)
        if bonds > 0 {
            assets.append(OverviewAsset(id: "bonds", name: "Obligacje", valueCents: bonds))
        }
        assetsWithoutQuote.append(contentsOf: bondsHeld.filter { $0.valuePLNCents(in: document) == nil }
            .map { "Obligacja \($0.effectiveCurrency.rawValue) · \($0.name)" })
        staleBonds = document.allBondPositions.filter { $0.currentValueCents > 0 && $0.isStale(asOf: asOf) }.map(\.name)
        propertiesWithoutValuation = document.allRealEstateProperties.filter {
            $0.latestValuation(on: asOf) == nil
        }.map(\.address)
        movablesWithoutValuation = document.allMovableAssets.filter {
            $0.latestValuation(on: asOf) == nil
        }.map(\.name)
        self.assets = assets + companyHoldings.compactMap { holding in
            guard let value = holding.familyValueCents else { return nil }
            return OverviewAsset(id: "company-shares:\(holding.id)", name: "Udziały · \(holding.name)",
                                 valueCents: value, detail: holding.valuation?.description)
        }
        self.assetsWithoutQuote = assetsWithoutQuote
        self.insuranceWithoutGuarantee = insuranceWithoutGuarantee
        liabilities = document.allLoans.map { loan in
            let balance = loan.balanceAnalysis()
            return OverviewLiability(id: loan.id, name: loan.name,
                                     startingCents: max(loan.originalPrincipal, balance.lastKnownBalance),
                                     balanceCents: balance.lastKnownBalance,
                                     asOfDate: balance.asOfDate,
                                     hasUnresolvedPayments: !balance.isCurrent)
        } + document.allHouseholdLiabilities.map { liability in
            OverviewLiability(id: "liability:\(liability.id)", name: liability.name,
                startingCents: liability.openingBalanceCents,
                balanceCents: liability.balanceCents, asOfDate: "planu spłat",
                hasUnresolvedPayments: false)
        }
    }

    var assetTotalCents: Int { assets.reduce(0) { $0 + $1.valueCents } }
    var outstandingLiabilities: [OverviewLiability] { liabilities.filter { $0.balanceCents > 0 } }
    var liabilityTotalCents: Int { liabilities.reduce(0) { $0 + $1.balanceCents } }
    var liabilityStartingTotalCents: Int { liabilities.reduce(0) { $0 + $1.startingCents } }
    var liabilityPaidTotalCents: Int { liabilities.reduce(0) { $0 + $1.paidCents } }
    var liabilityPaidFraction: Double {
        liabilityStartingTotalCents > 0
            ? Double(liabilityPaidTotalCents) / Double(liabilityStartingTotalCents) : 0
    }
}

struct CompanyAssetEstimate {
    let assetsCents: Int
    let liabilitiesCents: Int
    let missing: [String]
    let hasRecordedBalances: Bool

    init(document: BudgetDocument, asOf: Date = Date()) {
        let snapshot = OverviewFinanceSnapshot(document: document, asOf: asOf)
        assetsCents = snapshot.assetTotalCents
        liabilitiesCents = snapshot.liabilityTotalCents
        missing = snapshot.assetsWithoutQuote + snapshot.insuranceWithoutGuarantee
            + snapshot.propertiesWithoutValuation + snapshot.movablesWithoutValuation
            + snapshot.staleBonds + snapshot.liabilities.filter(\.hasUnresolvedPayments).map(\.name)
        hasRecordedBalances = !snapshot.assets.isEmpty || !snapshot.liabilities.isEmpty
    }

    var netAssetsCents: Int { assetsCents - liabilitiesCents }
    var canUse: Bool { hasRecordedBalances && missing.isEmpty && netAssetsCents >= 0 }
}

struct OverviewFinanceView: View {
    let document: BudgetDocument
    let companyHoldings: [FamilyCompanyHolding]
    let showInvestments: () -> Void
    let showCash: () -> Void
    let showSavings: () -> Void
    let showInsurance: () -> Void
    let showLoans: () -> Void
    let showLiabilities: () -> Void
    let showRealEstate: () -> Void
    let showMovables: () -> Void
    let showNetWorth: () -> Void

    private var snapshot: OverviewFinanceSnapshot {
        OverviewFinanceSnapshot(document: document, companyHoldings: companyHoldings)
    }
    private var family: FamilyBalanceSnapshot {
        FamilyBalanceSnapshot(document: document, companyHoldings: companyHoldings)
    }
    private let colors: [Color] = [.yellow, .gray, .blue, .green, .purple, .orange]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Majątek i zobowiązania").font(.title2.bold())
                    Text("Stan wycenionych aktywów i zapisanych zobowiązań · niezależnie od wybranego miesiąca")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Wartość netto", action: showNetWorth)
            }
            HStack(spacing: 14) {
                summary("Wartość netto rodziny", Money.format(family.netTotalCents),
                        symbol: "scalemass.fill", color: family.netTotalCents < 0 ? .red : .blue)
                summary("Wycenione aktywa", snapshot.assets.isEmpty ? "Brak wyceny" : Money.format(snapshot.assetTotalCents),
                        symbol: "chart.pie.fill", color: .green)
                summary("Zobowiązania", snapshot.liabilities.isEmpty ? "Brak zobowiązań" : Money.format(snapshot.liabilityTotalCents),
                        symbol: "building.columns.fill", color: .orange)
            }
            assetPanel
            liabilityPanel
            Text("Zakres: aktywa obejmują złoto, srebro, kryptowaluty, akcje i gotówkę z zapisanym kursem, potwierdzony gwarantowany wykup polis oraz ostatnie zapisane wyceny nieruchomości i majątku ruchomego. Suma obejmuje wycenione udziały rodziny w spółkach w kontekście prywatnym. Niegwarantowany zysk i świadczenie na wypadek śmierci są poza sumą. Salda kredytów, planów spłaty i wyceny nieruchomości oraz majątku ruchomego mogą pochodzić z różnych dat.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func summary(_ title: String, _ amount: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 5) {
                Text(amount).font(.title2.bold()).minimumScaleFactor(0.7).lineLimit(1)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private var assetPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Podział aktywów").font(.title3.bold())
                Spacer()
                Button("Inwestycje", action: showInvestments)
                Button("Gotówka", action: showCash)
                Button("Oszczędności", action: showSavings)
                Button("Ubezpieczenia", action: showInsurance)
                Button("Nieruchomości", action: showRealEstate)
                Button("Majątek ruchomy", action: showMovables)
            }
            if snapshot.assets.isEmpty {
                Text("Brak wycenionych aktywów. Dodaj kursy inwestycji lub wycenę nieruchomości albo majątku ruchomego.")
                    .foregroundStyle(.secondary)
            } else {
                GeometryReader { proxy in
                    HStack(spacing: 2) {
                        ForEach(Array(snapshot.assets.enumerated()), id: \.element.id) { index, asset in
                            let share = Double(asset.valueCents) / Double(max(snapshot.assetTotalCents, 1))
                            Rectangle().fill(colors[index % colors.count])
                                .frame(width: max(0, (proxy.size.width - CGFloat(snapshot.assets.count - 1) * 2) * share))
                                .accessibilityLabel("\(asset.name): \(Money.format(asset.valueCents)), \(percent(share))")
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 18)
                ForEach(Array(snapshot.assets.enumerated()), id: \.element.id) { index, asset in
                    let share = Double(asset.valueCents) / Double(max(snapshot.assetTotalCents, 1))
                    HStack {
                        Circle().fill(colors[index % colors.count]).frame(width: 10, height: 10)
                        VStack(alignment: .leading) {
                            Text(asset.name)
                            if let detail = asset.detail {
                                Text(detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(percent(share)).foregroundStyle(.secondary)
                        Text(Money.format(asset.valueCents)).monospacedDigit()
                            .frame(minWidth: 130, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            ForEach(companyHoldings.filter { $0.familyValueCents == nil }) { holding in
                HStack {
                    Text("Udziały · \(holding.name)")
                    Spacer()
                    Text(holding.unavailableValueLabel)
                }
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
            if !snapshot.assetsWithoutQuote.isEmpty {
                Label("Wymagają wyceny lub uzgodnienia: \(snapshot.assetsWithoutQuote.joined(separator: ", ")). Sprawdź kurs oraz dane rachunku.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !snapshot.insuranceWithoutGuarantee.isEmpty {
                Label("Bez potwierdzonej kwoty wykupu: \(snapshot.insuranceWithoutGuarantee.joined(separator: ", ")). Uzupełnij warunki gwarancji w Ubezpieczeniach.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !snapshot.staleBonds.isEmpty {
                Label("Nieaktualna wartość obligacji: \(snapshot.staleBonds.joined(separator: ", ")). Zaktualizuj ją w Oszczędnościach.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !snapshot.propertiesWithoutValuation.isEmpty {
                Label("Bez zapisanej wyceny: \(snapshot.propertiesWithoutValuation.joined(separator: ", ")). Dodaj wycenę w Nieruchomościach.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !snapshot.movablesWithoutValuation.isEmpty {
                Label("Bez zapisanej wyceny: \(snapshot.movablesWithoutValuation.joined(separator: ", ")). Dodaj wycenę w Majątku ruchomym.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .overviewPanel()
    }

    private var liabilityPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Pasywa").font(.title3.bold())
                Spacer()
                Button("Kredyty", action: showLoans)
                Button("Zobowiązania", action: showLiabilities)
            }
            if snapshot.liabilities.isEmpty {
                Text("Brak zapisanych zobowiązań.").foregroundStyle(.secondary)
            } else {
                if snapshot.liabilityStartingTotalCents > 0 {
                    HStack {
                        Text("Spłata całego zadłużenia").font(.headline)
                        Spacer()
                        Text(percent(snapshot.liabilityPaidFraction)).font(.headline).monospacedDigit()
                    }
                    GeometryReader { proxy in
                        Capsule().fill(.orange.opacity(0.35))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.green)
                                    .frame(width: proxy.size.width * CGFloat(snapshot.liabilityPaidFraction))
                            }
                    }
                    .frame(height: 16)
                    .accessibilityLabel("Spłacono \(Money.format(snapshot.liabilityPaidTotalCents)) z \(Money.format(snapshot.liabilityStartingTotalCents)); pozostało \(Money.format(snapshot.liabilityTotalCents))")
                    HStack {
                        Label("Spłacono \(Money.format(snapshot.liabilityPaidTotalCents))", systemImage: "circle.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Label("Pozostało \(Money.format(snapshot.liabilityTotalCents))", systemImage: "circle.fill")
                            .foregroundStyle(.orange)
                    }.font(.subheadline)
                    Text("Łączna podstawa spłaty: \(Money.format(snapshot.liabilityStartingTotalCents)). Postęp dotyczy zmniejszenia długu, bez odsetek.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if snapshot.liabilities.contains(where: \.hasUnresolvedPayments) {
                    Label("Część późniejszych spłat kredytów nie ma danych o kapitale. Postęp jest liczony według ostatnich znanych sald.",
                          systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .overviewPanel()
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(1)).locale(Locale(identifier: "pl_PL")))
    }
}

private extension View {
    func overviewPanel() -> some View {
        self.padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }
}
