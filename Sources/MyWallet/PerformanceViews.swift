import Charts
import SwiftUI
import UniformTypeIdentifiers

private extension PerformanceComparison.Kind {
    var color: Color {
        switch self {
        case .portfolio: return .blue
        case .msciWorld: return .green
        case .sp500: return .brown
        case .wig20: return .orange
        case .wig: return .red
        case .mixed: return .purple
        }
    }
}

/// Value, own capital and returns of one account, or of all accounts, against passive investing.
struct PerformanceView: View {
    @EnvironmentObject private var store: BudgetStore
    @ObservedObject var model: PerformanceModel
    /// Nil means all accounts together.
    let account: StockAccount?
    @State private var range: PerformanceRange = .yearToDate
    @State private var isImporting = false
    @State private var isConfirmingRemoval = false

    private var hasTrades: Bool {
        store.document.allStockPositions.contains { (account == nil || $0.account == account) && !$0.trades.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Button {
                    Task { await model.refresh(document: store.document) }
                } label: {
                    Label("Pobierz historię notowań", systemImage: "arrow.clockwise")
                }
                .disabled(model.progress != nil || store.document.allStockPositions.allSatisfy(\.trades.isEmpty))
                Button { isImporting = true } label: {
                    Label("Importuj WIG (CSV)", systemImage: "square.and.arrow.down")
                }
                if store.document.wigHistory != nil {
                    Button("Usuń WIG", role: .destructive) { isConfirmingRemoval = true }
                }
            }
            status
            if !hasTrades {
                Text(account == nil ? "Nie ma jeszcze transakcji." : "Na tym rachunku nie ma jeszcze transakcji.")
                    .foregroundStyle(.secondary)
            } else if model.cache.histories.isEmpty {
                ContentUnavailableView("Brak historii notowań", systemImage: "chart.xyaxis.line",
                    description: Text("Pobierz historię, aby porównać portfel z benchmarkami."))
            } else {
                Picker("Zakres", selection: $range) {
                    ForEach(PerformanceRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).frame(width: 460)
                results
            }
        }
        .fileImporter(isPresented: $isImporting,
                      allowedContentTypes: [.commaSeparatedText, .plainText]) { importWIG($0) }
        .confirmationDialog("Usunąć zaimportowane notowania WIG?", isPresented: $isConfirmingRemoval) {
            Button("Usuń WIG", role: .destructive) {
                store.document.wigHistory = nil
                store.save()
            }
        }
    }

    @ViewBuilder private var status: some View {
        if let progress = model.progress {
            HStack { ProgressView().controlSize(.small); Text(progress) }.foregroundStyle(.secondary)
        }
        if let fetchedOn = model.cache.fetchedOn {
            Text("Historia notowań pobrana \(fetchedOn).").font(.caption).foregroundStyle(.secondary)
        }
        if let wig = store.document.wigHistory, let first = wig.first, let last = wig.last {
            Text("WIG z pliku: od \(first.date) do \(last.date), ostatnie zamknięcie \(Self.number(last.value)).")
                .font(.caption).foregroundStyle(.secondary)
        }
        ForEach(model.errors, id: \.self) { message in
            warning("Ostatnie pobranie: \(message)")
        }
    }

