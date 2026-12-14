import Charts
import SwiftUI

private extension StockTargetStatus {
    var symbol: String {
        switch self {
        case .above: return "arrow.up"
        case .below: return "arrow.down"
        case .onTarget: return "arrow.right"
        }
    }

    var title: String {
        switch self {
        case .above: return "Powyżej celu"
        case .below: return "Poniżej celu"
        case .onTarget: return "Zgodnie z celem"
        }
    }

    var color: Color {
        switch self {
        case .above: return .orange
        case .below: return .blue
        case .onTarget: return .green
        }
    }
}

struct StockAllocationView: View {
    @EnvironmentObject private var store: BudgetStore
    let document: BudgetDocument
    /// Nil shows all accounts together.
    let account: StockAccount?
    @State private var editedDimension: StockAllocationDimension?

    private typealias Dimension = StockAllocationDimension
    private let countryCodes = Locale.Region.isoRegions.map(\.identifier).sorted()

    private var accountTitle: String { account?.title ?? "wszystkie rachunki" }

    private var snapshot: StockAllocationSnapshot {
        StockAllocationSnapshot(document: document, account: account)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Podział akcji · \(accountTitle)").font(.title3.bold())
            if snapshot.ownedPositionCount == 0 {
                Text(account == nil ? "Nie ma jeszcze posiadanych akcji."
                                    : "Na tym rachunku nie ma jeszcze posiadanych akcji.")
                    .foregroundStyle(.secondary)
            }
            concentrationPanel
            allocationPanel("Według sektorów", slices: snapshot.sectorSlices,
                            dimension: .sector, label: sectorLabel)
            deviationPanel
            allocationPanel("Według krajów", slices: snapshot.countrySlices,
                            dimension: .country, label: countryLabel)
            if !snapshot.excludedSymbols.isEmpty {
                Label("Bez wyceny na wykresach: \(snapshot.excludedSymbols.joined(separator: ", ")). Spółki są uwzględnione w liczbie posiadanych spółek.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
        .sheet(item: $editedDimension) { dimension in
            StockTargetEditor(account: account, dimension: dimension,
                              current: store.document.allocationTargets(account: account, dimension: dimension),
                              presentCountries: snapshot.targetCountries(account: account)) { targets in
                if store.document.setAllocationTargets(targets, account: account, dimension: dimension) {
                    store.save()
                } else {
                    store.errorMessage = "Cele muszą sumować się do 100% i mieć poprawne kategorie."
                }
            }
        }
    }

    private func allocationPanel(_ title: String, slices: [StockAllocationSlice],
                                 dimension: Dimension,
                                 label: @escaping (String) -> String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("Edytuj cele") { editedDimension = dimension }
                    .accessibilityLabel("Edytuj cele \(dimension == .sector ? "sektorowe" : "krajowe") dla \(account == nil ? "całego portfela" : accountTitle)")
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 22) {
                    chart(slices.filter { $0.valueCents > 0 }, dimension: dimension).frame(width: 210, height: 210)
                    legend(slices, dimension: dimension, label: label)
                }
                VStack(alignment: .leading, spacing: 12) {
                    chart(slices.filter { $0.valueCents > 0 }, dimension: dimension).frame(width: 210, height: 210)
                    legend(slices, dimension: dimension, label: label)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private var concentrationPanel: some View {
        let concentration = snapshot.concentration
        return VStack(alignment: .leading, spacing: 12) {
            Text("Koncentracja kapitału").font(.headline)
            if concentration.companyCount == 0 {
                Text(snapshot.ownedPositionCount == 0
                     ? (account == nil ? "Nie ma posiadanych akcji." : "Na tym rachunku nie ma posiadanych akcji.")
                     : "Brak wycenionych pozycji. Uzupełnij kursy, aby zobaczyć koncentrację.")
                    .foregroundStyle(.secondary)
            } else {
                concentrationBar(concentration)
                concentrationKey(concentration)
                if !snapshot.excludedSymbols.isEmpty {
                    Label("Bez kursu, więc poza tymi wskaźnikami: \(snapshot.excludedSymbols.joined(separator: ", ")).",
                          systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .top, spacing: 16) {
                    figure("Największa (\(concentration.holdings[0].symbol))",
                           Self.percent(concentration.topShareTenths(1)))
                    figure("TOP 5", Self.percent(concentration.topShareTenths(5)))
                    figure("TOP 10", Self.percent(concentration.topShareTenths(10)))
                }
                HStack(alignment: .top, spacing: 16) {
                    figure("Mediana pozycji", Money.format(concentration.medianCents))
                    figure("Indeks HHI", "\(concentration.herfindahlIndex)")
                    figure("Efektywna liczba spółek",
                           "\(Self.decimal(concentration.effectiveCompanyCount)) z \(concentration.companyCount)")
                }
                Text("HHI to suma kwadratów udziałów w skali 0–10 000: im więcej, tym większa koncentracja. Efektywna liczba spółek mówi, ile równych pozycji dałoby taką samą koncentrację. Wskaźniki nie uwzględniają korelacji między spółkami, a fundusz (np. ETF) liczy się tu jak jedna spółka.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func concentrationBar(_ concentration: StockConcentration) -> some View {
        let segments = concentration.segments
        return GeometryReader { area in
            let gap: CGFloat = 3
            let width = max(area.size.width - gap * CGFloat(segments.count - 1), 0)
            HStack(spacing: gap) {
                ForEach(segments) { segment in
                    let part = width * CGFloat(segment.valueCents) / CGFloat(concentration.totalValueCents)
                    let share = Self.percent(concentration.shareTenths(segment.valueCents))
                    let name = Self.name(of: segment)
                    Rectangle()
                        .fill(Self.color(of: segment.kind))
                        .frame(width: part)
                        .overlay {
                            if part >= 34 { Text(share).font(.caption).monospacedDigit().lineLimit(1) }
                        }
                        .help("\(name): \(share)")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(name): \(share)")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .frame(height: 30)
    }

    private func concentrationKey(_ concentration: StockConcentration) -> some View {
        HStack(spacing: 16) {
            legendKey("5 największych", color: Self.color(of: .company))
            if concentration.companyCount > 5 {
                legendKey("Pozycje 6–10", color: Self.color(of: .nextFive))
            }
            if concentration.companyCount > 10 {
                legendKey("Pozostałe (\(concentration.companyCount - 10))", color: Self.color(of: .rest))
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    /// Kept dim enough for the percentages on the segments to stay readable in dark mode.
    private static func color(of kind: StockConcentration.Segment.Kind) -> Color {
        switch kind {
        case .company: return .blue.opacity(0.65)
        case .nextFive: return .blue.opacity(0.45)
        case .rest: return .blue.opacity(0.25)
        }
    }

    private static func name(of segment: StockConcentration.Segment) -> String {
        let symbols = segment.symbols.joined(separator: ", ")
        switch segment.kind {
        case .company: return symbols
        case .nextFive: return "Pozycje 6–10 (\(symbols))"
        case .rest: return "Pozostałe spółki (\(segment.symbols.count))"
        }
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private static func decimal(_ value: Double) -> String {
        String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    private static func percent(_ tenths: Int) -> String {
        decimal(Double(tenths) / 10) + "%"
    }

    private var deviationPanel: some View {
        let targets = document.allocationTargets(account: account, dimension: .sector)
        let deviations = snapshot.sectorDeviations(targets: targets)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Odchylenia od celów").font(.headline)
            if targets.isEmpty {
                Text("Ustaw cele sektorowe, aby zobaczyć odchylenia.").foregroundStyle(.secondary)
            } else if deviations.isEmpty {
                Text(snapshot.ownedPositionCount == 0
                     ? (account == nil ? "Nie ma posiadanych akcji." : "Na tym rachunku nie ma posiadanych akcji.")
                     : "Brak wycenionych pozycji. Uzupełnij kursy, aby zobaczyć odchylenia.")
                    .foregroundStyle(.secondary)
            } else {
                deviationChart(deviations)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    /// Plain rows rather than `Chart`: its category axis clips long sector names and offsets them from the bars.
    private func deviationChart(_ deviations: [StockSectorDeviation]) -> some View {
        // Both sides share one scale, with at least 1 p.p. so small deviations stay small.
        let limit = max(deviations.map { abs($0.tenthsPoints) }.max() ?? 0, 10)
        return VStack(spacing: 4) {
            ForEach(deviations) { deviation in
                HStack(spacing: 12) {
                    Text(sectorLabel(deviation.id))
                        .font(.callout)
                        .frame(width: 260, alignment: .leading)
                    deviationBar(deviation.tenthsPoints, limit: limit)
                    Text(Self.points(deviation.tenthsPoints))
                        .font(.callout).monospacedDigit()
                        .frame(width: 80, alignment: .trailing)
                }
                .frame(minHeight: 22)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(sectorLabel(deviation.id)), \(Self.points(deviation.tenthsPoints)), \(deviation.tenthsPoints > 0 ? "nadwaga" : deviation.tenthsPoints < 0 ? "niedowaga" : "zgodnie z celem")")
            }
            HStack(spacing: 16) {
                legendKey("Niedowaga", color: .blue)
                legendKey("Nadwaga", color: .orange)
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.top, 6)
            .accessibilityHidden(true)
        }
    }

    private func deviationBar(_ tenths: Int, limit: Int) -> some View {
        GeometryReader { area in
            let middle = area.size.width / 2
            let length = tenths == 0 ? 0 : max(middle * CGFloat(abs(tenths)) / CGFloat(limit), 8)
            ZStack(alignment: .leading) {
                Capsule().fill(tenths < 0 ? Color.blue : .orange)
                    .frame(width: length, height: 12)
                    .offset(x: tenths < 0 ? middle - length : middle)
                Rectangle().fill(.secondary)
                    .frame(width: 1)
                    .offset(x: middle)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: 20)
    }

    private func legendKey(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
        }
    }

    private static func points(_ tenths: Int) -> String {
        let text = String(format: "%.1f", Double(tenths) / 10).replacingOccurrences(of: ".", with: ",")
        return "\(tenths > 0 ? "+" : "")\(text) p.p."
    }

    private func chart(_ slices: [StockAllocationSlice], dimension: Dimension) -> some View {
        if slices.isEmpty {
            return AnyView(ContentUnavailableView("Brak wyceny", systemImage: "chart.pie",
                description: Text("Uzupełnij kursy, aby zobaczyć wykres.")))
        }
        return AnyView(Chart {
            ForEach(slices) { slice in
                SectorMark(angle: .value("Wartość w PLN", slice.valueCents),
                           innerRadius: .ratio(0.58), angularInset: 1)
                    .foregroundStyle(color(for: slice.id, dimension: dimension))
            }
        }
        .chartLegend(.hidden)
        .overlay {
            VStack(spacing: 2) {
                Text("Wartość").font(.caption).foregroundStyle(.secondary)
                Text(Money.format(snapshot.totalValueCents))
                    .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(width: 130)
        }
        .accessibilityHidden(true))
    }

    private func legend(_ slices: [StockAllocationSlice], dimension: Dimension,
                        label: @escaping (String) -> String) -> some View {
        let targets = Dictionary(uniqueKeysWithValues: document.allocationTargets(account: account,
                                            dimension: dimension).map { ($0.id, $0.basisPoints) })
        let ids: [String] = dimension == .sector
            ? StockSector.allCases.map(\.rawValue) + (slices.contains { $0.id == StockAllocationSnapshot.missingClassification }
                                                ? [StockAllocationSnapshot.missingClassification] : [])
            : Array(Set(slices.map(\.id)).union(targets.keys)).sorted { label($0) < label($1) }
        let byID = Dictionary(uniqueKeysWithValues: slices.map { ($0.id, $0) })
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Kategoria").frame(maxWidth: .infinity, alignment: .leading)
                Text("Aktualnie").frame(width: 72, alignment: .trailing)
                Text("Cel").frame(width: 90, alignment: .trailing)
                Text("Spółki").frame(width: 48, alignment: .trailing)
                Text("Wartość").frame(width: 100, alignment: .trailing)
            }
            .font(.caption.bold()).foregroundStyle(.secondary)
            ForEach(ids, id: \.self) { id in
                let slice = byID[id]
                let value = slice?.valueCents ?? 0
                let actualTenths = StockTargetStatus.actualTenthsPercent(
                    valueCents: value, totalCents: snapshot.totalValueCents)
                let share = Double(actualTenths) / 1_000
                let status = targets[id].map {
                    StockTargetStatus.compare(valueCents: value,
                        totalCents: snapshot.totalValueCents, targetBasisPoints: $0)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(color(for: id, dimension: dimension))
                        .frame(width: 10, height: 10)
                    Text(label(id)).frame(maxWidth: .infinity, alignment: .leading)
                    Text(share.formatted(.percent.precision(.fractionLength(1))))
                        .foregroundStyle(.secondary).monospacedDigit().frame(width: 72, alignment: .trailing)
                    HStack(spacing: 4) {
                        Text(targets[id].map { StockTargetEditor.format($0) + "%" } ?? "—")
                            .monospacedDigit()
                        if let status {
                            Image(systemName: status.symbol)
                                .foregroundStyle(status.color)
                                .help(status.title)
                        }
                    }
                    .frame(width: 90, alignment: .trailing)
                    Text("\(slice?.companyCount ?? 0)")
                        .monospacedDigit().frame(width: 48, alignment: .trailing)
                    Text(Money.format(value))
                        .monospacedDigit().frame(width: 100, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(label(id)), aktualnie \(share.formatted(.percent.precision(.fractionLength(1)))), cel \(targets[id].map { StockTargetEditor.format($0) + "%" } ?? "nieustawiony"), \(status?.title ?? "bez oceny"), spółki \(slice?.companyCount ?? 0), wartość \(Money.format(value))")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectorLabel(_ id: String) -> String {
        StockSector(rawValue: id)?.title ?? "Nieuzupełniony sektor"
    }

    private func countryLabel(_ id: String) -> String {
        guard id != StockAllocationSnapshot.missingClassification else {
            return "Nieuzupełniony kraj"
        }
        return Locale(identifier: "pl_PL").localizedString(forRegionCode: id) ?? id
    }

    private func color(for id: String, dimension: Dimension) -> Color {
        guard id != StockAllocationSnapshot.missingClassification else { return .gray }
        switch dimension {
        case .sector:
            let index = StockSector.allCases.firstIndex { $0.rawValue == id } ?? 0
            return Color(hue: Double(index) / Double(StockSector.allCases.count),
                         saturation: 0.72, brightness: 0.82)
        case .country:
            let index = countryCodes.firstIndex(of: id) ?? 0
            return Color(hue: Double((index * 97) % 251) / 251,
                         saturation: 0.72, brightness: 0.82)
        }
    }
}

private struct StockTargetEditor: View {
    @Environment(\.dismiss) private var dismiss
    let account: StockAccount?
    let dimension: StockAllocationDimension
    let presentCountries: [String]
    let onSave: ([StockAllocationTarget]) -> Void
    @State private var values: [String: String]
    @State private var addedCountries: Set<String>
    @State private var selectedCountry = "PL"

    /// Portfolio targets accept real countries only.
    private var countryCodes: [String] {
        account == nil ? PortfolioCountries.codes.sorted()
                       : Locale.Region.isoRegions.map(\.identifier).sorted()
    }

    init(account: StockAccount?, dimension: StockAllocationDimension,
         current: [StockAllocationTarget], presentCountries: [String],
         onSave: @escaping ([StockAllocationTarget]) -> Void) {
        self.account = account
        self.dimension = dimension
        self.presentCountries = presentCountries
        self.onSave = onSave
        _values = State(initialValue: Dictionary(uniqueKeysWithValues: current.map {
            ($0.id, Self.format($0.basisPoints))
        }))
        _addedCountries = State(initialValue: Set(current.map(\.id)))
    }

    static func format(_ basisPoints: Int) -> String {
        String(format: "%d,%02d", basisPoints / 100, basisPoints % 100)
    }

    private static func parse(_ raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return 0 }
        let parts = text.replacingOccurrences(of: ".", with: ",")
            .split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count <= 2, let whole = Int(parts[0]), (0...100).contains(whole) else { return nil }
        let fractionText = parts.count == 2 ? String(parts[1]) : ""
        guard fractionText.count <= 2, fractionText.allSatisfy(\.isNumber),
              let fraction = Int(fractionText.padding(toLength: 2, withPad: "0", startingAt: 0))
        else { return nil }
        let result = whole * 100 + fraction
        return result <= 10_000 ? result : nil
    }

    private var ids: [String] {
        if dimension == .sector { return StockSector.allCases.map(\.rawValue) }
        return Array(Set(presentCountries).union(addedCountries)).sorted { label($0) < label($1) }
    }

    private var parsedTargets: [StockAllocationTarget]? {
        var result: [StockAllocationTarget] = []
        for id in ids {
            guard let amount = Self.parse(values[id] ?? "") else { return nil }
            if amount > 0 { result.append(StockAllocationTarget(id: id, basisPoints: amount)) }
        }
        return result
    }

    private func label(_ id: String) -> String {
        if dimension == .sector { return StockSector(rawValue: id)?.title ?? id }
        return Locale(identifier: "pl_PL").localizedString(forRegionCode: id) ?? id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Cele \(dimension == .sector ? "sektorowe" : "krajowe") · \(account?.title ?? "cały portfel")")
                .font(.title2.bold())
            Text("Wpisz docelowe udziały. Suma zapisanych celów musi wynosić 100%.")
                .foregroundStyle(.secondary)
            if account == nil {
                Text("To cele całego portfela, te same co w Doradcy portfela.")
                    .foregroundStyle(.secondary)
            }
            if dimension == .country {
                HStack {
                    Picker("Dodaj kraj", selection: $selectedCountry) {
                        ForEach(countryCodes, id: \.self) { code in
                            Text(label(code)).tag(code)
                        }
                    }
                    Button("Dodaj") { addedCountries.insert(selectedCountry) }
                        .disabled(ids.contains(selectedCountry))
                }
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(ids, id: \.self) { id in
                        HStack {
                            Text(label(id)).frame(maxWidth: .infinity, alignment: .leading)
                            TextField("0,00", text: Binding(
                                get: { values[id] ?? "" },
                                set: { values[id] = $0 }
                            ))
                            .accessibilityLabel("Cel procentowy: \(label(id))")
                            .frame(width: 90)
                            .multilineTextAlignment(.trailing)
                            Text("%")
                        }
                    }
                }
            }
            if let parsedTargets {
                let total = parsedTargets.reduce(0) { $0 + $1.basisPoints }
                Text("Suma celów: \(Self.format(total))%")
                    .foregroundStyle(total == 10_000 ? .green : .orange)
            } else {
                Text("Nieprawidłowy procent").foregroundStyle(.red)
            }
            HStack {
                Button("Usuń cele") { onSave([]); dismiss() }
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let parsedTargets else { return }
                    onSave(parsedTargets)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(parsedTargets?.reduce(0, { $0 + $1.basisPoints }) != 10_000)
            }
        }
        .padding(24)
        .frame(width: 560, height: 650)
    }
}
