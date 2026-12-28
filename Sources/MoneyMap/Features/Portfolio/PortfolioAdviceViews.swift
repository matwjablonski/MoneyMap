import SwiftUI

private enum AdviceTab: String, CaseIterable, Identifiable {
    case suggestions = "Co dokupić"
    case targets = "Cele portfela"
    var id: String { rawValue }
}

private extension AdviceVerdict {
    var color: Color {
        switch self {
        case .buy: return .green
        case .hold: return .orange
        case .underweight: return .blue
        }
    }
    var symbol: String {
        switch self {
        case .buy: return "arrow.down.circle.fill"
        case .hold: return "hand.raised.fill"
        case .underweight: return "scalemass"
        }
    }
}

private extension PortfolioTargetDimension {
    var title: String {
        switch self {
        case .assetClass: return "Klasy aktywów"
        case .sector: return "Branże akcji"
        case .country: return "Kraje akcji"
        }
    }
    var explanation: String {
        switch self {
        case .assetClass: return "Udział w wartości klas, które mają cel. Klasy bez celu nie wchodzą do podstawy."
        case .sector: return "Udział w wartości akcji ze wszystkich kont razem."
        case .country: return "Udział w wartości akcji ze wszystkich kont razem."
        }
    }
}

struct PortfolioAdviceWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    let showWatchlist: () -> Void
    @State private var tab: AdviceTab = .suggestions
    @State private var editing: PortfolioTargetDimension?

    private var advice: PortfolioAdvice { PortfolioAdvisor.advice(for: store.document) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Picker("Widok", selection: $tab) {
                    ForEach(AdviceTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button("Obserwowane ceny", action: showWatchlist)
            }
            switch tab {
            case .suggestions: suggestionsTab
            case .targets: targetsTab
            }
        }
        .sheet(item: $editing) { dimension in
            PortfolioTargetEditor(dimension: dimension,
                                  current: store.document.portfolioTargets(dimension),
                                  presentCountries: (advice.rows[.country] ?? []).map(\.rawID)
                                      .filter { $0 != StockAllocationSnapshot.missingClassification }) { targets in
                store.savePortfolioTargets(targets, dimension: dimension)
            }
        }
    }

    // MARK: Suggestions

    @ViewBuilder private var suggestionsTab: some View {
        let advice = advice
        Text("Podpowiedzi dotyczą obserwowanych aktywów i łączą cenę względem średniej zakupu z celami całego portfela. To pomoc w analizie, nie rekomendacja inwestycyjna.")
            .font(.caption).foregroundStyle(.secondary)
        if !advice.hasTargets {
            ContentUnavailableView {
                Label("Ustaw cele portfela", systemImage: "target")
            } description: {
                Text("Podpowiedzi powstają na podstawie celów dla klas aktywów, branż i krajów.")
            } actions: {
                Button("Przejdź do celów") { tab = .targets }.buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
        } else if advice.watchedCount == 0 {
            ContentUnavailableView {
                Label("Brak obserwowanych aktywów", systemImage: "bell.badge")
            } description: {
                Text("Podpowiedzi dotyczą tylko aktywów dodanych do obserwowanych cen.")
            } actions: {
                Button("Przejdź do obserwowanych", action: showWatchlist).buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, minHeight: 240)
        } else if advice.suggestions.isEmpty {
            ContentUnavailableView("Brak podpowiedzi", systemImage: "checkmark.circle",
                description: Text("Żadne obserwowane aktywo nie ma jednocześnie niskiej ceny i luki względem celów."))
                .frame(maxWidth: .infinity, minHeight: 220)
        } else {
            VStack(spacing: 12) {
                ForEach(advice.suggestions) { card($0) }
            }
        }
        ForEach(advice.notes, id: \.self) { note in
            Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func card(_ suggestion: PortfolioSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.name).font(.headline)
                    Text(suggestion.kind.title).font(.caption).foregroundStyle(.secondary)
                }
                if let mark = suggestion.allocation { AllocationBadge(mark: mark) }
                Spacer()
                Label(suggestion.verdict.title, systemImage: suggestion.verdict.symbol)
                    .font(.headline).foregroundStyle(suggestion.verdict.color)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(suggestion.reasons, id: \.self) { reason in
                    Label(reason, systemImage: "circle.fill")
                        .labelStyle(BulletLabelStyle())
                }
            }
            ForEach(suggestion.accountNotes, id: \.self) { note in
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            if let dividendNote = suggestion.dividendNote {
                Label(dividendNote, systemImage: "banknote")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    // MARK: Targets

    private var targetsTab: some View {
        let advice = advice
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(PortfolioTargetDimension.allCases) { dimension in
                targetPanel(dimension, rows: advice.rows[dimension] ?? [])
            }
        }
    }

    private func targetPanel(_ dimension: PortfolioTargetDimension, rows: [AllocationRow]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(dimension.title).font(.title3.bold())
                    Text(dimension.explanation).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(rows.contains { $0.targetBasisPoints != nil } ? "Edytuj cele" : "Ustaw cele") {
                    editing = dimension
                }
            }
            if rows.isEmpty {
                Text("Brak danych do porównania.").foregroundStyle(.secondary)
            } else {
                HStack {
                    Spacer()
                    Text("Wartość").frame(width: 130, alignment: .trailing)
                    Text("Aktualnie").frame(width: 70, alignment: .trailing)
                    Text("Cel").frame(width: 70, alignment: .trailing)
                    Spacer().frame(width: 130)
                }
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityHidden(true)
                ForEach(rows) { row in
                    HStack {
                        Text(row.label).frame(maxWidth: .infinity, alignment: .leading)
                        Text(Money.format(row.valueCents)).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 130, alignment: .trailing)
                        Text(PortfolioPercent.format(row.actualBasisPoints)).monospacedDigit()
                            .frame(width: 70, alignment: .trailing)
                        Text(row.targetBasisPoints.map(PortfolioPercent.format) ?? "—").monospacedDigit()
                            .frame(width: 70, alignment: .trailing)
                        deviation(row).frame(width: 130, alignment: .leading)
                    }
                    .font(.callout)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilityText(row))
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
    }

    private func accessibilityText(_ row: AllocationRow) -> String {
        var text = "\(row.label): wartość \(Money.format(row.valueCents)), aktualnie \(PortfolioPercent.format(row.actualBasisPoints))"
        guard let target = row.targetBasisPoints, let deviation = row.deviationBasisPoints else {
            return text + ", brak celu"
        }
        text += ", cel \(PortfolioPercent.format(target)), "
        if deviation >= PortfolioAdvisor.toleranceBasisPoints { text += "poniżej celu" }
        else if deviation <= -PortfolioAdvisor.toleranceBasisPoints { text += "powyżej celu" }
        else { text += "na celu" }
        return text
    }

    @ViewBuilder private func deviation(_ row: AllocationRow) -> some View {
        if let deviation = row.deviationBasisPoints {
            if deviation >= PortfolioAdvisor.toleranceBasisPoints {
                Label("Poniżej celu", systemImage: "arrow.down").foregroundStyle(.blue)
            } else if deviation <= -PortfolioAdvisor.toleranceBasisPoints {
                Label("Powyżej celu", systemImage: "arrow.up").foregroundStyle(.orange)
            } else {
                Label("Na celu", systemImage: "checkmark").foregroundStyle(.green)
            }
        } else {
            Text("bez celu").foregroundStyle(.secondary)
        }
    }
}

