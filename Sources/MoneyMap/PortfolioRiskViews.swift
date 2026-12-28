import Charts
import SwiftUI

/// How much the shares could have lost, over the whole history of one account or of all of them.
struct PortfolioRiskSection: View {
    struct Benchmark: Identifiable {
        let title: String
        let series: [PricePoint]
        var id: String { title }
    }

    let portfolio: PortfolioPerformance
    /// Never empty; the first one is the default.
    let benchmarks: [Benchmark]
    let rates: [PricePoint]
    let holdings: [PortfolioRisk.Holding]
    @State private var chosenBenchmark: String?

    private struct Day: Identifiable {
        let id: String
        let date: Date
        let fall: Double
    }

    private var benchmark: Benchmark {
        benchmarks.first { $0.title == chosenBenchmark } ?? benchmarks[0]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Ryzyko portfela").font(.title3.bold())
            if let drawdown = PortfolioRisk.drawdown(portfolio.index) {
                content(drawdown)
            } else {
                Text("Za mało danych o portfelu, aby ocenić ryzyko.").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func content(_ drawdown: Drawdown) -> some View {
        let returns = PortfolioRisk.weeklyReturns(portfolio.index, values: portfolio.values)
        let first = drawdown.series.first?.date ?? ""
        let last = drawdown.series.last?.date ?? ""
        note("Cała historia od \(first) do \(last), niezależnie od wybranego zakresu.")
        Text("Historyczny drawdown portfela").font(.headline)
        chart(drawdown)
        figures([
            ("Maksymalny drawdown", Self.percent(drawdown.maximum),
             drawdown.troughDate.map { "Dołek \($0)" } ?? "Portfel nie spadł"),
            ("Bieżący drawdown", Self.percent(drawdown.current), "Od ostatniego szczytu"),
            ("Czas odrabiania", recoveryTime(drawdown),
             drawdown.recoveredDate.map { "Odrobione \($0)" } ?? "Od dołka maksymalnego spadku")
        ])
        let beta = PortfolioRisk.beta(returns, benchmark: PortfolioRisk.weeklyReturns(benchmark.series))
        figures([
            ("Zmienność (rocznie)", Self.share(PortfolioRisk.volatility(returns)), "Wahania stopy zwrotu"),
            ("Beta", Self.ratio(beta), "Względem: \(benchmark.title)"),
            ("Sharpe", Self.ratio(PortfolioRisk.sharpe(returns, rates: rates)), "Zwrot na jednostkę wahań"),
            ("Sortino", Self.ratio(PortfolioRisk.sortino(returns, rates: rates)), "Zwrot na jednostkę spadków")
        ])
        Picker("Benchmark dla Bety", selection: Binding(get: { benchmark.title }, set: { chosenBenchmark = $0 })) {
            ForEach(benchmarks) { Text($0.title).tag($0.title) }
        }
        .frame(width: 340)
        if returns.count < PortfolioRisk.minimumWeeks {
            note("Zmienność, Beta, Sharpe i Sortino pojawią się po roku inwestowania (\(PortfolioRisk.minimumWeeks) tygodni, teraz \(returns.count)).")
        }
        if beta == nil && returns.count >= PortfolioRisk.minimumWeeks {
            note("Beta: \(benchmark.title) ma za mało wspólnych z portfelem tygodni notowań (potrzeba \(PortfolioRisk.minimumWeeks)). Pobierz historię albo wybierz inny benchmark.")
        }
        if rates.isEmpty {
            note("Brak stopy referencyjnej NBP. Pobierz historię notowań, aby zobaczyć Sharpe i Sortino.")
        }
        correlations
        note("Drawdown to spadek indeksu TWR od jego dotychczasowego szczytu, liczony z danych dziennych: wpłaty i wypłaty go nie zmieniają. Pozostałe miary liczymy z tygodniowych stóp zwrotu, z dywidendami brutto. Sharpe i Sortino porównują je ze stopą referencyjną NBP z danego okresu. Tylko akcje, bez gotówki, w PLN. Historia bez dużej bessy nie pokazuje, ile portfel może stracić w przyszłości.")
    }

    private func chart(_ drawdown: Drawdown) -> some View {
        let days = drawdown.series.compactMap { point in
            SavingsDates.date(point.date).map { Day(id: point.date, date: $0, fall: point.value) }
        }
        return Chart(days) { day in
            AreaMark(x: .value("Data", day.date), y: .value("Drawdown", day.fall))
                .foregroundStyle(Color.blue.opacity(0.2))
                .accessibilityHidden(true)
            LineMark(x: .value("Data", day.date), y: .value("Drawdown", day.fall))
                .foregroundStyle(Color.blue)
                .accessibilityLabel(day.id)
                .accessibilityValue(Self.percent(day.fall))
        }
        // A little room below, and a readable scale even for a portfolio that barely fell.
        .chartYScale(domain: min(drawdown.maximum * 1.1, -0.04)...0)
        .chartXAxis {
            AxisMarks { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits)
                    .locale(Locale(identifier: "pl_PL")))
            }
        }
        .chartYAxis {
            AxisMarks { mark in
                AxisGridLine()
                AxisValueLabel {
                    if let fall = mark.as(Double.self) { Text("\(Int((fall * 100).rounded()))%") }
                }
            }
        }
        .frame(height: 260)
    }

