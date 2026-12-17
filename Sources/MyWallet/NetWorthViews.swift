import SwiftUI

struct NetWorthWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var selectedMemberID = ""

    private var companyHoldings: [FamilyCompanyHolding] { store.familyCompanyHoldings }
    private var family: FamilyBalanceSnapshot {
        FamilyBalanceSnapshot(document: store.document, companyHoldings: companyHoldings)
    }
    private var finance: OverviewFinanceSnapshot { OverviewFinanceSnapshot(document: store.document) }
    private var selectedMember: FamilyMemberBalance? {
        family.members.first(where: { $0.id == selectedMemberID }) ?? family.members.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Wartość netto").font(.largeTitle.bold())
                Text("Bieżące wyceny aktywów minus ostatnie znane zobowiązania · niezależnie od miesiąca budżetowego")
                    .foregroundStyle(.secondary)
            }
            familySummary
            personSummary
            reconciliation
            if !companyHoldings.isEmpty { companyHoldingsPanel }
            coverage
        }
    }

    private var familySummary: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Cała rodzina").font(.title2.bold())
            Text(Money.format(family.netTotalCents))
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .foregroundStyle(family.netTotalCents < 0 ? .red : .primary)
                .monospacedDigit()
                .accessibilityLabel("Wartość netto całej rodziny: \(Money.format(family.netTotalCents))")
            HStack(spacing: 14) {
                metric("Aktywa", family.assetTotalCents, color: .green)
                metric("Zobowiązania", family.liabilityTotalCents, color: .orange)
            }
        }
        .netWorthPanel()
    }

    private var personSummary: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Osoba").font(.title2.bold())
            if let selectedMember {
                Picker("Członek rodziny", selection: Binding(
                    get: { selectedMember.id },
                    set: { selectedMemberID = $0 }
                )) {
                    ForEach(family.members) { member in
                        Text(member.name).tag(member.id)
                    }
                }
                .frame(maxWidth: 350)
                Text(Money.format(selectedMember.netCents))
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(selectedMember.netCents < 0 ? .red : .primary)
                    .monospacedDigit()
                    .accessibilityLabel("Wartość netto: \(selectedMember.name), \(Money.format(selectedMember.netCents))")
                HStack(spacing: 14) {
                    metric("Aktywa osoby", selectedMember.assetsCents, color: .green)
                    metric("Zobowiązania osoby", selectedMember.liabilitiesCents, color: .orange)
                }
            } else {
                Text("Dodaj członków rodziny w Ustawieniach i przypisz im udziały w aktywach oraz zobowiązaniach.")
                    .foregroundStyle(.secondary)
            }
        }
        .netWorthPanel()
    }

    private var reconciliation: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Podział wartości netto").font(.title2.bold())
            HStack {
                Text("Osoba / grupa").frame(maxWidth: .infinity, alignment: .leading)
                Text("Aktywa").frame(width: 125, alignment: .trailing)
                Text("Zobowiązania").frame(width: 125, alignment: .trailing)
                Text("Netto").frame(width: 125, alignment: .trailing)
            }
            .font(.caption.bold()).foregroundStyle(.secondary)
            ForEach(family.members) { member in
                balanceRow(member.name, assets: member.assetsCents,
                           liabilities: member.liabilitiesCents, net: member.netCents)
            }
            balanceRow("Nieprzypisane", assets: family.unassignedAssetsCents,
                       liabilities: family.unassignedLiabilitiesCents, net: family.unassignedNetCents)
            Divider()
            balanceRow("Rodzina razem", assets: family.assetTotalCents,
                       liabilities: family.liabilityTotalCents, net: family.netTotalCents)
                .fontWeight(.bold)
            Text("Kwoty nieprzypisane są częścią wyniku rodziny. Przypisania zmienisz w Ustawieniach.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .netWorthPanel()
    }

    private var companyHoldingsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Udziały w spółkach").font(.title2.bold())
            ForEach(companyHoldings) { holding in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(holding.name)
                        Spacer()
                        Text(holding.familyValueCents.map(Money.format) ?? holding.unavailableValueLabel)
                    }
                    .font(.headline)
                    .accessibilityElement(children: .combine)
                    if let valuation = holding.valuation {
                        Text(valuation.description).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(store.personalFamilyMembers) { member in
                        if let share = holding.shares.first(where: { $0.memberID == member.id }) {
                            HStack {
                                Text("\(member.name) · \(OwnershipPercentage.format(share.basisPoints))%")
                                Spacer()
                                if let amount = holding.amountsByMember[member.id] { Text(Money.format(amount)) }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
        .netWorthPanel()
    }

    private var coverage: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Zakres obliczeń").font(.headline)
            Text("Uwzględniamy ostatnie zapisane wyceny nieruchomości i majątku ruchomego, złoto, srebro, kryptowaluty, akcje i gotówkę z kursem, gwarantowany wykup polis inwestycyjnych, salda kredytów i pozostałych zobowiązań. Wyceny i salda mogą pochodzić z różnych dat.")
                .foregroundStyle(.secondary)
            if store.activeContextID == FinanceContext.personalID {
                Text("Wynik rodziny obejmuje także wycenione udziały jej członków w spółkach.")
                    .foregroundStyle(.secondary)
            }
            let missing = finance.assetsWithoutQuote + finance.insuranceWithoutGuarantee
                + finance.propertiesWithoutValuation + finance.movablesWithoutValuation
            if !missing.isEmpty {
                Label("Bez wyceny w wyniku: \(missing.joined(separator: ", ")).",
                      systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .netWorthPanel()
    }

    private func metric(_ title: String, _ cents: Int, color: Color) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(Money.format(cents)).font(.title3.bold()).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
    }

    private func balanceRow(_ name: String, assets: Int, liabilities: Int, net: Int) -> some View {
        HStack {
            Text(name).frame(maxWidth: .infinity, alignment: .leading)
            Text(Money.format(assets)).frame(width: 125, alignment: .trailing)
            Text(Money.format(liabilities)).frame(width: 125, alignment: .trailing)
            Text(Money.format(net)).frame(width: 125, alignment: .trailing)
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): aktywa \(Money.format(assets)), zobowiązania \(Money.format(liabilities)), wartość netto \(Money.format(net))")
    }
}

private extension View {
    func netWorthPanel() -> some View {
        self.padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }
}
