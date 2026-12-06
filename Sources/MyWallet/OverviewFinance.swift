import SwiftUI

struct OverviewAsset: Identifiable, Equatable {
    let id: String
    let name: String
    let valueCents: Int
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

    init(document: BudgetDocument, asOf: Date = Date()) {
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
        if !valuedCash.isEmpty {
            assets.append(OverviewAsset(id: "cash", name: "Gotówka",
                valueCents: valuedCash.reduce(0, +)))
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
        propertiesWithoutValuation = document.allRealEstateProperties.filter {
            $0.latestValuation(on: asOf) == nil
        }.map(\.address)
        self.assets = assets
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

struct OverviewFinanceView: View {
    @State private var showsLiabilityDetails = false
    let document: BudgetDocument
    let showInvestments: () -> Void
    let showCash: () -> Void
    let showInsurance: () -> Void
    let showLoans: () -> Void
    let showLiabilities: () -> Void
    let showRealEstate: () -> Void
    let showNetWorth: () -> Void

    private var snapshot: OverviewFinanceSnapshot { OverviewFinanceSnapshot(document: document) }
    private var family: FamilyBalanceSnapshot { FamilyBalanceSnapshot(document: document) }
    private let colors: [Color] = [.yellow, .gray, .blue, .green, .purple, .orange]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Majątek i zobowiązania").font(.title2.bold())
                Text("Stan wycenionych aktywów i zapisanych zobowiązań · niezależnie od wybranego miesiąca")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                summary("Wycenione aktywa", snapshot.assets.isEmpty ? "Brak wyceny" : Money.format(snapshot.assetTotalCents),
                        symbol: "chart.pie.fill", color: .green)
                summary("Zobowiązania", snapshot.liabilities.isEmpty ? "Brak zobowiązań" : Money.format(snapshot.liabilityTotalCents),
                        symbol: "building.columns.fill", color: .orange)
            }
            assetPanel
            liabilityPanel
            familyPanel
            Text("Zakres: aktywa obejmują złoto, srebro, kryptowaluty, akcje i gotówkę z zapisanym kursem, potwierdzony gwarantowany wykup polis oraz ostatnie zapisane wyceny nieruchomości. Niegwarantowany zysk i świadczenie na wypadek śmierci są poza sumą. Salda kredytów, planów spłaty i wyceny nieruchomości mogą pochodzić z różnych dat.")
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
                Button("Ubezpieczenia", action: showInsurance)
                Button("Nieruchomości", action: showRealEstate)
            }
            if snapshot.assets.isEmpty {
                Text("Brak wycenionych aktywów. Dodaj kursy inwestycji lub wycenę nieruchomości.")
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
                        Text(asset.name)
                        Spacer()
                        Text(percent(share)).foregroundStyle(.secondary)
                        Text(Money.format(asset.valueCents)).monospacedDigit()
                            .frame(minWidth: 130, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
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
            if !snapshot.propertiesWithoutValuation.isEmpty {
                Label("Bez zapisanej wyceny: \(snapshot.propertiesWithoutValuation.joined(separator: ", ")). Dodaj wycenę w Nieruchomościach.",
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
                let sortedLiabilities = snapshot.outstandingLiabilities.sorted { $0.balanceCents > $1.balanceCents }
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
                if !document.allHouseholdLiabilities.isEmpty {
                    liabilityCategoryPanel
                }
                if !sortedLiabilities.isEmpty {
                    DisclosureGroup(isExpanded: $showsLiabilityDetails) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(sortedLiabilities) { liability in
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                                        Text(liability.name).font(.subheadline.weight(.medium))
                                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                            .help(liability.name)
                                        Text(percent(liability.paidFraction))
                                            .foregroundStyle(.secondary).monospacedDigit()
                                        Text("Pozostało \(Money.format(liability.balanceCents))")
                                            .font(.subheadline).monospacedDigit().fixedSize()
                                    }
                                    if liability.startingCents > 0 {
                                        GeometryReader { proxy in
                                            Capsule().fill(.orange.opacity(0.22))
                                                .overlay(alignment: .leading) {
                                                    Capsule().fill(.green)
                                                        .frame(width: proxy.size.width * CGFloat(liability.paidFraction))
                                                }
                                        }
                                        .frame(height: 6)
                                    }
                                    HStack(spacing: 8) {
                                        Text("Spłacono \(Money.format(liability.paidCents)) z \(Money.format(liability.startingCents))")
                                        Spacer(minLength: 8)
                                        Text("Saldo z \(liability.asOfDate)\(liability.hasUnresolvedPayments ? " · niepełne dane o spłatach" : "")")
                                    }
                                    .font(.caption2).foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 9)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(liability.name): spłacono \(Money.format(liability.paidCents)) z \(Money.format(liability.startingCents)), \(percent(liability.paidFraction)); pozostało \(Money.format(liability.balanceCents)); saldo z \(liability.asOfDate)\(liability.hasUnresolvedPayments ? ", późniejsze spłaty bez pełnych danych" : "")")
                                if liability.id != sortedLiabilities.last?.id {
                                    Divider()
                                }
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        HStack {
                            Text("Postęp poszczególnych długów").font(.subheadline.bold())
                            Spacer()
                            Text("Liczba: \(sortedLiabilities.count)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .overviewPanel()
    }

    private var liabilityCategoryPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Kategorie zobowiązań").font(.headline)
            Text("Postęp liczy zmniejszenie długu po opłaceniu rat. Kredyty są uwzględnione w sumie powyżej, ale nie w tych kategoriach.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(document.liabilityCategoryProgress) { category in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(category.title).font(.subheadline.bold())
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            .help(category.title)
                        Text(percent(category.debtProgress)).monospacedDigit().fixedSize()
                        Text("Pozostało \(Money.format(category.balanceCents))")
                            .monospacedDigit().fixedSize()
                    }
                    Text("Spłacono \(Money.format(category.paidReductionCents)) z \(Money.format(category.openingBalanceCents)) długu")
                        .font(.caption).foregroundStyle(.secondary)
                    ProgressView(value: category.debtProgress)
                        .tint(.green)
                        .accessibilityLabel("\(category.title): spłacono \(percent(category.debtProgress)) długu; pozostało \(Money.format(category.balanceCents))")
                    if !category.outstandingLiabilities.isEmpty {
                        DisclosureGroup("Zobowiązania w kategorii (\(category.outstandingLiabilities.count))") {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(category.outstandingLiabilities) { liability in
                                    HStack {
                                        Text(liability.name)
                                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                            .help(liability.name)
                                        Text(percent(liability.debtProgress)).monospacedDigit().fixedSize()
                                        Text("Pozostało \(Money.format(liability.balanceCents))")
                                            .monospacedDigit().fixedSize()
                                    }
                                    .font(.caption)
                                }
                            }
                            .padding(.top, 8)
                        }
                        .font(.caption)
                    }
                }
                .padding(14)
                .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(1)).locale(Locale(identifier: "pl_PL")))
    }

    private var familyPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Wartość netto rodziny").font(.title3.bold())
                Spacer()
                Button("Szczegóły", action: showNetWorth)
            }
            Text("Łącznie: \(Money.format(family.netTotalCents))")
                .font(.title3.bold())
            if family.members.isEmpty {
                Text("Dodaj osoby w Ustawieniach, a następnie przypisz im aktywa i zobowiązania.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(family.members) { member in
                    HStack {
                        Text(member.name).fontWeight(.medium)
                        Spacer()
                        Text("Aktywa \(Money.format(member.assetsCents))")
                        Text("Długi \(Money.format(member.liabilitiesCents))")
                        Text("Netto \(Money.format(member.netCents))").bold()
                            .frame(minWidth: 140, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if family.unassignedAssetsCents > 0 || family.unassignedLiabilitiesCents > 0 {
                Divider()
                HStack {
                    Text("Nieprzypisane")
                    Spacer()
                    Text("Aktywa \(Money.format(family.unassignedAssetsCents))")
                    Text("Długi \(Money.format(family.unassignedLiabilitiesCents))")
                    Text("Netto \(Money.format(family.unassignedAssetsCents - family.unassignedLiabilitiesCents))")
                        .bold().frame(minWidth: 140, alignment: .trailing)
                }
            }
            Text("Wartości netto obejmują tylko wycenione aktywa i ostatnie znane salda kredytów. Brak kursu lub gwarantowanego wykupu wyklucza składnik z sumy.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .overviewPanel()
    }
}

private extension View {
    func overviewPanel() -> some View {
        self.padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }
}
