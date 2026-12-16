import SwiftUI

extension ProtectionStatus {
    var color: Color {
        switch self {
        case .active: return .green
        case .partial: return .orange
        case .accepted, .none: return .secondary
        }
    }
}

struct ProtectionMapView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var selectedArea: ProtectionArea?

    var body: some View {
        let rows = ProtectionMap.rows(in: store.document, on: ProtectionDay.today())
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Mapa ochrony").font(.largeTitle.bold())
                Text("Co chronią Twoje polisy i które ryzyka świadomie bierzesz na siebie")
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    Button { selectedArea = row.area } label: { rowLabel(row) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(accessibilityLabel(row))
                        .accessibilityHint("Otwiera szczegóły obszaru")
                    if row.id != rows.last?.id { Divider() }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
            Text("Brak polisy nie musi oznaczać problemu. Jeśli dane ryzyko pokryjesz z własnego kapitału, oznacz je jako akceptowane. Kwoty to sumy z polis aktywnych dzisiaj.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: $selectedArea) { area in
            ProtectionAreaSheet(area: area)
        }
    }

    private func accessibilityLabel(_ row: ProtectionAreaRow) -> String {
        [row.area.title, row.status.title, row.amountCents.map(Money.format), row.subtitle]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func rowLabel(_ row: ProtectionAreaRow) -> some View {
        HStack(spacing: 14) {
            Image(systemName: row.area.symbol)
                .font(.title3)
                .frame(width: 44, height: 44)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.area.title).font(.headline)
                Text(row.subtitle).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            VStack(alignment: .trailing, spacing: 3) {
                Text(row.amountCents.map { Money.format($0) + (row.amountIsCasco ? " (AC)" : "") } ?? "—")
                    .font(.headline).monospacedDigit()
                Text(row.status.title).font(.callout).foregroundStyle(row.status.color)
            }
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}

private struct ProtectionAreaSheet: View {
    @EnvironmentObject private var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    let area: ProtectionArea
    /// Notes as typed, keyed by asset id ("" for the whole area), so closing the sheet can save them.
    @State private var notes: [String: String] = [:]

    private func note(for assetID: String?) -> Binding<String> {
        Binding(get: { notes[assetID ?? ""] ?? stored(for: assetID) ?? "" },
                set: { notes[assetID ?? ""] = $0 })
    }

    private func stored(for assetID: String?) -> String? {
        store.document.acceptedRisks?.first { $0.area == area && $0.assetID == assetID }?.note
    }

    private func close() {
        for (key, note) in notes {
            let assetID = key.isEmpty ? nil : key
            if stored(for: assetID) != nil { store.setAcceptedRisk(area: area, assetID: assetID, note: note) }
        }
        dismiss()
    }

    var body: some View {
        let day = ProtectionDay.today()
        let row = ProtectionMap.rows(in: store.document, on: day).first { $0.area == area }
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(area.title).font(.title2.bold())
                    policies(on: day)
                    if let row {
                        ForEach(row.assets) { asset in
                            Divider()
                            if asset.isInsured {
                                HStack {
                                    Text(asset.name).font(.headline)
                                    Spacer()
                                    Text("Ma polisę").foregroundStyle(.green)
                                }
                            } else {
                                AcceptedRiskEditor(title: "\(asset.name) — bez polisy",
                                                   toggle: "Akceptuję to ryzyko",
                                                   area: area, assetID: asset.id, stored: asset.acceptedNote,
                                                   note: note(for: asset.id))
                            }
                        }
                        Divider()
                        AcceptedRiskEditor(title: "Cały obszar", toggle: "Akceptuję ryzyko w całym obszarze",
                                           area: area, assetID: nil, stored: row.acceptedNote,
                                           note: note(for: nil))
                    }
                }
                .padding(24)
            }
            Divider()
            HStack {
                Spacer()
                Button("Gotowe") { close() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 520, height: 460)
    }

    @ViewBuilder private func policies(on day: String) -> some View {
        let active = store.document.allInsurancePolicies.filter { policy in
            policy.providesProtection(on: day) &&
            (policy.effectiveType == .protection
                ? (policy.coverages ?? []).contains { $0.area == area }
                : area == .lifeHealth)
        }
        if active.isEmpty {
            Text("Żadna aktywna polisa nie obejmuje tego obszaru. Polisę dodasz w sekcji Ubezpieczenia.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(active) { policy in
            VStack(alignment: .leading, spacing: 4) {
                Text("\(policy.insurer) · \(policy.policyNumber)").font(.headline)
                if policy.effectiveType == .protection {
                    ForEach((policy.coverages ?? []).filter { $0.area == area }) { coverage in
                        HStack {
                            Text(coverage.name)
                            Spacer()
                            if let sum = coverage.sumCents { Text(Money.format(sum)).monospacedDigit() }
                        }
                    }
                    Text("Ochrona do \(policy.coverEndDate ?? "—")").font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("Świadczenie na wypadek śmierci")
                        Spacer()
                        Text(Money.format(policy.deathBenefitCents)).monospacedDigit()
                    }
                }
            }
        }
    }
}

private struct AcceptedRiskEditor: View {
    @EnvironmentObject private var store: BudgetStore
    let title: String
    let toggle: String
    let area: ProtectionArea
    let assetID: String?
    let stored: String?
    @Binding var note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Toggle(toggle, isOn: Binding(
                get: { stored != nil },
                set: { store.setAcceptedRisk(area: area, assetID: assetID, note: $0 ? note : nil) }
            ))
            if let stored {
                HStack {
                    TextField("Notatka, np. pokryję z oszczędności", text: $note)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { store.setAcceptedRisk(area: area, assetID: assetID, note: note) }
                    Button("Zapisz notatkę") { store.setAcceptedRisk(area: area, assetID: assetID, note: note) }
                        .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines) == stored)
                }
            }
        }
    }
}
