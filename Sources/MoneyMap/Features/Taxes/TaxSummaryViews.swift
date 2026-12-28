import AppKit
import Charts
import SwiftUI

/// Categorical series colors in a fixed order, with separate steps for light and dark appearance.
enum TaxSeriesPalette {
    private static let pairs: [(light: UInt32, dark: UInt32)] = [
        (0x257DE0, 0x338CED), (0xF47230, 0xE76624), (0x00B894, 0x00A888), (0xF2A600, 0xD28E05),
        (0xEE7FAC, 0xE24D8B), (0x008A17, 0x0AAC23), (0x6A4CE2, 0x9887EF), (0xEC4647, 0xEB6263),
    ]
    static let maxSeries = pairs.count
    /// Solid neutral for "Inne", so dimmed bars keep their contrast.
    static let other = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? rgb(0x9C9C9C) : rgb(0x767676)
    })

    static func color(at index: Int) -> Color {
        guard pairs.indices.contains(index) else { return other }
        let pair = pairs[index]
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return rgb(isDark ? pair.dark : pair.light)
        })
    }

    private static func rgb(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}

/// "Zapłacone podatki": totals of the chosen year per tax and a stacked bar per year.
struct TaxPaidSummaryCard: View {
    let document: BudgetDocument
    @State private var selectedYear: String?

    private struct Series {
        var name: String
        var color: Color
    }

    private struct Segment: Identifiable {
        var year: String
        var series: String
        var cents: Int
        var id: String { "\(year)|\(series)" }
    }

    private var summaries: [TaxYearSummary] { document.paidTaxSummaries() }

    /// Series per tax in settings order; taxes beyond the palette share "Inne".
    private var seriesByTax: [String: Series] {
        var result: [String: Series] = [:]
        var used: Set<String> = []
        for (index, tax) in document.allTaxes.enumerated() {
            if index >= TaxSeriesPalette.maxSeries - 1 && document.allTaxes.count > TaxSeriesPalette.maxSeries {
                result[tax.id] = Series(name: "Inne", color: TaxSeriesPalette.other)
                continue
            }
            var name = tax.name
            var suffix = 2
            while used.contains(name) { name = "\(tax.name) (\(suffix))"; suffix += 1 }
            used.insert(name)
            result[tax.id] = Series(name: name, color: TaxSeriesPalette.color(at: index))
        }
        return result
    }

    private var orderedSeries: [Series] {
        var seen: Set<String> = []
        return document.allTaxes.compactMap { seriesByTax[$0.id] }.filter { seen.insert($0.name).inserted }
    }

    private func segments(_ summaries: [TaxYearSummary]) -> [Segment] {
        let series = seriesByTax
        return summaries.flatMap { summary in
            var merged: [(String, Int)] = []
            for total in summary.totals {
                let name = series[total.taxID]?.name ?? "Inne"
                if let index = merged.firstIndex(where: { $0.0 == name }) { merged[index].1 += total.cents }
                else { merged.append((name, total.cents)) }
            }
            return merged.map { Segment(year: summary.year, series: $0.0, cents: $0.1) }
        }
    }

    var body: some View {
        let summaries = self.summaries
        let year = summaries.first { $0.year == selectedYear }?.year ?? summaries.last?.year
        let current = summaries.first { $0.year == year }
        let series = seriesByTax
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Zapłacone podatki").font(.headline)
                Spacer()
                if let year {
                    Picker("Rok", selection: Binding(get: { year }, set: { selectedYear = $0 })) {
                        ForEach(summaries.reversed()) { Text($0.year).tag($0.year) }
                    }
                    .frame(width: 140)
                }
            }
            if let current {
                HStack(alignment: .firstTextBaseline) {
                    Text("Razem w \(current.year)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(Money.format(current.totalCents)).font(.title3.bold()).monospacedDigit()
                }
                VStack(spacing: 6) {
                    ForEach(current.totals, id: \.taxID) { total in
                        HStack(spacing: 8) {
                            Circle().fill(series[total.taxID]?.color ?? TaxSeriesPalette.other)
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                            Text(series[total.taxID]?.name ?? document.tax(id: total.taxID)?.name ?? "Podatek").lineLimit(1)
                            Text(total.count == 1 ? "1 płatność" : "\(total.count) płatności")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(Money.format(total.cents)).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                chart(summaries, selected: current.year)
            } else {
                Text("Nie ma jeszcze zapłaconych podatków.").foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
    }

    private func chart(_ summaries: [TaxYearSummary], selected: String) -> some View {
        let ordered = orderedSeries
        return Chart(segments(summaries)) { segment in
            BarMark(x: .value("Rok", segment.year), y: .value("Kwota", Double(segment.cents) / 100), width: .ratio(0.55))
                .foregroundStyle(by: .value("Podatek", segment.series))
                .opacity(segment.year == selected ? 1 : 0.45)
                .accessibilityLabel("\(segment.series), \(segment.year)")
                .accessibilityValue(Money.format(segment.cents))
        }
        .chartForegroundStyleScale(domain: ordered.map(\.name), range: ordered.map(\.color))
        .chartLegend(position: .bottom, alignment: .leading)
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(amount, format: .number.notation(.compactName))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let plot = proxy.plotFrame else { return }
                        let x = location.x - geometry[plot].origin.x
                        if let year: String = proxy.value(atX: x) { selectedYear = year }
                    }
            }
        }
        .frame(height: 200)
        .help("Kliknij słupek, aby wybrać rok.")
    }
}