    @ViewBuilder private var results: some View {
        let portfolio = model.portfolio(document: store.document, account: account)
        let sources = model.benchmarkSeries
        let comparison = PerformanceComparison.build(
            portfolio: portfolio.index, sources: sources, wig: store.document.wigHistory ?? [],
            range: range, today: SavingsDates.text(SavingsDates.today()))
        let flows = store.document.investedFlows(account: account, instrumentIDs: portfolio.includedIDs)
        let summary = store.document.investmentSummary(account: account, instrumentIDs: portfolio.includedIDs)
        if !portfolio.excludedSymbols.isEmpty {
            warning("Poza wynikiem portfela, bo brakuje notowań lub kursu waluty od pierwszego zakupu: \(portfolio.excludedSymbols.joined(separator: ", ")). Sprawdź symbol notowań i pobierz historię ponownie.")
        }
        if !portfolio.unrecordedSplits.isEmpty {
            warning("Poza wynikiem portfela, bo po splicie brakuje nowych akcji: \(portfolio.unrecordedSplits.joined(separator: ", ")). Dopisz je jako zakup za 0 zł z datą splitu.")
        }
        if !portfolio.unrecordedReverseSplits.isEmpty {
            warning("Poza wynikiem portfela, bo po scaleniu akcji nie ubyło ich w transakcjach: \(portfolio.unrecordedReverseSplits.joined(separator: ", ")). Sprzedaż ubytku za 0 zł z datą scalenia to naprawi, ale zapisze też stratę w wyniku pozycji.")
        }
        if !portfolio.staleSymbols.isEmpty {
            warning("Notowania lub kurs waluty kończą się za wcześnie: \(portfolio.staleSymbols.joined(separator: ", ")). Wynik portfela urywa się w tym miejscu; pobierz historię ponownie. Jeśli spółka nie jest już notowana, wpisz jej sprzedaż (choćby za 0 zł).")
        }
        PortfolioValueSection(values: portfolio.values, flows: flows, summary: summary,
                              metrics: PortfolioValue.metrics(flows: flows, values: portfolio.values,
                                                              index: portfolio.index,
                                                              cpi: model.cache.cpi ?? []),
                              start: comparison.startDate, hasInflation: model.cache.cpi != nil)
        Text("Na tle benchmarków").font(.title3.bold())
        ForEach(comparison.notes, id: \.self) { warning($0) }
        if comparison.lines.contains(where: { $0.kind == .portfolio }) {
            if let start = comparison.startDate {
                Text("Porównanie od zamknięcia \(start) = 100.").font(.caption).foregroundStyle(.secondary)
            }
            chart(comparison)
            returns(comparison)
        } else {
            Text("Za mało danych o portfelu w tym zakresie.").foregroundStyle(.secondary)
        }
        Text("Stopa zwrotu portfela liczona czasowo (TWR): wpłaty i wypłaty nie zmieniają wyniku. Tylko akcje, bez gotówki, w PLN, z dywidendami brutto w dniu ex-dividend. MSCI World, WIG20TR, STOXX Europe 600 i TOPIX zastępują fundusze ETF, więc różnią się od indeksów m.in. o opłaty. Benchmark mieszany: 40% \(comparison.mixedUsesWIG ? "WIG" : "WIG20TR (ETF)"), 40% S&P 500 TR, 18% STOXX Europe 600, 2% TOPIX, z powrotem do wag co miesiąc.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Divider()
        PortfolioRiskSection(portfolio: portfolio, benchmarks: riskBenchmarks(sources),
                             rates: model.cache.referenceRates ?? [],
                             holdings: PortfolioRisk.largestHoldings(
                                 document: store.document, account: account,
                                 includedIDs: portfolio.includedIDs, cache: model.cache, limit: 10))
    }

    private func riskBenchmarks(_ sources: [BenchmarkSource: [PricePoint]]) -> [PortfolioRiskSection.Benchmark] {
        let kinds: [(PerformanceComparison.Kind, [PricePoint])] = [
            (.msciWorld, sources[.msciWorld] ?? []), (.sp500, sources[.sp500] ?? []),
            (.wig20, sources[.wig20] ?? []), (.wig, store.document.wigHistory ?? [])
        ]
        return kinds.filter { $0.0 != .wig || !$0.1.isEmpty }
            .map { PortfolioRiskSection.Benchmark(title: $0.0.title, series: $0.1) }
    }

    private func chart(_ comparison: PerformanceComparison) -> some View {
        Chart {
            ForEach(comparison.lines) { line in
                ForEach(line.points, id: \.date) { point in
                    if let date = SavingsDates.date(point.date) {
                        LineMark(x: .value("Data", date), y: .value("Indeks", point.value))
                            .foregroundStyle(by: .value("Seria", line.kind.title))
                            .lineStyle(StrokeStyle(lineWidth: line.kind == .portfolio ? 3.5 : 1.5))
                        PointMark(x: .value("Data", date), y: .value("Indeks", point.value))
                            .foregroundStyle(by: .value("Seria", line.kind.title))
                            .symbol(by: .value("Seria", line.kind.title))
                            .accessibilityLabel("\(line.kind.title), \(point.date)")
                            .accessibilityValue(Self.number(point.value))
                    }
                }
            }
        }
        .chartForegroundStyleScale(domain: comparison.lines.map(\.kind.title),
                                   range: comparison.lines.map(\.kind.color))
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits)
                    .locale(Locale(identifier: "pl_PL")))
            }
        }
        .frame(height: 340)
    }

    private func returns(_ comparison: PerformanceComparison) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 24, verticalSpacing: 6) {
            GridRow {
                Text("Seria").gridColumnAlignment(.leading)
                Text("Stopa zwrotu")
                Text("Portfel na tle")
                Text("Do dnia")
            }
            .font(.caption.bold()).foregroundStyle(.secondary)
            ForEach(comparison.lines) { line in
                GridRow {
                    Text(line.kind.title).gridColumnAlignment(.leading)
                    Text(Self.signed(line.returnPercent) + "%").monospacedDigit()
                    Text(comparison.difference(to: line).map { Self.signed($0) + " p.p." } ?? "—")
                        .monospacedDigit()
                    Text(line.points.last?.date ?? "—").foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.caption).foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func number(_ value: Double) -> String {
        String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",")
    }

    private static func signed(_ value: Double) -> String {
        let text = String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
        return value >= 0.05 ? "+" + text : text == "-0,0" ? "0,0" : text
    }

    private func importWIG(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1250),
              let points = BenchmarkCSV.parse(text) else {
            store.errorMessage = "Nie odczytano notowań. Plik CSV musi mieć kolumny „Data” i „Zamkniecie” (lub „Date” i „Close”)."
            return
        }
        store.document.mergeWIGHistory(points)
        store.save()
    }
}