private struct BulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.font(.system(size: 5)).foregroundStyle(.secondary).accessibilityHidden(true)
            configuration.title.font(.callout)
        }
    }
}

private struct PortfolioTargetEditor: View {
    @Environment(\.dismiss) private var dismiss
    let dimension: PortfolioTargetDimension
    let onSave: ([StockAllocationTarget]) -> Bool
    @State private var values: [String: String]
    @State private var addedCountries: Set<String>
    @State private var selectedCountry = "PL"
    @State private var error: String?
    private let presentCountries: [String]
    private let countryCodes = PortfolioCountries.codes.sorted { PortfolioAdvisor.countryLabel($0) < PortfolioAdvisor.countryLabel($1) }

    init(dimension: PortfolioTargetDimension, current: [StockAllocationTarget], presentCountries: [String],
         onSave: @escaping ([StockAllocationTarget]) -> Bool) {
        self.dimension = dimension
        self.presentCountries = presentCountries
        self.onSave = onSave
        _values = State(initialValue: Dictionary(uniqueKeysWithValues: current.map { ($0.id, Self.format($0.basisPoints)) }))
        _addedCountries = State(initialValue: Set(current.map(\.id)))
    }

    private static func format(_ basisPoints: Int) -> String {
        String(format: "%d,%02d", basisPoints / 100, basisPoints % 100)
    }

