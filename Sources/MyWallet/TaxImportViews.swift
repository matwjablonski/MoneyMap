import SwiftUI

/// Preview of a sheet import: what will be added, what already exists, and suggested date fixes.
struct TaxImportSheet: View {
    @EnvironmentObject private var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    let contextID: String
    @State private var plan: TaxImportPlan
    @State private var overwriteConflicts = false
    @State private var error: String?

    init(plan: TaxImportPlan, contextID: String) {
        self.contextID = contextID
        _plan = State(initialValue: plan)
    }

    private var taxes: [TaxObligation] {
        (store.file.context(id: contextID)?.document.allTaxes ?? []) + plan.newTaxes
    }

    private func name(of taxID: String) -> String { taxes.first { $0.id == taxID }?.name ?? "—" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Import z arkusza").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !plan.unreadAmounts.isEmpty {
                        section("Nieodczytane kwoty") {
                            Text("Tych komórek nie zaimportujemy. Popraw je w arkuszu (np. 1.234,56) i zaimportuj go ponownie albo wpisz kwoty ręcznie.")
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach(plan.unreadAmounts, id: \.self) { cell in
                                Text("Wiersz \(cell.line), \(cell.column) za \(TaxPeriod(start: cell.month, end: cell.month).title): „\(cell.text)”")
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    section("Płatności") {
                        if plan.payments.isEmpty {
                            Text("Brak płatności do zaimportowania.").foregroundStyle(.secondary)
                        }
                        ForEach(taxes.filter { tax in plan.payments.contains { $0.taxID == tax.id } }) { tax in
                            let payments = plan.payments.filter { $0.taxID == tax.id }
                            Text("\(tax.name): \(payments.count) płatności, razem \(Money.format(payments.reduce(0) { $0 + $1.amountCents }))")
                        }
                    }
                    if !plan.newTaxes.isEmpty {
                        section("Nowe podatki") {
                            ForEach($plan.newTaxes) { $tax in
                                HStack {
                                    Text("\(tax.name), od \(tax.startPeriod)")
                                    Spacer()
                                    Picker("Częstotliwość", selection: $tax.frequency) {
                                        ForEach([TaxFrequency.monthly, .quarterly, .annual]) { Text($0.title).tag($0) }
                                    }
                                    .labelsHidden().frame(width: 160)
                                    .accessibilityLabel("Częstotliwość: \(tax.name)")
                                }
                            }
                            Text("Okres każdej płatności jest odczytany z arkusza; częstotliwość dotyczy okresów dodawanych później.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !plan.conflictingPaymentIDs.isEmpty {
                        section("Płatności, które już są zapisane") {
                            Text("\(plan.conflictingPaymentIDs.count) płatności z arkusza dotyczy okresów, które już mają płatność.")
                            Toggle("Nadpisz zapisane płatności danymi z arkusza", isOn: $overwriteConflicts)
                        }
                    }
                    if !plan.corrections.isEmpty {
                        section("Podejrzane daty") {
                            Text("Te daty wyglądają na literówki. Zaznaczone poprawki zostaną zastosowane.")
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach($plan.corrections) { $correction in
                                let payment = plan.payments.first { $0.id == correction.paymentID }
                                let label = "\(payment.map { name(of: $0.taxID) } ?? "—") \(payment?.period.title ?? ""): " +
                                    "\(correction.field == .dueDate ? "termin" : "data zapłaty") " +
                                    "\(TaxFormat.day(correction.original)) → \(TaxFormat.day(correction.suggested))"
                                Toggle(label, isOn: $correction.isAccepted)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 460)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Importuj") { apply() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(plan.payments.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 640)
    }

    @ViewBuilder private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
    }

    private func apply() {
        let plan = plan, overwrite = overwriteConflicts
        guard store.changeTaxes(contextID: contextID, { $0.apply(plan, overwriteConflicts: overwrite) }) else {
            error = "Nie udało się zaimportować arkusza. Dane nie zostały zmienione."
            return
        }
        dismiss()
    }
}