    @ViewBuilder private var correlations: some View {
        Text("Korelacje największych pozycji").font(.headline)
        if holdings.count < 2 {
            Text("Potrzebne są co najmniej dwie posiadane spółki z notowaniami.").foregroundStyle(.secondary)
        } else {
            ScrollView(.horizontal) { matrix }
            note("Obecnie posiadane spółki o największej wartości, najwyżej 10. 1,00 oznacza ruchy w tę samą stronę, 0 brak zależności, wartości ujemne ruchy przeciwne. „—” to mniej niż rok wspólnych notowań.")
        }
    }

    private var matrix: some View {
        let table = PortfolioRisk.correlations(holdings)
        return Grid(horizontalSpacing: 2, verticalSpacing: 2) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                ForEach(holdings, id: \.symbol) { holding in
                    Text(holding.symbol).font(.caption.bold()).lineLimit(1).frame(width: 66)
                }
            }
            ForEach(Array(holdings.enumerated()), id: \.element.symbol) { row, holding in
                GridRow {
                    Text(holding.symbol).font(.caption.bold()).gridColumnAlignment(.leading)
                    ForEach(Array(holdings.enumerated()), id: \.element.symbol) { column, other in
                        cell(table[row][column], holding.symbol, other.symbol)
                    }
                }
            }
        }
    }

    private func cell(_ value: Double?, _ row: String, _ column: String) -> some View {
        let color: Color = (value ?? 0) < 0 ? .blue : .orange
        return Text(Self.ratio(value))
            .font(.caption).monospacedDigit()
            .frame(width: 66, height: 26)
            .background(color.opacity(abs(value ?? 0) * 0.55))
            .accessibilityLabel("\(row) i \(column): \(Self.ratio(value))")
    }

    private func figures(_ items: [(String, String, String)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12, alignment: .topLeading)],
                  alignment: .leading, spacing: 12) {
            ForEach(items, id: \.0) { title, value, detail in
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    Text(value).font(.title3).monospacedDigit()
                    Text(detail).font(.caption2).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func recoveryTime(_ drawdown: Drawdown) -> String {
        guard let days = drawdown.recoveryDays else { return "—" }
        let text = days == 1 ? "1 dzień" : "\(days) dni"
        return drawdown.recoveredDate == nil ? "trwa, \(text)" : text
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private static func ratio(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",")
    }

    private static func share(_ fraction: Double?) -> String {
        guard let fraction, fraction.isFinite else { return "—" }
        return String(format: "%.1f", fraction * 100).replacingOccurrences(of: ".", with: ",") + "%"
    }

    private static func percent(_ fraction: Double) -> String {
        let text = share(fraction)
        return text == "-0,0%" ? "0,0%" : text
    }
}