    private static func parse(_ raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return 0 }
        let parts = text.replacingOccurrences(of: ".", with: ",").split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count <= 2, let whole = Int(parts[0]), (0...100).contains(whole) else { return nil }
        let fractionText = parts.count == 2 ? String(parts[1]) : ""
        guard fractionText.count <= 2, fractionText.allSatisfy(\.isNumber),
              let fraction = Int(fractionText.padding(toLength: 2, withPad: "0", startingAt: 0)) else { return nil }
        let result = whole * 100 + fraction
        return result <= 10_000 ? result : nil
    }

    private var ids: [String] {
        switch dimension {
        case .assetClass: return PortfolioAssetClass.allCases.map(\.rawValue)
        case .sector: return StockSector.allCases.map(\.rawValue)
        case .country: return Array(Set(presentCountries).union(addedCountries)).sorted { label($0) < label($1) }
        }
    }

    private func label(_ id: String) -> String {
        switch dimension {
        case .assetClass: return PortfolioAssetClass(rawValue: id)?.title ?? id
        case .sector: return PortfolioAdvisor.sectorLabel(id)
        case .country: return PortfolioAdvisor.countryLabel(id)
        }
    }

    private var parsedTargets: [StockAllocationTarget]? {
        var result: [StockAllocationTarget] = []
        for id in ids {
            guard let amount = Self.parse(values[id] ?? "") else { return nil }
            if amount > 0 { result.append(StockAllocationTarget(id: id, basisPoints: amount)) }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Cele: \(dimension.title)").font(.title2.bold())
            Text("Wpisz docelowe udziały. Suma zapisanych celów musi wynosić 100%. Puste pole oznacza brak celu.")
                .foregroundStyle(.secondary)
            if dimension == .country {
                HStack {
                    Picker("Dodaj kraj", selection: $selectedCountry) {
                        ForEach(countryCodes, id: \.self) { Text(label($0)).tag($0) }
                    }
                    Button("Dodaj") { addedCountries.insert(selectedCountry) }.disabled(ids.contains(selectedCountry))
                }
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(ids, id: \.self) { id in
                        HStack {
                            Text(label(id)).frame(maxWidth: .infinity, alignment: .leading)
                            TextField("0,00", text: Binding(get: { values[id] ?? "" }, set: { values[id] = $0 }))
                                .accessibilityLabel("Cel procentowy: \(label(id))")
                                .frame(width: 90).multilineTextAlignment(.trailing)
                            Text("%")
                        }
                    }
                }
            }
            if let parsedTargets {
                let total = parsedTargets.reduce(0) { $0 + $1.basisPoints }
                Text("Suma celów: \(Self.format(total))%").foregroundStyle(total == 10_000 ? .green : (total == 0 ? .secondary : .orange))
            } else {
                Text("Nieprawidłowy procent").foregroundStyle(.red)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Usuń cele") { if onSave([]) { dismiss() } }
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let parsedTargets else { return }
                    if onSave(parsedTargets) { dismiss() } else { error = "Nie udało się zapisać celów." }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(parsedTargets?.reduce(0, { $0 + $1.basisPoints }) != 10_000)
            }
        }
        .padding(24)
        .frame(width: 560, height: 650)
    }
}
