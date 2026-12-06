import SwiftUI

struct LiabilityRepeatEditor: View {
    @Environment(\.dismiss) private var dismiss
    let liability: HouseholdLiability
    let installment: LiabilityInstallment
    let onSave: ([LiabilityInstallment]) -> Bool
    @State private var endDate: String
    @State private var interval = "1"
    @State private var unit: LiabilityRepeatUnit = .month
    @State private var saveError = false

    init(liability: HouseholdLiability, installment: LiabilityInstallment,
         onSave: @escaping ([LiabilityInstallment]) -> Bool) {
        self.liability = liability
        self.installment = installment
        self.onSave = onSave
        let latest = installment.parts.map(\.dueDate).max() ?? LoanDates.format(Date())
        let initialEnd = Calendar.current.date(byAdding: .year, value: 1, to: LoanDates.parse(latest)) ?? Date()
        _endDate = State(initialValue: LoanDates.format(initialEnd))
    }

    private var copies: [LiabilityInstallment]? {
        guard let interval = Int(interval) else { return nil }
        return liability.repeatedInstallments(from: installment.id, through: endDate,
                                              every: interval, unit: unit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Powiel ratę: \(installment.name)").font(.title2.bold())
            Text("Każda kopia zachowa części, kwoty i odstępy między terminami. Status płatności nowych części będzie nieopłacony.")
                .foregroundStyle(.secondary)
            HStack {
                Text("Co").frame(width: 55, alignment: .leading)
                TextField("1", text: $interval)
                    .accessibilityLabel("Powtarzaj co ile jednostek")
                    .frame(width: 65)
                Picker("Jednostka", selection: $unit) {
                    ForEach(LiabilityRepeatUnit.allCases) { value in Text(value.rawValue).tag(value) }
                }.labelsHidden().frame(width: 145)
            }
            TextField("Powielaj do (RRRR-MM-DD)", text: $endDate)
            Text("Data końcowa jest włącznie; wszystkie części ostatniej kopii muszą zmieścić się przed tą datą.")
                .font(.caption).foregroundStyle(.secondary)
            if let copies {
                let firstDate = copies.first?.parts.map(\.dueDate).min() ?? ""
                let lastDate = copies.last?.parts.map(\.dueDate).max() ?? ""
                Text("Powstanie \(copies.count) rat: \(firstDate)–\(lastDate). Łączny wydatek: \(Money.format(copies.reduce(0) { $0 + $1.plannedAmountCents })).")
                    .font(.subheadline)
            } else {
                Text("Brak rat do dodania. Sprawdź datę, częstotliwość, istniejące raty i pozostałe saldo długu.")
                    .foregroundStyle(.orange).font(.caption)
            }
            if saveError { Text("Nie udało się zapisać powielonych rat. Popraw plan i spróbuj ponownie.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Powiel") {
                    guard let copies, onSave(copies) else { saveError = true; return }
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(copies == nil)
            }
        }.padding(24).frame(width: 540)
    }
}
