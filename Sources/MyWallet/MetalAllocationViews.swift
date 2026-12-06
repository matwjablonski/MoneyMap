import SwiftUI

enum MetalAllocationMode: String, CaseIterable, Identifiable {
    case percent = "%"
    case grams = "g"
    case ounces = "oz"

    var id: String { rawValue }
}

enum MetalAllocationCalculator {
    static func amounts(for portfolio: MetalPortfolio, inputs: [String: String],
                        mode: MetalAllocationMode) -> [String: Int]? {
        var remaining = portfolio.purchasedTenThousandthGrams
        var result: [String: Int] = [:]
        var percentSum = Decimal(0)
        var lastPositiveID: String?
        for holding in portfolio.holdings {
            let text = inputs[holding.id] ?? ""
            let amount: Int
            switch mode {
            case .percent:
                guard let percent = parseDecimal(text.isEmpty ? "0" : text),
                      percent <= 100 - percentSum else { return nil }
                percentSum += percent
                if percent > 0 { lastPositiveID = holding.id }
                amount = MetalUnits.rounded(Decimal(portfolio.purchasedTenThousandthGrams)
                                            * percent / 100, mode: .down) ?? -1
            case .grams:
                guard let units = GoldQuantity.parse(text.isEmpty ? "0" : text) else { return nil }
                amount = units
            case .ounces:
                guard let ounces = parseDecimal(text.isEmpty ? "0" : text) else { return nil }
                amount = MetalUnits.rounded(ounces * MetalUnits.gramsPerOunce * 10_000) ?? -1
            }
            guard amount >= 0, amount <= remaining else { return nil }
            result[holding.id] = amount
            remaining -= amount
        }
        if mode == .percent, percentSum == 100, let lastPositiveID {
            result[lastPositiveID, default: 0] += remaining
        }
        return result
    }

    static func initialInputs(for portfolio: MetalPortfolio,
                              mode: MetalAllocationMode) -> [String: String] {
        var result: [String: String] = [:]
        var remainingPercent = Decimal(100)
        for (index, holding) in portfolio.holdings.enumerated() {
            let units: Int
            switch mode {
            case .percent:
                let calculated = portfolio.purchasedTenThousandthGrams == 0 ? Decimal(0) :
                    Decimal(holding.quantityTenThousandthGrams) * 100
                    / Decimal(portfolio.purchasedTenThousandthGrams)
                let rounded = roundedDecimal(calculated, scale: 10, mode: .up)
                let percent = index == portfolio.holdings.count - 1 && portfolio.unallocatedTenThousandthGrams == 0
                    ? remainingPercent : min(rounded, remainingPercent)
                remainingPercent -= percent
                result[holding.id] = decimalString(percent)
                continue
            case .grams:
                units = holding.quantityTenThousandthGrams
            case .ounces:
                let ounces = Decimal(holding.quantityTenThousandthGrams)
                    / (10_000 * MetalUnits.gramsPerOunce)
                result[holding.id] = decimalString(roundedDecimal(ounces, scale: 8, mode: .plain))
                continue
            }
            result[holding.id] = GoldQuantity.format(units)
        }
        return result
    }

    private static func roundedDecimal(_ value: Decimal, scale: Int,
                                       mode: NSDecimalNumber.RoundingMode) -> Decimal {
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, scale, mode)
        return rounded
    }

    private static func decimalString(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue.replacingOccurrences(of: ".", with: ",")
    }

    private static func parseDecimal(_ text: String) -> Decimal? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty,
              normalized.filter({ $0 == "." }).count <= 1,
              normalized.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              let value = Decimal(string: normalized), value >= 0 else { return nil }
        return value
    }
}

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
