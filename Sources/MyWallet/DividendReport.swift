import Foundation

/// One calendar year of dividends of one company: what was actually booked in "Zysk z inwestycji"
/// next to what the company paid per share according to its public history.
struct DividendYearRow: Identifiable, Equatable {
    let year: String
    /// Booked dividends of that year in PLN; entries in a foreign currency without a PLN rate are counted apart.
    var receivedPLNCents = 0
    var receivedMissingCount = 0
    var entryCount = 0
    /// Sum of the company's payments with an ex-dividend date in that year, in the quote's unit
    /// (1/10 000), or nil when the history has none.
    var perShareTenThousandths: Int?
    var id: String { year }
}

struct DividendReport: Equatable {
    /// Newest year first.
    let rows: [DividendYearRow]
    var totalReceivedPLNCents: Int { rows.reduce(0) { $0 + $1.receivedPLNCents } }
    var totalMissingCount: Int { rows.reduce(0) { $0 + $1.receivedMissingCount } }
    var totalPerShareTenThousandths: Int { rows.reduce(0) { $0 + ($1.perShareTenThousandths ?? 0) } }
    var isEmpty: Bool { rows.isEmpty }
}

/// A company in the income view: everything booked under its name, with its forecast.
struct CompanyDividendRow: Identifiable, Equatable {
    let id: String
    let name: String
    let report: DividendReport
    /// Yearly gross forecast for the held shares, nil when the company is not a known payer.
    let forecastCents: Int?
    /// Booked under a name that matches no company on the Akcje list.
    var isUnknown: Bool { id.hasPrefix("name:") }
}

extension BudgetDocument {
    private static func key(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// How well an entry name fits a company: 0 symbol, 1 symbol without the exchange suffix ("PKO" for
    /// "PKO.WA"), 2 company name; nil when it does not fit.
    private func matchRank(_ rawName: String, _ instrument: StockInstrument) -> Int? {
        let name = Self.key(rawName)
        guard !name.isEmpty else { return nil }
        let symbols = [instrument.symbol, instrument.quoteSymbol ?? ""].map(Self.key)
        if symbols.contains(name) { return 0 }
        if symbols.contains(where: { $0.split(separator: ".").first.map(String.init) == name }) { return 1 }
        return name == Self.key(instrument.name) ? 2 : nil
    }

    /// The one company an entry belongs to: the best match, the first instrument on a tie.
    /// Every entry has at most one owner, so nothing is counted for two companies.
    private func owner(of entry: InvestmentIncome) -> StockInstrument? { dividendCompany(named: entry.name) }

    /// The company from the Akcje list that a dividend entry name (ticker or company name) refers to.
    func dividendCompany(named name: String) -> StockInstrument? {
        var best: (rank: Int, instrument: StockInstrument)?
        for instrument in allStockInstruments {
            guard let rank = matchRank(name, instrument) else { continue }
            if best == nil || rank < best!.rank { best = (rank, instrument) }
        }
        return best?.instrument
    }

    /// Dividend entries booked for a company, optionally only for one account (IKE, IKZE, ...).
    func dividendEntries(for instrument: StockInstrument, account: StockAccount? = nil) -> [InvestmentIncome] {
        allInvestmentIncome.filter {
            $0.kind == .dividend && owner(of: $0)?.id == instrument.id && (account == nil || $0.account == account)
        }
    }

    func dividendReport(for instrument: StockInstrument, account: StockAccount? = nil) -> DividendReport {
        Self.report(entries: dividendEntries(for: instrument, account: account), history: instrument.dividends)
    }

    static func report(entries: [InvestmentIncome], history: DividendHistory?) -> DividendReport {
        var rows: [String: DividendYearRow] = [:]
        for entry in entries {
            var row = rows[entry.year] ?? DividendYearRow(year: entry.year)
            row.entryCount += 1
            if let pln = entry.effectivePLNCents { row.receivedPLNCents += pln } else { row.receivedMissingCount += 1 }
            rows[entry.year] = row
        }
        for payment in history?.payments ?? [] {
            let year = String(payment.date.prefix(4))
            var row = rows[year] ?? DividendYearRow(year: year)
            row.perShareTenThousandths = (row.perShareTenThousandths ?? 0) + payment.amountTenThousandths
            rows[year] = row
        }
        return DividendReport(rows: rows.values.sorted { $0.year > $1.year })
    }

    /// Booked dividends per company. Companies are matched to the stock base by symbol or name;
    /// entries of companies that are no longer held are still listed under the name they were booked with.
    func dividendReportsByCompany(asOf: Date = SavingsDates.today()) -> [CompanyDividendRow] {
        let dividends = allInvestmentIncome.filter { $0.kind == .dividend }
        var rows: [CompanyDividendRow] = []
        var used = Set<String>()
        let owners = Dictionary(uniqueKeysWithValues: dividends.map { ($0.id, owner(of: $0)?.id) })
        for instrument in allStockInstruments {
            let entries = dividends.filter { owners[$0.id] == instrument.id }
            guard !entries.isEmpty else { continue }
            used.formUnion(entries.map(\.id))
            // History only adds per-share figures for years the user has booked or the company paid.
            let report = Self.report(entries: entries, history: instrument.dividends)
            let held = allStockPositions.filter {
                $0.instrumentID == instrument.id && $0.remainingShares > 0 && $0.pricePerShareTenThousandthPLN > 0
            }.reduce(0) { $0 + $1.valueCents }
            let forecast = DividendAnalyzer.summary(for: instrument, asOf: asOf)?.forecastCents(valueCents: held)
            rows.append(CompanyDividendRow(id: instrument.id, name: instrument.symbol, report: report,
                                           forecastCents: forecast))
        }
        let others = Dictionary(grouping: dividends.filter { !used.contains($0.id) }) { Self.key($0.name) }
        for (key, entries) in others {
            rows.append(CompanyDividendRow(id: "name:\(key)", name: entries[0].name.trimmingCharacters(in: .whitespaces),
                                           report: Self.report(entries: entries, history: nil), forecastCents: nil))
        }
        return rows.sorted { $0.report.totalReceivedPLNCents > $1.report.totalReceivedPLNCents
            || ($0.report.totalReceivedPLNCents == $1.report.totalReceivedPLNCents && $0.name < $1.name) }
    }
}
