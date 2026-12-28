import SwiftUI

struct MetalAllocationEditor: View {
    @Environment(\.dismiss) private var dismiss
    let portfolio: MetalPortfolio
    let metal: InvestmentMetal
    let onSave: ([String: Int]) -> Void
    @State private var mode: MetalAllocationMode = .grams
    @State private var inputs: [String: String]
    @State private var error: String?
    @State private var restoringMode = false

    init(portfolio: MetalPortfolio, metal: InvestmentMetal,
         onSave: @escaping ([String: Int]) -> Void) {
        self.portfolio = portfolio
        self.metal = metal
        self.onSave = onSave
        _inputs = State(initialValue: MetalAllocationCalculator.initialInputs(for: portfolio, mode: .grams))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Rozdziel zakupy \(metal.purchaseName)").font(.title2.bold())
            Text("Do rozdysponowania: \(GoldQuantity.format(portfolio.purchasedTenThousandthGrams)) g. Pozostała część zostanie pokazana jako „Nieprzypisane”.")
                .foregroundStyle(.secondary)
            Picker("Sposób podziału", selection: $mode) {
                ForEach(MetalAllocationMode.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: mode) { oldMode, newMode in
                if restoringMode {
                    restoringMode = false
                    return
                }
                guard let amounts = MetalAllocationCalculator.amounts(for: portfolio, inputs: inputs, mode: oldMode) else {
                    restoringMode = true
                    mode = oldMode
                    error = "Popraw przydziały przed zmianą jednostki."
                    return
                }
                var draft = portfolio
                _ = draft.setAllocations(amounts)
                inputs = MetalAllocationCalculator.initialInputs(for: draft, mode: newMode)
                error = nil
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(portfolio.holdings) { holding in
                        HStack {
                            Text(holding.name).frame(maxWidth: .infinity, alignment: .leading)
                            TextField(mode.rawValue, text: Binding(
                                get: { inputs[holding.id] ?? "" },
                                set: { inputs[holding.id] = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 140)
                            .accessibilityLabel("Przydział dla \(holding.name) w \(mode.rawValue)")
                        }
                    }
                }
            }
            .frame(maxHeight: 320)
            if let amounts = MetalAllocationCalculator.amounts(for: portfolio, inputs: inputs, mode: mode) {
                let assigned = amounts.values.reduce(0, +)
                Text("W miejscach: \(GoldQuantity.format(assigned)) g · Nieprzypisane: \(GoldQuantity.format(portfolio.purchasedTenThousandthGrams - assigned)) g")
                    .font(.headline)
            } else {
                Text("Suma przydziałów przekracza zakupy albo wpisano niepoprawną ilość.")
                    .foregroundStyle(.red)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz podział") {
                    guard let amounts = MetalAllocationCalculator.amounts(for: portfolio, inputs: inputs, mode: mode) else {
                        error = "Popraw przydziały przed zapisaniem."
                        return
                    }
                    onSave(amounts)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 540)
    }
}
