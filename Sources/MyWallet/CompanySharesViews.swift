import SwiftUI

struct CompanyShareFields: View {
    let members: [FamilyMember]
    @Binding var percentages: [String: String]

    static func parseShares(members: [FamilyMember], percentages: [String: String]) -> [OwnershipShare]? {
        var shares: [OwnershipShare] = []
        for member in members {
            guard let amount = OwnershipPercentage.parse(percentages[member.id] ?? "") else { return nil }
            if amount > 0 { shares.append(OwnershipShare(memberID: member.id, basisPoints: amount)) }
        }
        return shares
    }

    static func validShares(members: [FamilyMember], percentages: [String: String]) -> [OwnershipShare]? {
        guard let shares = parseShares(members: members, percentages: percentages),
              shares.reduce(0, { $0 + $1.basisPoints }) <= 10_000 else { return nil }
        return shares
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Udziały rodziny").font(.headline)
            if members.isEmpty {
                Text("Dodaj osoby w Ustawieniach kontekstu prywatnego, aby przypisać im udziały.")
                    .foregroundStyle(.secondary)
            } else {
                if members.count > 6 {
                    ScrollView { rows }
                        .frame(height: 208)
                } else {
                    rows
                }
                if let shares = Self.parseShares(members: members, percentages: percentages) {
                    let total = shares.reduce(0) { $0 + $1.basisPoints }
                    if total <= 10_000 {
                        Text("Razem rodzina: \(OwnershipPercentage.format(total))% · Pozostałe: \(OwnershipPercentage.format(10_000 - total))%")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Suma udziałów nie może przekraczać 100%.").foregroundStyle(.red)
                    }
                } else {
                    Text("Podaj procent od 0 do 100 z maksymalnie dwoma miejscami po przecinku.")
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 8) {
            ForEach(members) { member in
                HStack {
                    Text(member.name)
                    Spacer()
                    TextField("0,00", text: Binding(
                        get: { percentages[member.id] ?? "" },
                        set: { percentages[member.id] = $0 }
                    ))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Udział procentowy: \(member.name)")
                        .frame(width: 80)
                        .multilineTextAlignment(.trailing)
                    Text("%").accessibilityHidden(true)
                }
            }
        }
    }
}

struct CompanySharesSheet: View {
    @EnvironmentObject private var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    let company: FinanceContext

    @State private var percentages: [String: String]
    @State private var hasValuation: Bool
    @State private var amount: String
    @State private var valuationDate: Date
    @State private var method: CompanyValuationMethod
    @State private var isSaving = false
    @State private var saveFailed = false

    init(company: FinanceContext) {
        self.company = company
        _percentages = State(initialValue: Dictionary(uniqueKeysWithValues: (company.companyShares ?? []).map {
            ($0.memberID, OwnershipPercentage.format($0.basisPoints))
        }))
        let valuation = company.companyValuation
        _hasValuation = State(initialValue: valuation != nil)
        _amount = State(initialValue: valuation.map { Self.amountText($0.amountCents) } ?? "")
        _valuationDate = State(initialValue: valuation.flatMap { SavingsDates.date($0.day) } ?? SavingsDates.today())
        _method = State(initialValue: valuation?.method ?? .assetBased)
    }

    private var valuation: CompanyValuation? {
        guard hasValuation, let cents = Money.parse(amount) else { return nil }
        return CompanyValuation(amountCents: cents, day: SavingsDates.text(valuationDate), method: method)
    }

    var body: some View {
        let members = store.personalFamilyMembers
        let shares = CompanyShareFields.validShares(members: members, percentages: percentages)
        VStack(alignment: .leading, spacing: 16) {
            Text(company.name).font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    CompanyShareFields(members: members, percentages: $percentages)
                    Divider()
                    Text("Wartość 100% udziałów").font(.headline)
                    Toggle("Uwzględnij wycenę", isOn: $hasValuation)
                    if hasValuation {
                        LabeledContent("Kwota w PLN") {
                            TextField("Kwota w PLN", text: $amount, prompt: Text("0,00"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 160)
                        }
                        DatePicker("Data wyceny", selection: $valuationDate,
                                   in: ...SavingsDates.today(), displayedComponents: .date)
                            .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
                        Picker("Metoda wyceny", selection: $method) {
                            ForEach(CompanyValuationMethod.allCases, id: \.self) { method in
                                Text(method.title).tag(method)
                            }
                        }
                        if !amount.isEmpty && valuation == nil {
                            Text("Wpisz kwotę w PLN z dokładnością do grosza.").foregroundStyle(.red)
                        }
                    }
                    if let document = store.document(in: company.id) {
                        CompanyAssetEstimateView(estimate: CompanyAssetEstimate(document: document)) { cents in
                            hasValuation = true
                            amount = Self.amountText(cents)
                            valuationDate = SavingsDates.today()
                            method = .assetBased
                        }
                    }
                }
                .padding(.trailing, 10)
            }
            .frame(idealHeight: 395, maxHeight: 530)
            if saveFailed {
                Text(store.errorMessage ?? "Nie udało się zapisać udziałów i wyceny.").foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Zapisz") {
                    guard let shares else { return }
                    let proposedValuation = valuation
                    guard !hasValuation || proposedValuation != nil else { return }
                    isSaving = true
                    Task {
                        let saved = store.setCompanyOwnership(shares, valuation: proposedValuation, contextID: company.id)
                        await store.waitForRemoteSaves()
                        isSaving = false
                        if saved && !store.hasPendingSave { dismiss() } else { saveFailed = true }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(shares == nil || (hasValuation && valuation == nil) || !store.canChangeContexts)
            }
        }
        .disabled(isSaving)
        .padding(24)
        .frame(width: 480)
        .onChange(of: percentages) { saveFailed = false }
        .onChange(of: valuation) { saveFailed = false }
    }

    private static func amountText(_ cents: Int) -> String {
        NSDecimalNumber(decimal: Decimal(cents) / 100).stringValue.replacingOccurrences(of: ".", with: ",")
    }
}

private struct CompanyAssetEstimateView: View {
    let estimate: CompanyAssetEstimate
    let onUse: (Int) -> Void
    @State private var confirming = false

    var body: some View {
        DisclosureGroup("Podpowiedź majątkowa") {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Wycenione aktywa", value: Money.format(estimate.assetsCents))
                LabeledContent("Zapisane zobowiązania", value: Money.format(estimate.liabilitiesCents))
                LabeledContent("Różnica", value: Money.format(estimate.netAssetsCents))
                    .fontWeight(.semibold)
                if !estimate.missing.isEmpty {
                    Text("Wymagają uzupełnienia: \(estimate.missing.joined(separator: ", ")).")
                        .foregroundStyle(.secondary)
                } else if !estimate.hasRecordedBalances {
                    Text("Dodaj dane o majątku spółki lub wpisz wycenę ręcznie.")
                        .foregroundStyle(.secondary)
                } else if estimate.netAssetsCents < 0 {
                    Text("Różnica jest ujemna. Wpisz własną wycenę udziałów.")
                        .foregroundStyle(.secondary)
                } else {
                    Button("Użyj kwoty z podpowiedzi") { confirming = true }
                }
            }
            .padding(.top, 8)
        }
        .confirmationDialog("Czy dane spółki są kompletne?", isPresented: $confirming) {
            Button("Użyj kwoty") { onUse(estimate.netAssetsCents) }
            Button("Anuluj", role: .cancel) {}
        } message: {
            Text("Potwierdź, że aktualne dane obejmują istotny majątek i wszystkie zobowiązania spółki.")
        }
    }
}
