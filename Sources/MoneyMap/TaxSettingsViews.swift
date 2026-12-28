import SwiftUI

/// The taxes one context pays: opened from Podatki and from Ustawienia → Konteksty.
struct TaxSettingsSheet: View {
    @EnvironmentObject private var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    let contextID: String
    @State private var editedTax: TaxObligationDraft?
    @State private var taxPendingDeletion: TaxObligation?

    private var context: FinanceContext? { store.file.context(id: contextID) }
    private var taxes: [TaxObligation] { context?.document.allTaxes ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Podatki · \(context?.name ?? "")").font(.title2.bold())
            Text("Każdy podatek ma własną częstotliwość i regułę terminu. Domyślne terminy wynikają z przepisów; termin w sobotę, niedzielę lub święto przechodzi na następny dzień roboczy.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if taxes.isEmpty {
                Text("Nie wskazano jeszcze żadnego podatku.").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(taxes) { tax in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tax.name).font(.headline)
                                Text(summary(tax)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Edytuj") { editedTax = TaxObligationDraft(tax: tax, isNew: false) }
                                .accessibilityLabel("Edytuj \(tax.name)")
                            Button(role: .destructive) { taxPendingDeletion = tax } label: { Image(systemName: "trash") }
                                .accessibilityLabel("Usuń \(tax.name)")
                        }
                        .padding(.vertical, 8)
                        Divider()
                    }
                }
            }
            HStack {
                Menu {
                    ForEach(TaxKind.offered(for: context?.kind ?? .personal)) { kind in
                        Button(kind.title) {
                            editedTax = TaxObligationDraft(tax: TaxObligation.make(
                                kind: kind, contextKind: context?.kind ?? .personal,
                                startPeriod: String(TaxFormat.today.prefix(7))), isNew: true)
                        }
                    }
                } label: { Label("Dodaj podatek", systemImage: "plus") }
                    .fixedSize()
                Spacer()
                Button("Gotowe") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 600)
        .sheet(item: $editedTax) { draft in
            TaxObligationEditor(draft: draft, contextID: contextID, contextKind: context?.kind ?? .personal)
        }
        .confirmationDialog("Usunąć podatek „\(taxPendingDeletion?.name ?? "")”?", isPresented: Binding(
            get: { taxPendingDeletion != nil }, set: { if !$0 { taxPendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Usuń podatek i płatności", role: .destructive) {
                if let tax = taxPendingDeletion { store.changeTaxes(contextID: contextID) { $0.removeTax(id: tax.id) } }
                taxPendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { taxPendingDeletion = nil }
        } message: {
            let count = taxPendingDeletion.map { context?.document.taxPayments(for: $0.id).count ?? 0 } ?? 0
            Text("Usunąć podatek i jego \(count) płatności? Znikną też z Wydatków. Jeśli podatek przestał obowiązywać, ustaw raczej ostatni okres.")
        }
    }

    private func summary(_ tax: TaxObligation) -> String {
        var parts = [tax.frequency.title, "od \(tax.startPeriod)"]
        if let end = tax.endPeriod { parts.append("do \(end)") }
        if tax.frequency == .installments {
            parts.append("terminy " + (tax.dueRule.installmentDates ?? []).map { "\($0.suffix(2)).\($0.prefix(2))" }
                .joined(separator: ", "))
        } else {
            let day = tax.dueRule.day == 0 ? "ostatni dzień" : "\(tax.dueRule.day). dzień"
            parts.append("termin: \(day), \(tax.dueRule.monthsAfterPeriodEnd) mies. po okresie")
        }
        return parts.joined(separator: " · ")
    }
}

struct TaxObligationDraft: Identifiable {
    var tax: TaxObligation
    var isNew: Bool
    var id: String { tax.id }
}

private struct TaxObligationEditor: View {
    @EnvironmentObject private var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    let draft: TaxObligationDraft
    let contextID: String
    let contextKind: FinanceContextKind
    @State private var tax: TaxObligation
    @State private var installments: String
    @State private var endPeriod: String
    @State private var error: String?

    init(draft: TaxObligationDraft, contextID: String, contextKind: FinanceContextKind) {
        self.draft = draft
        self.contextID = contextID
        self.contextKind = contextKind
        _tax = State(initialValue: draft.tax)
        _installments = State(initialValue: Self.installmentText(draft.tax.dueRule.installmentDates))
        _endPeriod = State(initialValue: draft.tax.endPeriod ?? "")
    }

    private static func installmentText(_ dates: [String]?) -> String {
        (dates ?? TaxObligation.propertyTaxInstallments).map { "\($0.suffix(2)).\($0.prefix(2))" }.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.isNew ? "Nowy podatek: \(tax.kind.title)" : "Edytuj \(tax.name)").font(.title2.bold())
            Form {
                TextField("Nazwa", text: $tax.name)
                Picker("Częstotliwość", selection: $tax.frequency) {
                    ForEach(TaxFrequency.allCases) { Text($0.title).tag($0) }
                }
                if tax.frequency == .installments {
                    TextField("Terminy rat (DD.MM, po przecinku)", text: $installments)
                } else {
                    Picker("Dzień terminu", selection: $tax.dueRule.day) {
                        ForEach(1...31, id: \.self) { Text("\($0).").tag($0) }
                        Text("ostatni dzień miesiąca").tag(0)
                    }
                    Stepper("Miesięcy po końcu okresu: \(tax.dueRule.monthsAfterPeriodEnd)",
                            value: $tax.dueRule.monthsAfterPeriodEnd, in: 0...12)
                }
                Toggle("Przesuń na dzień roboczy", isOn: $tax.dueRule.shiftsToBusinessDay)
                    .help("Termin w sobotę, niedzielę lub święto przechodzi na następny dzień roboczy.")
                TextField("Pierwszy okres (RRRR-MM)", text: $tax.startPeriod)
                TextField("Ostatni okres (RRRR-MM, puste = nadal obowiązuje)", text: $endPeriod)
            }
            Text("Zmiana reguły dotyczy płatności dodawanych później. Zapisane terminy się nie zmieniają.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Zapisz") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
    }

    private func save() {
        var updated = tax
        updated.name = updated.name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.startPeriod = updated.startPeriod.trimmingCharacters(in: .whitespacesAndNewlines)
        let end = endPeriod.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.endPeriod = end.isEmpty ? nil : end
        if updated.frequency == .installments {
            let dates = installments.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .map { part -> String in
                    let pieces = part.split(separator: ".")
                    return pieces.count == 2 ? String(format: "%02d-%02d", Int(pieces[1]) ?? 0, Int(pieces[0]) ?? 0) : ""
                }
            updated.dueRule.installmentDates = dates.sorted()
        } else {
            updated.dueRule.installmentDates = nil
        }
        guard updated.isValid else {
            error = "Sprawdź nazwę, okresy (RRRR-MM, ostatni nie wcześniej niż pierwszy) i terminy rat (np. 15.03, 15.05)."
            return
        }
        guard store.changeTaxes(contextID: contextID, { $0.upsertTax(updated) }) else {
            error = "Nie udało się zapisać podatku."
            return
        }
        dismiss()
    }
}
