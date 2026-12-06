import SwiftUI

struct NewMonthSheet: View {
    @Environment(\.dismiss) private var dismiss
    let month: String
    let sourceMonths: [String]
    let onSave: (Bool, String) -> Void
    @State private var copyAmounts = true
    @State private var sourceMonth: String

    init(month: String, sourceMonths: [String], selectedSource: String, onSave: @escaping (Bool, String) -> Void) {
        self.month = month
        self.sourceMonths = sourceMonths
        self.onSave = onSave
        _sourceMonth = State(initialValue: sourceMonths.contains(selectedSource) ? selectedSource : (sourceMonths.last ?? ""))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Dodaj miesiąc \(month)").font(.title2.bold())
            Toggle("Skopiuj plan z wybranego miesiąca", isOn: $copyAmounts)
            if copyAmounts {
                Picker("Miesiąc źródłowy", selection: $sourceMonth) {
                    ForEach(sourceMonths, id: \.self) { Text($0).tag($0) }
                }
            }
            Text("Kopiowanie obejmuje zwykłe wydatki, przychody i rezerwę. Części rat zobowiązań pojawią się w miesiącu zgodnym z terminem planu i nie zostaną skopiowane. Zwykłe wydatki będą nieopłacone.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Dodaj") { onSave(copyAmounts, sourceMonth); dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24).frame(width: 440)
    }
}

struct IncomeEditor: View {
    @Environment(\.dismiss) private var dismiss
    let month: String
    let onSave: (IncomeEntry) -> Void
    @State private var entry: IncomeEntry
    @State private var amountText: String
    @State private var hasAmount: Bool
    @State private var invalidAmount = false

    init(entry: IncomeEntry, month: String, onSave: @escaping (IncomeEntry) -> Void) {
        self.month = month
        self.onSave = onSave
        _entry = State(initialValue: entry)
        _amountText = State(initialValue: entry.amount(in: month).map { String(format: "%.2f", Double($0) / 100).replacingOccurrences(of: ".", with: ",") } ?? "")
        _hasAmount = State(initialValue: entry.amount(in: month) != nil || entry.amounts.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Przychód · \(month)").font(.title2.bold())
            Form {
                TextField("Nazwa", text: $entry.name)
                Toggle("Kwota w tym miesiącu", isOn: $hasAmount)
                if hasAmount { TextField("Kwota (PLN)", text: $amountText) }
            }
            if invalidAmount { Text("Podaj prawidłową kwotę, np. 125,50.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24).frame(width: 420)
    }

    private func save() {
        if hasAmount {
            guard let amount = Money.parse(amountText) else { invalidAmount = true; return }
            entry.amounts[month] = amount
        } else {
            entry.amounts.removeValue(forKey: month)
        }
        onSave(entry)
        dismiss()
    }
}

struct EntryEditor: View {
    @Environment(\.dismiss) private var dismiss
    let month: String
    let categories: [String]
    let onSave: (BudgetEntry) -> Void
    @State private var entry: BudgetEntry
    @State private var amountText: String
    @State private var hasAmount: Bool
    @State private var paid: Bool
    @State private var invalidAmount = false

    init(entry: BudgetEntry, month: String, categories: [String], onSave: @escaping (BudgetEntry) -> Void) {
        self.month = month; self.categories = categories; self.onSave = onSave
        _entry = State(initialValue: entry)
        _amountText = State(initialValue: entry.amount(in: month).map { String(format: "%.2f", Double($0) / 100).replacingOccurrences(of: ".", with: ",") } ?? "")
        _hasAmount = State(initialValue: entry.amount(in: month) != nil)
        _paid = State(initialValue: entry.isPaid(in: month))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Pozycja budżetu · \(month)").font(.title2.bold())
            Form {
                TextField("Nazwa", text: $entry.name)
                Picker("Kategoria", selection: $entry.category) {
                    ForEach(Array(Set(categories + [entry.category])).sorted(), id: \.self) { Text($0).tag($0) }
                }
                Toggle("Kwota w tym miesiącu", isOn: $hasAmount)
                if hasAmount {
                    TextField("Kwota (PLN)", text: $amountText)
                    Toggle("Opłacone", isOn: $paid)
                }
            }
            if invalidAmount { Text("Podaj prawidłową kwotę, np. 125,50.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") { save() }.buttonStyle(.borderedProminent)
                    .disabled(entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24).frame(width: 420)
    }

    private func save() {
        if hasAmount {
            guard let amount = Money.parse(amountText) else { invalidAmount = true; return }
            entry.amounts[month] = amount
            entry.paid[month] = paid
        } else {
            entry.amounts.removeValue(forKey: month)
            entry.paid[month] = false
        }
        onSave(entry)
        dismiss()
    }
}

struct ReserveEditor: View {
    @Environment(\.dismiss) private var dismiss
    let month: String
    let onSave: (Int?) -> Void
    @State private var reserveText: String
    @State private var invalid = false

    init(month: String, reserve: Int?, onSave: @escaping (Int?) -> Void) {
        self.month = month; self.onSave = onSave
        _reserveText = State(initialValue: reserve.map { String(format: "%.2f", Double($0) / 100).replacingOccurrences(of: ".", with: ",") } ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Rezerwa · \(month)").font(.title2.bold())
            Text("Puste pole oznacza brak danych.").foregroundStyle(.secondary)
            Form {
                TextField("Rezerwa (PLN)", text: $reserveText)
            }
            if invalid { Text("Podaj poprawne kwoty, np. 125,50.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    let reserve = reserveText.isEmpty ? nil : Money.parse(reserveText)
                    guard reserveText.isEmpty || reserve != nil else { invalid = true; return }
                    onSave(reserve)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24).frame(width: 400)
    }
}
