import SwiftUI

struct CoverageDraft: Identifiable {
    var id: String
    var area: ProtectionArea
    var name: String
    var sum: String
    var assetID: String
    var vehicleKind: VehicleCoverageKind

    init() {
        id = UUID().uuidString
        area = .realEstate
        name = ""
        sum = ""
        assetID = ""
        vehicleKind = .liability
    }

    init(_ coverage: InsuranceCoverage) {
        id = coverage.id
        area = coverage.area
        name = coverage.name
        sum = coverage.sumCents.map { String(format: "%.2f", Double($0) / 100).replacingOccurrences(of: ".", with: ",") } ?? ""
        assetID = coverage.assetID ?? ""
        vehicleKind = coverage.vehicleKind ?? .other
    }

    /// Nil when the typed sum is not a valid, non-negative amount.
    func coverage() -> InsuranceCoverage? {
        var cents: Int? = nil
        let sumText = sum.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sumText.isEmpty {
            guard let value = Money.parse(sumText), value >= 0 else { return nil }
            cents = value
        }
        var trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, area == .vehicles, vehicleKind != .other { trimmed = vehicleKind.title }
        let hasAsset = (area == .realEstate || area == .vehicles) && !assetID.isEmpty
        return InsuranceCoverage(id: id, area: area, name: trimmed, sumCents: cents,
                                 assetID: hasAsset ? assetID : nil,
                                 vehicleKind: area == .vehicles ? vehicleKind : nil)
    }
}

struct ProtectionPolicyFields: View {
    @EnvironmentObject private var store: BudgetStore
    @Binding var coverStart: Date
    @Binding var coverEnd: Date
    @Binding var coverages: [CoverageDraft]
    @Binding var premium: String
    @Binding var frequency: PremiumFrequency
    @Binding var firstPayment: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DatePicker("Ochrona od", selection: $coverStart, displayedComponents: .date)
            DatePicker("Ochrona do (włącznie)", selection: $coverEnd, displayedComponents: .date)
            HStack {
                Text("Zakresy").font(.headline)
                Spacer()
                Button { coverages.append(CoverageDraft()) } label: {
                    Label("Dodaj zakres", systemImage: "plus")
                }
            }
            ForEach($coverages) { $draft in
                coverageEditor($draft)
            }
            Text("Składka").font(.headline)
            LabeledContent("Kwota jednej płatności (PLN)") {
                TextField("Zostaw puste, jeśli nie dodawać do wydatków", text: $premium)
            }
            Picker("Jak często", selection: $frequency) {
                ForEach(PremiumFrequency.allCases) { Text($0.title).tag($0) }
            }
            LabeledContent("Pierwsza płatność (RRRR-MM)") {
                TextField("np. 2026-03", text: $firstPayment)
            }
            Text("Składka pojawi się w wydatkach w całości w miesiącu płatności. Liczba płatności wynika z długości okresu ochrony. Jeśli masz już tę składkę wpisaną ręcznie w wydatkach, usuń tamtą pozycję, bo policzy się dwa razy. Zmiana kwoty przelicza też przeszłe płatności tej polisy; cenę na kolejny okres wpisz przez „Odnów”.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
    }

    private func coverageEditor(_ draft: Binding<CoverageDraft>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Obszar", selection: draft.area) {
                    ForEach(ProtectionArea.allCases) { Text($0.title).tag($0) }
                }
                Button(role: .destructive) {
                    let id = draft.wrappedValue.id
                    coverages.removeAll { $0.id == id }
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Usuń zakres \(draft.wrappedValue.name)")
            }
            switch draft.wrappedValue.area {
            case .realEstate:
                assetPicker("Nieruchomość", draft,
                            options: store.document.allRealEstateProperties.map { ($0.id, $0.address) })
            case .vehicles:
                assetPicker("Pojazd", draft, options: store.document.allMovableAssets
                    .filter { $0.category == .car }.map { ($0.id, $0.name) })
                Picker("Rodzaj", selection: draft.vehicleKind) {
                    ForEach(VehicleCoverageKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            default:
                EmptyView()
            }
            LabeledContent("Nazwa") {
                TextField(placeholder(for: draft.wrappedValue), text: draft.name)
            }
            LabeledContent("Suma ubezpieczenia (PLN, opcjonalnie)") {
                TextField("0,00", text: draft.sum)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func assetPicker(_ title: String, _ draft: Binding<CoverageDraft>,
                             options: [(id: String, name: String)]) -> some View {
        Picker(title, selection: draft.assetID) {
            Text("Nie przypisano").tag("")
            ForEach(options, id: \.id) { Text($0.name).tag($0.id) }
            // Keeps the selection representable after the asset was deleted.
            if !draft.wrappedValue.assetID.isEmpty, !options.contains(where: { $0.id == draft.wrappedValue.assetID }) {
                Text("Usunięta pozycja").tag(draft.wrappedValue.assetID)
            }
        }
    }

    private func placeholder(for draft: CoverageDraft) -> String {
        switch draft.area {
        case .realEstate: return "Np. mury i wyposażenie"
        case .vehicles: return draft.vehicleKind == .other ? "Np. assistance" : draft.vehicleKind.title
        case .lifeHealth: return "Np. pakiet medyczny"
        case .incomeLoss: return "Np. niezdolność do pracy"
        case .civilLiability: return "Np. OC w życiu prywatnym"
        case .legal: return "Np. asysta prawna"
        }
    }
}

struct ProtectionPolicyDetails: View {
    @EnvironmentObject private var store: BudgetStore
    let policy: InsurancePolicy

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Okres ochrony").font(.caption).foregroundStyle(.secondary)
                Text("\(policy.coverStartDate ?? "—") – \(policy.coverEndDate ?? "—")").font(.title3.bold())
                if let end = policy.coverEndDate, end < ProtectionDay.today() {
                    Text("Ochrona wygasła").foregroundStyle(.orange)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Składka (zobowiązanie w planie wydatków)").font(.caption).foregroundStyle(.secondary)
                if let amount = policy.monthlyPremiumCents, amount > 0, let first = policy.premiumStartMonth {
                    Text(Money.format(amount)).font(.title3.bold())
                    Text("\((policy.premiumFrequency ?? .monthly).title) · pierwsza płatność \(first)")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Nie podano — edytuj polisę, aby dopisywać składkę do wydatków.").foregroundStyle(.secondary)
                }
            }
            Divider()
            Text("Zakresy").font(.headline)
            ForEach(policy.coverages ?? []) { coverage in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(coverage.name)
                        Text([coverage.area.title, assetName(coverage)].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(coverage.sumCents.map(Money.format) ?? "—").monospacedDigit()
                }
            }
        }
    }

    private func assetName(_ coverage: InsuranceCoverage) -> String? {
        guard let id = coverage.assetID else { return nil }
        switch coverage.area {
        case .realEstate: return store.document.allRealEstateProperties.first { $0.id == id }?.address
        case .vehicles: return store.document.allMovableAssets.first { $0.id == id }?.name
        default: return nil
        }
    }
}
