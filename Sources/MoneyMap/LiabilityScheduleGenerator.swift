import SwiftUI

struct LiabilityScheduleGenerator: View {
    @Environment(\.dismiss) private var dismiss
    let liability: HouseholdLiability
    let onSave: ([LiabilityInstallment]) -> Bool
    @State private var firstDueDate = LoanDates.format(Date())
    @State private var count = "12"
    @State private var amount = "0,00"
    @State private var reduction = "0,00"
    @State private var reductionManuallyEdited = false
    @State private var saveError = false

    private var remainingReductionBudget: Int {
        liability.openingBalanceCents - liability.installments.flatMap(\.parts)
            .reduce(0) { $0 + $1.balanceReductionCents }
    }

    private var generated: [LiabilityInstallment]? {
        guard let count = Int(count), let amount = Money.parse(amount),
              let reduction = Money.parse(reduction) else { return nil }
        return HouseholdLiability.regularInstallments(firstDueDate: firstDueDate, count: count,
            amountCents: amount, balanceReductionCents: reduction,
            firstNumber: liability.installments.count + 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Utwórz raty miesięczne").font(.title2.bold())
            TextField("Termin pierwszej raty (RRRR-MM-DD)", text: $firstDueDate)
            TextField("Liczba rat", text: $count)
            TextField("Kwota raty (PLN)", text: Binding(get: { amount }, set: { newValue in
                amount = newValue
                if !reductionManuallyEdited { reduction = newValue }
            }))
            TextField("Zmniejsza dług na ratę (PLN)", text: Binding(get: { reduction }, set: { newValue in
                reduction = newValue
                reductionManuallyEdited = true
            }))
            Text("Po utworzeniu możesz edytować każdą ratę i podzielić ją na części z odrębnymi terminami.")
                .font(.caption).foregroundStyle(.secondary)
            if saveError { Text("Nie można zapisać planu. Sprawdź łączną spłatę długu i zapis danych.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Utwórz") { if let generated { if onSave(generated) { dismiss() } else { saveError = true } } }
                    .buttonStyle(.borderedProminent)
                    .disabled(generated == nil || (generated?.reduce(0) { $0 + $1.parts[0].balanceReductionCents } ?? Int.max) > remainingReductionBudget)
            }
        }.padding(24).frame(width: 500)
    }
}
