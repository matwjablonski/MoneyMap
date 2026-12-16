import SwiftUI

extension AllocationLevel {
    var color: Color {
        switch tint {
        case .red: return .red
        case .green: return .green
        case .blue: return .blue
        case .yellow: return .yellow
        }
    }
}

/// The level in words next to its colour, so that the colour is never the only sign.
struct AllocationBadge: View {
    let mark: AllocationMark

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(mark.level.color).frame(width: 8, height: 8)
            Text("\(mark.shareText) · \(mark.level.title)")
        }
        .font(.caption)
        .fixedSize()
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(mark.level.color.opacity(0.2), in: Capsule())
        .overlay(Capsule().strokeBorder(mark.level.color.opacity(0.6)))
        .help(mark.level.action)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(mark))
    }

    static func accessibilityText(_ mark: AllocationMark) -> String {
        "Udział \(mark.shareText), \(mark.level.title): \(mark.level.action)"
    }
}

struct StockAllocationPolicyPanel: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var values: [String] = []
    @State private var error: String?

    private var saved: StockAllocationPolicy? { store.document.stockAllocationPolicy }

    /// The thresholds typed so far; nil while any of them is not a percentage with at most one decimal.
    private var draft: StockAllocationPolicy? {
        let tenths = values.compactMap { text -> Int? in
            let clean = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            guard let number = Double(clean), number >= 0, number <= 100,
                  abs(number * 10 - (number * 10).rounded()) < 1e-6 else { return nil }
            return Int((number * 10).rounded())
        }
        let policy = StockAllocationPolicy(boundaryTenths: tenths)
        return tenths.count == values.count && policy.isValid ? policy : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Polityka alokacji akcji").font(.title2.bold())
            Text("Udział spółki liczymy od wartości wszystkich wycenionych akcji ze wszystkich rachunków. Poziom widać w bazie akcji, na rachunku i w zaleceniach, a od poziomu „Wstrzymanie zakupów” zalecenia nie zachęcają do dokupienia. Fundusz (ETF) liczy się jak jedna spółka.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if values.count == 5 {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                    ForEach(AllocationLevel.allCases, id: \.self) { level in
                        GridRow {
                            range(level)
                            HStack(spacing: 8) {
                                Circle().fill(level.color).frame(width: 10, height: 10).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(level.title)
                                    Text(level.action).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if draft == nil {
                    Text("Progi muszą rosnąć, być większe od 0, nie większe niż 100 i mieć najwyżej jedno miejsce po przecinku.")
                        .font(.caption).foregroundStyle(.red)
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Button(saved == nil ? "Włącz politykę" : "Zapisz progi") { save(draft) }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft == nil || draft == saved)
                if saved != nil {
                    Button("Usuń politykę", role: .destructive) { save(nil) }
                } else {
                    Text("Oznaczenia pojawią się po włączeniu.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
        // Also follows a budget reloaded from another folder.
        .task(id: saved?.boundaryTenths) {
            values = (saved ?? .example).boundaryTenths.map {
                $0 % 10 == 0 ? "\($0 / 10)" : "\($0 / 10),\($0 % 10)"
            }
        }
    }

    /// Each threshold is typed once, in the row of the level it closes.
    private func range(_ level: AllocationLevel) -> some View {
        let index = level.rawValue
        return HStack(spacing: 6) {
            switch level {
            case .review:
                Text("poniżej")
                field(0)
            case .risk:
                Text("powyżej \(values[4])")
            default:
                Text("od \(values[index - 1]) do")
                field(index)
            }
            Text("%")
        }
    }

    private func field(_ index: Int) -> some View {
        TextField("", text: Binding(get: { values[index] }, set: { values[index] = $0 }))
            .frame(width: 56).multilineTextAlignment(.trailing)
            .accessibilityLabel("Górny próg poziomu \(AllocationLevel.allCases[index].title), procent")
    }

    private func save(_ policy: StockAllocationPolicy?) {
        guard store.document.setStockAllocationPolicy(policy) else {
            error = "Nie udało się zapisać polityki."
            return
        }
        error = nil
        store.save()
    }
}
