import SwiftUI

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
