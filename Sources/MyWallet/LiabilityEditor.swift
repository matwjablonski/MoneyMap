import SwiftUI

struct LiabilityEditor: View {
    @Environment(\.dismiss) private var dismiss
    let liability: HouseholdLiability
    let availableCategories: [String]
    let onSave: (HouseholdLiability) -> Bool
    @State private var name: String
    @State private var categoryName: String
    @State private var openingBalance: String
    @State private var planStartDate: String
    @State private var saveError = false

    init(liability: HouseholdLiability, availableCategories: [String],
         onSave: @escaping (HouseholdLiability) -> Bool) {
        self.liability = liability; self.availableCategories = availableCategories; self.onSave = onSave
        _name = State(initialValue: liability.name)
        _categoryName = State(initialValue: liability.effectiveCategoryName ?? "")
        _openingBalance = State(initialValue: liabilityAmountText(liability.openingBalanceCents))
        _planStartDate = State(initialValue: liability.planStartDate ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(liability.name.isEmpty ? "Nowe zobowiązanie" : "Edytuj zobowiązanie").font(.title2.bold())
            TextField("Nazwa", text: $name)
            HStack {
                TextField("Kategoria (opcjonalnie)", text: $categoryName)
                if !availableCategories.isEmpty {
                    Menu("Wybierz istniejącą") {
                        Button("Usuń przypisanie do kategorii") { categoryName = "" }
                        ForEach(availableCategories, id: \.self) { category in
                            Button(category) { categoryName = category }
                        }
                    }
                }
            }
            TextField("Saldo początkowe (PLN)", text: $openingBalance)
            TextField("Początek planu (RRRR-MM-DD, opcjonalnie)", text: $planStartDate)
            Text("Saldo początkowe oznacza dług przed spłatami zapisanymi w tym planie.")
                .font(.caption).foregroundStyle(.secondary)
            if saveError { Text("Sprawdź saldo, datę początku planu (nie późniejszą niż pierwsza rata) i zapis danych.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let balance = Money.parse(openingBalance) else { return }
                    var updated = liability
                    updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let category = categoryName.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.categoryName = category.isEmpty ? nil : category
                    updated.openingBalanceCents = balance
                    updated.planStartDate = planStartDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? nil : planStartDate.trimmingCharacters(in: .whitespacesAndNewlines)
                    if onSave(updated) { dismiss() } else { saveError = true }
                }.buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        Money.parse(openingBalance) == nil ||
                        (!planStartDate.isEmpty && (planStartDate.count != 10 || !PropertyPeriod.isValid(planStartDate))))
            }
        }.padding(24).frame(width: 480)
    }
}
