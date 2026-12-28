import SwiftUI

extension DividendFormat {
    static func color(for status: DividendStatus) -> Color {
        switch status {
        case .pays: return .green
        case .paused: return .orange
        case .none: return .secondary
        }
    }
}

/// Dividends of one company by year: booked in "Zysk z inwestycji" (what was really received)
/// next to what the company paid per share.
struct DividendYearsPanel: View {
    let report: DividendReport
    let instrument: StockInstrument
    /// Nil shows the entries booked on every account.
    let account: StockAccount?
    let pays: Bool

    private static let visibleHistoryYears = 8
    private var accountTitle: String { account?.title ?? "wszystkie rachunki" }

    private func perShare(_ value: Int?) -> String {
        value.map { DividendFormat.amount($0, currency: instrument.quoteCurrency) } ?? "—"
    }

    var body: some View {
        let bookedAny = report.rows.contains { $0.entryCount > 0 }
        // Years with booked dividends are always shown; years known only from the company's history are
        // limited to the newest few, because the history can reach back decades.
        var historyOnly = 0
        let visible = report.rows.filter { row in
            if row.entryCount > 0 || row.receivedMissingCount > 0 { return true }
            historyOnly += 1
            return historyOnly <= Self.visibleHistoryYears
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("Wypłacone dywidendy · \(accountTitle)").font(.subheadline.bold())
            if report.isEmpty {
                Text(pays ? "Spółka wypłaca dywidendy, ale nie ma jeszcze wpisów dywidend (\(accountTitle)) w widoku Zysk z inwestycji."
                          : "Brak wpisów dywidend (\(accountTitle)) w widoku Zysk z inwestycji.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 4) {
                    GridRow {
                        Text("Rok").gridColumnAlignment(.leading)
                        Text("Otrzymano (wpisy)")
                        Text("Spółka wypłaciła na akcję")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(visible) { row in
                        let allUnrated = row.entryCount > 0 && row.entryCount == row.receivedMissingCount
                        GridRow {
                            Text(row.year).monospacedDigit().gridColumnAlignment(.leading)
                            HStack(spacing: 4) {
                                if row.receivedMissingCount > 0 {
                                    Text("+\(row.receivedMissingCount) bez kursu PLN").font(.caption).foregroundStyle(.orange)
                                }
                                Text(row.entryCount > 0 && !allUnrated ? Money.format(row.receivedPLNCents) : "—")
                                    .monospacedDigit()
                            }
                            Text(perShare(row.perShareTenThousandths)).monospacedDigit()
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(row.year): otrzymano \(row.entryCount > 0 && !allUnrated ? Money.format(row.receivedPLNCents) : "brak kwoty w PLN"), spółka wypłaciła na akcję \(perShare(row.perShareTenThousandths))")
                    }
                    Divider().gridCellColumns(3)
                    GridRow {
                        Text("Razem").bold().gridColumnAlignment(.leading)
                        Text(bookedAny ? Money.format(report.totalReceivedPLNCents) : "—").bold().monospacedDigit()
                        Text(perShare(report.totalPerShareTenThousandths > 0 ? report.totalPerShareTenThousandths : nil))
                            .bold().monospacedDigit()
                    }
                }
                if visible.count < report.rows.count {
                    Text("Starsze lata historii spółki bez Twoich wpisów są ukryte (\(report.rows.count - visible.count)). Razem obejmuje wszystkie lata.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Otrzymano to Twoje wpisy dywidend w Zysk z inwestycji (w PLN), liczone wg daty wpisu. Kwota na akcję pochodzi z historii spółki, brutto, w walucie notowania, wg dnia ex-dywidendy. Dywidenda z grudnia wpisana w styczniu może więc wypaść w innym roku w każdej kolumnie.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
    }
}

/// "Dywidendy według spółek" in Zysk z inwestycji: totals and yearly split of the booked dividends,
/// with the forecast for held companies next to them.
struct DividendCompaniesPanel: View {
    let companies: [CompanyDividendRow]

    var body: some View {
        let received = companies.reduce(0) { $0 + $1.report.totalReceivedPLNCents }
        let forecast = companies.compactMap(\.forecastCents).reduce(0, +)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Dywidendy według spółek").font(.headline)
                Spacer()
                Text("Razem otrzymano: \(Money.format(received))").font(.headline).monospacedDigit()
            }
            let missing = companies.reduce(0) { $0 + $1.report.totalMissingCount }
            if missing > 0 {
                Label("Suma częściowa: \(missing) wpisów w walucie obcej nie ma jeszcze kursu PLN.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
            if forecast > 0 {
                Text("Prognoza na najbliższy rok tylko dla spółek z wpisami (suma częściowa): ok. \(Money.format(forecast)) brutto")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(companies) { company in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(company.name).fontWeight(.semibold)
                        if company.isUnknown {
                            Label("brak na liście Akcje", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        Spacer()
                        if let forecast = company.forecastCents, forecast > 0 {
                            Text("prognoza ok. \(Money.format(forecast)) rocznie").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(Money.format(company.report.totalReceivedPLNCents)).monospacedDigit()
                        if company.report.totalMissingCount > 0 {
                            Text("+ \(company.report.totalMissingCount) bez kursu PLN").font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Text(company.report.rows.filter { $0.entryCount > 0 }
                        .map { "\($0.year): \(Money.format($0.receivedPLNCents))" }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Divider()
            }
            Text("Suma wpisów rodzaju Dywidenda ze wszystkich lat i rachunków, w PLN. Prognoza to ekstrapolacja ostatnich 12 miesięcy, brutto.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding().background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
    }
}
