import SwiftUI

/// All accounts together: statistics only, trades are entered on a single account.
struct StockCombinedView: View {
    @EnvironmentObject private var store: BudgetStore

    var body: some View {
        if store.document.allStockInstruments.isEmpty {
            ContentUnavailableView("Baza akcji jest pusta", systemImage: "chart.line.uptrend.xyaxis",
                                   description: Text("Dodaj spółkę lub fundusz w zakładce Baza akcji, a potem zapisz zakup na rachunku."))
        } else {
            totals
            StockAllocationView(document: store.document, account: nil)
        }
    }

    @ViewBuilder private var totals: some View {
        let total = StockAllocationSnapshot(document: store.document, account: nil).totalValueCents
        let perAccount = StockAccount.allCases.map {
            "\($0.title): \(Money.format(StockAllocationSnapshot(document: store.document, account: $0).totalValueCents))"
        }
        let forecast = store.document.forecastAnnualDividendsCents()
        VStack(alignment: .leading, spacing: 4) {
            Text(total == 0 ? "Brak wycenionych pozycji" : "Wycenione łącznie: \(Money.format(total))")
                .fontWeight(.semibold)
            if total > 0 {
                Text(perAccount.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
            }
        }
        if forecast > 0 {
            Label("Prognozowane dywidendy łącznie: ok. \(Money.format(forecast)) rocznie brutto (ekstrapolacja ostatnich 12 miesięcy, przed podatkiem)",
                  systemImage: "banknote")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// One account: only the companies traded on it, one of them shown at a time.
struct StockAccountView: View {
    private struct TradeDraft: Identifiable {
        let instrument: StockInstrument
        let trade: StockTrade
        var id: String { trade.id }
    }

    private struct TradeDeletion {
        let instrument: StockInstrument
        let trade: StockTrade
    }

    @EnvironmentObject private var store: BudgetStore
    let account: StockAccount
    @Binding var selectedID: String
    @Binding var filter: StockFilter
    @State private var tradeDraft: TradeDraft?
    @State private var pricedInstrument: StockInstrument?
    @State private var tradePendingDeletion: TradeDeletion?

    var body: some View {
        let onAccount = store.document.stockInstruments(on: account)
        let held = onAccount.held.filter(filter.matches)
        let sold = onAccount.sold.filter(filter.matches)
        let selected = (held + sold).first { $0.id == selectedID } ?? (held + sold).first
        let others = store.document.stockInstruments(notOn: account)

        VStack(alignment: .leading, spacing: 22) {
            if store.document.allStockInstruments.isEmpty {
                ContentUnavailableView("Baza akcji jest pusta", systemImage: "chart.line.uptrend.xyaxis",
                                       description: Text("Dodaj spółkę lub fundusz w zakładce Baza akcji, a potem zapisz zakup na rachunku."))
            } else {
                StockFilterBar(instruments: onAccount.held + onAccount.sold, filter: $filter)
                HStack(spacing: 16) {
                    if let selected {
                        Picker("Spółka", selection: Binding(get: { selected.id }, set: { selectedID = $0 })) {
                            ForEach(held) { option($0) }
                            if !sold.isEmpty {
                                SwiftUI.Section("Sprzedane") {
                                    ForEach(sold) { option($0) }
                                }
                            }
                        }
                        .frame(maxWidth: 460)
                    }
                    Spacer()
                    Menu {
                        ForEach(others) { instrument in
                            Button("\(instrument.symbol) · \(instrument.name)") {
                                draft(.buy, for: instrument)
                            }
                        }
                    } label: {
                        Label("Zakup nowej spółki", systemImage: "plus")
                    }
                    .fixedSize()
                    .disabled(others.isEmpty)
                }
                totals
                if let selected {
                    details(selected)
                } else {
                    Text(onAccount.held.isEmpty && onAccount.sold.isEmpty
                         ? "Na tym rachunku nie ma jeszcze akcji. Dodaj zakup spółki z bazy."
                         : "Żadna spółka na tym rachunku nie pasuje do filtrów.")
                        .foregroundStyle(.secondary)
                }
                StockAllocationView(document: store.document, account: account)
            }
        }
        .sheet(item: $tradeDraft) { draft in
            let instrument = draft.instrument
            StockTradeEditor(trade: draft.trade, symbol: instrument.symbol,
                             account: account,
                             platforms: store.document.allStockPositions.flatMap {
                                 $0.platformHoldings.filter { !$0.id.isEmpty }.map(\.name)
                             },
                             salePlatforms: store.document.stockPosition(instrumentID: instrument.id,
                                                                         account: account)?.platformHoldings ?? []) { updated in
                guard store.upsertStockTrade(updated, instrumentID: instrument.id, account: account) else {
                    return false
                }
                // Show what was just saved, even if the filters would hide it.
                selectedID = instrument.id
                if !filter.matches(instrument) { filter = StockFilter() }
                return true
            }
        }
        .sheet(item: $pricedInstrument) { instrument in
            StockPriceEditor(instrument: instrument) { store.setManualStockPrice($0, for: instrument) }
        }
        .confirmationDialog("Usunąć transakcję?", isPresented: Binding(
            get: { tradePendingDeletion != nil },
            set: { if !$0 { tradePendingDeletion = nil } }
        )) {
            Button("Usuń transakcję", role: .destructive) {
                if let pending = tradePendingDeletion,
                   !store.removeStockTrade(id: pending.trade.id, instrumentID: pending.instrument.id,
                                           account: account) {
                    store.errorMessage = "Nie można usunąć zakupu: późniejsze sprzedaże przekroczyłyby liczbę akcji na tej platformie."
                }
                tradePendingDeletion = nil
            }
        } message: { Text("Transakcja zostanie usunięta tylko z tej pozycji na \(account.title).") }
    }

    private func option(_ instrument: StockInstrument) -> some View {
        let shares = store.document.stockPosition(instrumentID: instrument.id, account: account)?.remainingShares ?? 0
        return Text("\(instrument.symbol) · \(instrument.name) · \(StockShares.format(shares)) szt.")
            .tag(instrument.id)
    }

    /// Totals of the whole account; the filters only narrow the list of companies.
    @ViewBuilder private var totals: some View {
        let priced = store.document.allStockPositions.filter {
            $0.account == account && $0.remainingShares > 0 && $0.pricePerShareTenThousandthPLN > 0
        }
        let forecast = store.document.forecastAnnualDividendsCents(account: account)
        Text(priced.isEmpty ? "Brak wycenionych pozycji na \(account.title)"
             : "Wycenione na \(account.title): \(Money.format(priced.reduce(0) { $0 + $1.valueCents }))")
            .fontWeight(.semibold)
        if forecast > 0 {
            Label("Prognozowane dywidendy na \(account.title): ok. \(Money.format(forecast)) rocznie brutto (ekstrapolacja ostatnich 12 miesięcy, przed podatkiem)",
                  systemImage: "banknote")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func draft(_ kind: StockTradeKind, for instrument: StockInstrument) {
        tradeDraft = TradeDraft(instrument: instrument,
                                trade: StockTrade(id: UUID().uuidString, date: LoanDates.format(Date()),
                                                  kind: kind, quantityHundredMillionthShares: 0,
                                                  amountCents: 0))
    }

    private func details(_ instrument: StockInstrument) -> some View {
        let position = store.document.stockPosition(instrumentID: instrument.id, account: account)
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(instrument.name) · \(instrument.symbol)").font(.title2.bold())
                Text(account.title).foregroundStyle(.secondary)
                Text(stockClassification(instrument)).foregroundStyle(.secondary)
                if let mark = store.document.stockAllocationMarks()[instrument.id] { AllocationBadge(mark: mark) }
            }
            HStack(spacing: 18) {
                Text("Kupiono: \(StockShares.format(position?.boughtShares ?? 0))")
                Text("Sprzedano: \(StockShares.format(position?.soldShares ?? 0))")
                Text("Pozostało: \(StockShares.format(position?.remainingShares ?? 0))")
            }
            .font(.headline)
            Label(DividendFormat.detail(DividendAnalyzer.summary(for: instrument), instrument: instrument,
                                        heldValueCents: position?.valueCents ?? 0),
                  systemImage: "banknote")
                .font(.callout).foregroundStyle(.secondary)
            DividendYearsPanel(report: store.document.dividendReport(for: instrument, account: account),
                               instrument: instrument, account: account,
                               pays: DividendAnalyzer.summary(for: instrument)?.status == .pays)
            if let position, !position.platformHoldings.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Stan według platformy").font(.subheadline.bold())
                    ForEach(position.platformHoldings) { holding in
                        Text("\(holding.name): \(StockShares.format(holding.shares)) szt.")
                    }
                }
            }
            HStack {
                Text("Wspólny kurs: " + (instrument.pricePerShareTenThousandthPLN > 0
                                 ? StockDecimal.format(instrument.pricePerShareTenThousandthPLN) + " zł"
                                 : "brak") + " za 1 akcję")
                Spacer()
                Button("Wpisz kurs") { pricedInstrument = instrument }
            }
            StockQuoteLine(instrument: instrument)
            if let result = position?.financialResult {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Wynik finansowy w PLN").font(.subheadline.bold())
                    Text("Koszt pozostałych akcji: \(Money.format(result.remainingCostCents))")
                    Text("Wynik zrealizowany: \(Money.format(result.realizedProfitCents))")
                    if let unrealized = result.unrealizedProfitCents {
                        Text("Wynik niezrealizowany: \(Money.format(unrealized))")
                        if let total = result.totalProfitCents {
                            Text("Wynik łącznie: \(Money.format(total))").fontWeight(.semibold)
                        }
                    } else if position?.remainingShares ?? 0 > 0 {
                        Text("Wpisz kurs akcji w PLN, aby zobaczyć wynik niezrealizowany.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Text("Kurs i nazwa są wspólne dla wszystkich rachunków. Ilość i historia dotyczą tylko \(account.title). Koszt sprzedanych akcji liczymy średnią ważoną osobno dla platformy; wynik nie uwzględnia podatku, dywidend ani kosztów niewpisanych w kwotach transakcji.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Historia transakcji").font(.title3.bold())
                Spacer()
                Button { draft(.buy, for: instrument) } label: {
                    Label("Dodaj zakup", systemImage: "plus")
                }
                Button { draft(.sell, for: instrument) } label: {
                    Label("Dodaj sprzedaż", systemImage: "minus")
                }
            }
            ForEach((position?.trades ?? []).sorted { $0.date > $1.date }) { trade in
                HStack {
                    Text(trade.date).frame(width: 105, alignment: .leading)
                    Text(trade.kind.title).foregroundStyle(trade.kind == .buy ? .green : .orange)
                        .frame(width: 100, alignment: .leading)
                    Text(StockPosition.platformKey(trade.platform).isEmpty
                         ? "Nieokreślona" : (trade.platform ?? ""))
                        .frame(width: 130, alignment: .leading)
                    Text("\(StockShares.format(trade.quantityHundredMillionthShares)) szt.")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(stockMoneyInput(trade.amountCents) + " " + trade.effectiveCurrency.rawValue)
                        if trade.effectiveCurrency != .pln {
                            Text("= \(Money.format(trade.effectiveAmountPLNCents))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 165, alignment: .trailing)
                    Button { tradeDraft = TradeDraft(instrument: instrument, trade: trade) } label: {
                        Image(systemName: "pencil")
                    }
                    .accessibilityLabel("Edytuj \(trade.kind.title.lowercased()) z \(trade.date)")
                    Button(role: .destructive) {
                        tradePendingDeletion = TradeDeletion(instrument: instrument, trade: trade)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("Usuń \(trade.kind.title.lowercased()) z \(trade.date)")
                }
                .padding(12)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }
}
