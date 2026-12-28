import Charts
import SwiftUI

/// The value of the shares against the money put into them, and what came of it.
struct PortfolioValueSection: View {
    private static let valueTitle = "Wartość akcji"
    private static let capitalTitle = "Wpłacony kapitał netto"

    let values: [PricePoint]
    let flows: [CashFlow]
    let summary: InvestmentSummary
    let metrics: PortfolioMetrics
    /// The first day of the chosen range.
    let start: String?
    let hasInflation: Bool

    private struct Month: Identifiable {
        let id: String
        let date: Date
        let value: Double
        let capital: Double
    }

    /// The last day with prices, to which value, capital and returns are counted.
    private var asOf: String? { values.last?.date }

    private var months: [Month] {
        guard let start else { return [] }
        return PortfolioValue.months(values: values, flows: flows, from: start).compactMap { month in
            SavingsDates.date(month.date).map {
                Month(id: month.date, date: $0, value: month.value, capital: month.capital)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Wartość portfela a wpłacony kapitał").font(.title3.bold())
            if let asOf {
                note("Wartość, kapitał i zwroty są liczone do \(asOf).")
                if flows.contains(where: { $0.date > asOf }) {
                    Label("Są nowsze transakcje lub dywidendy niż notowania. Pobierz historię, aby weszły do kapitału i XIRR.",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            if months.count > 1 {
                chart
            } else {
                Text("Za mało danych w tym zakresie.").foregroundStyle(.secondary)
            }
            figures([
                ("Kapitał netto", asOf.map { Self.money(PortfolioValue.capital(flows, on: $0)) } ?? "—"),
                ("Zysk zrealizowany", Money.format(summary.realizedCents)),
                ("Zysk niezrealizowany", Money.format(summary.unrealizedCents)),
                ("Otrzymane dywidendy", Money.format(summary.dividendsCents)),
                ("Prowizje i podatki", Money.format(summary.feesCents + summary.taxesCents))
            ])
            if !summary.unpricedSymbols.isEmpty {
                note("Zysk niezrealizowany bez spółek bez kursu: \(summary.unpricedSymbols.joined(separator: ", ")).")
            }
            if summary.dividendsWithoutPLN > 0 {
                note("Dywidendy bez kwoty w PLN (\(summary.dividendsWithoutPLN)) nie są liczone.")
            }
            Text("Efektywność od początku inwestowania").font(.headline)
            figures([
                ("XIRR (rocznie)", Self.percent(metrics.xirr)),
                ("TWR (łącznie)", Self.percent(metrics.twrTotal)),
                ("TWR (rocznie)", Self.percent(metrics.twrAnnual))
            ], prominent: true)
            figures([
                ("Realny XIRR (rocznie)", Self.percent(metrics.realXIRR)),
                ("Realny TWR (łącznie)", Self.percent(metrics.realTWRTotal)),
                ("Realny TWR (rocznie)", Self.percent(metrics.realTWRAnnual))
            ])
            if !hasInflation {
                note("Brak danych o inflacji. Pobierz historię notowań, aby zobaczyć wartości realne.")
            }
            note("Kafle obejmują te same spółki co wykres. Kapitał netto to zakupy minus sprzedaże i wpisane dywidendy. Jeśli nie wpisujesz wszystkich dywidend, kapitał jest zawyżony, a XIRR zaniżony. TWR liczy dywidendy brutto z historii spółek. Wartości roczne i XIRR pojawiają się po roku inwestowania, a realne dopiero, gdy opublikowano inflację za okres po pierwszym zakupie. Wartości realne uwzględniają inflację HICP dla Polski (Eurostat), nieco inną niż CPI z GUS. Zyski liczymy po aktualnych kursach z zakładki Rachunki. Prowizje i podatki to tylko kwoty wpisane przy transakcjach i dywidendach, bez podatku od zysków kapitałowych.")
        }
    }

    private var chart: some View {
        Chart {
            ForEach(months) { month in
                ForEach([(Self.valueTitle, month.value), (Self.capitalTitle, month.capital)], id: \.0) { series, amount in
                    LineMark(x: .value("Data", month.date), y: .value("Kwota", amount))
                        .foregroundStyle(by: .value("Seria", series))
                    PointMark(x: .value("Data", month.date), y: .value("Kwota", amount))
                        .foregroundStyle(by: .value("Seria", series))
                        .symbol(by: .value("Seria", series))
                        .accessibilityLabel("\(series), \(month.id)")
                        .accessibilityValue(Self.money(amount))
                }
            }
        }
        .chartForegroundStyleScale([Self.valueTitle: Color.blue, Self.capitalTitle: Color.green])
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
                    if let amount = mark.as(Double.self) {
                        Text(amount.formatted(.number.notation(.compactName)
                            .locale(Locale(identifier: "pl_PL"))) + " zł")
                    }
                }
            }
        }
        .frame(height: 300)
    }

    private func figures(_ items: [(String, String)], prominent: Bool = false) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12, alignment: .topLeading)],
                  alignment: .leading, spacing: 12) {
            ForEach(items, id: \.0) { title, value in
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    Text(value).font(prominent ? .title2.bold() : .title3).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private static func money(_ zloty: Double) -> String {
        Money.format(Int((zloty * 100).rounded()))
    }

    private static func percent(_ fraction: Double?) -> String {
        guard let fraction, fraction.isFinite else { return "—" }
        let text = String(format: "%.1f", fraction * 100).replacingOccurrences(of: ".", with: ",")
        return (fraction > 0.0005 ? "+" : "") + text + "%"
    }
}
