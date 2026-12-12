import SwiftUI

private func stockMoneyInput(_ cents: Int) -> String {
    String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

private let stockCountryLocale = Locale(identifier: "pl_PL")
private let stockCountryCodes = Locale.Region.isoRegions.map(\.identifier).sorted {
    let first = stockCountryLocale.localizedString(forRegionCode: $0) ?? $0
    let second = stockCountryLocale.localizedString(forRegionCode: $1) ?? $1
    return first.localizedStandardCompare(second) == .orderedAscending
}

private func stockClassification(_ instrument: StockInstrument) -> String {
    let country = instrument.countryCode.flatMap {
        stockCountryLocale.localizedString(forRegionCode: $0)
    } ?? "Kraj nieuzupełniony"
    return "\(country) · \(instrument.sector?.title ?? "Sektor nieuzupełniony")"
}

struct StockWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var account: StockAccount = .ike
    @State private var selectedID = ""
    @State private var editedInstrument: StockInstrument?
    @State private var editedTrade: StockTrade?
    @State private var editingPrice = false
    @State private var tradePendingDeletion: StockTrade?
    @State private var instrumentPendingDeletion = false

    private var instruments: [StockInstrument] {
        store.document.allStockInstruments
            .sorted { $0.symbol < $1.symbol }
    }
    private var selected: StockInstrument? {
        instruments.first(where: { $0.id == selectedID }) ?? instruments.first
    }
    private var pricedTotal: Int {
        store.document.allStockPositions.filter { $0.account == account && $0.remainingShares > 0
            && $0.pricePerShareTenThousandthPLN > 0 }.reduce(0) { $0 + $1.valueCents }
    }
    private var dividendForecast: Int {
        store.document.forecastAnnualDividendsCents(account: account)
    }
    private var hasPricedPositions: Bool {
        store.document.allStockPositions.contains { $0.account == account && $0.remainingShares > 0
            && $0.pricePerShareTenThousandthPLN > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Akcje giełdowe").font(.largeTitle.bold())
                    Text("Wspólna baza akcji · osobne ilości i transakcje na każdym rachunku")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await store.refreshStockPrices() }
                } label: {
                    Label("Pobierz kursy akcji", systemImage: "arrow.clockwise")
                }
                .disabled(instruments.isEmpty || store.isRefreshingStockPrices)
                Button { editedInstrument = StockInstrument(id: UUID().uuidString, symbol: "",
                                                             name: "", pricePerShareTenThousandthPLN: 0) } label: {
                    Label("Dodaj do bazy", systemImage: "plus")
                }
            }
            Picker("Rachunek", selection: $account) {
                ForEach(StockAccount.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented).frame(width: 440)
            HStack {
                Text("\(instruments.count) akcji we wspólnej bazie · \(account.title)")
                Spacer()
                Text(hasPricedPositions ? "Wycenione: \(Money.format(pricedTotal))" : "Brak wycenionych pozycji")
                    .fontWeight(.semibold)
            }
            .foregroundStyle(.secondary)
            if dividendForecast > 0 {
                Label("Prognozowane dywidendy na \(account.title): ok. \(Money.format(dividendForecast)) rocznie brutto (ekstrapolacja ostatnich 12 miesięcy, przed podatkiem)",
                      systemImage: "banknote")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let progress = store.stockPriceProgress {
                HStack { ProgressView().controlSize(.small); Text(progress) }
                    .foregroundStyle(.secondary)
            }
            ForEach(store.stockPriceErrors.keys.sorted(), id: \.self) { id in
                if let message = store.stockPriceErrors[id] {
                    let symbol = store.document.allStockInstruments.first(where: { $0.id == id })?.symbol ?? id
                    Label("\(symbol): \(message)", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            if instruments.isEmpty {
                ContentUnavailableView("Baza akcji jest pusta", systemImage: "chart.line.uptrend.xyaxis",
                                       description: Text("Dodaj spółkę lub fundusz raz, a pojawi się na IKE, IKZE i rachunku zwykłym."))
            } else {
                StockAllocationView(document: store.document, account: account)
                positionList
                if let instrument = selected { details(instrument) }
            }
        }
        .sheet(item: $editedInstrument) { instrument in
            StockInstrumentEditor(instrument: instrument) { updated in
                let saved = store.upsertStockInstrument(updated)
                if saved { selectedID = updated.id }
                return saved
            }
        }
        .sheet(item: $editedTrade) { trade in
            if let instrument = selected {
                StockTradeEditor(trade: trade, symbol: instrument.symbol,
                                 account: account,
                                 platforms: store.document.allStockPositions.flatMap {
                                     $0.platformHoldings.filter { !$0.id.isEmpty }.map(\.name)
                                 },
                                 salePlatforms: store.document.stockPosition(instrumentID: instrument.id,
                                                                             account: account)?.platformHoldings ?? []) { updated in
                    store.upsertStockTrade(updated, instrumentID: instrument.id, account: account)
                }
            }
        }
        .sheet(isPresented: $editingPrice) {
            if let instrument = selected {
                StockPriceEditor(instrument: instrument) { price in
                    var updated = instrument
                    updated.pricePerShareTenThousandthPLN = price
                    updated.clearQuoteDetails()
                    return store.upsertStockInstrument(updated)
                }
            }
        }
        .confirmationDialog("Usunąć transakcję?", isPresented: Binding(
            get: { tradePendingDeletion != nil },
            set: { if !$0 { tradePendingDeletion = nil } }
        )) {
            Button("Usuń transakcję", role: .destructive) {
                if let instrument = selected, let trade = tradePendingDeletion,
                   !store.removeStockTrade(id: trade.id, instrumentID: instrument.id, account: account) {
                    store.errorMessage = "Nie można usunąć zakupu: późniejsze sprzedaże przekroczyłyby liczbę akcji na tej platformie."
                }
                tradePendingDeletion = nil
            }
        } message: { Text("Transakcja zostanie usunięta tylko z tej pozycji na \(account.title).") }
        .confirmationDialog("Usunąć akcję ze wspólnej bazy?", isPresented: $instrumentPendingDeletion) {
            Button("Usuń akcję i historię wszystkich rachunków", role: .destructive) {
                if let instrument = selected { store.removeStockInstrument(id: instrument.id) }
                selectedID = ""
            }
        } message: { Text("Zostaną usunięte transakcje tej akcji na IKE, IKZE i rachunku zwykłym.") }
    }

    private var positionList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Wspólna baza · stan na \(account.title)").font(.title3.bold())
            ForEach(instruments) { instrument in
                let position = store.document.stockPosition(instrumentID: instrument.id, account: account)
                let shares = position?.remainingShares ?? 0
                Button { selectedID = instrument.id } label: {
                    HStack {
                        Text(instrument.symbol).fontWeight(.semibold).frame(width: 90, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(instrument.name)
                            Text(stockClassification(instrument))
                                .font(.caption).foregroundStyle(.secondary)
                            if let dividend = DividendAnalyzer.summary(for: instrument) {
                                HStack(spacing: 4) {
                                    Image(systemName: dividend.status == .none ? "minus.circle" : "banknote")
                                        .foregroundStyle(DividendFormat.color(for: dividend.status))
                                    Text(dividend.badgeText).foregroundStyle(.secondary)
                                }
                                .font(.caption)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(StockShares.format(shares)) szt.")
                            .monospacedDigit().frame(width: 130, alignment: .trailing)
                        Text(instrument.pricePerShareTenThousandthPLN > 0
                             ? Money.format(position?.valueCents ?? 0) : "Brak kursu")
                            .monospacedDigit().frame(width: 140, alignment: .trailing)
                    }
                    .padding(12)
                    .background(instrument.id == selected?.id ? Color.accentColor.opacity(0.16)
                                : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(instrument.name), \(instrument.symbol), \(stockClassification(instrument)), \(StockShares.format(shares)) akcji na \(account.title), \(instrument.pricePerShareTenThousandthPLN > 0 ? Money.format(position?.valueCents ?? 0) : "brak kursu")")
            }
        }
    }

    private func details(_ instrument: StockInstrument) -> some View {
        let position = store.document.stockPosition(instrumentID: instrument.id, account: account)
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(instrument.name) · \(instrument.symbol)").font(.title2.bold())
                    Text(account.title).foregroundStyle(.secondary)
                    Text(stockClassification(instrument)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Edytuj akcję") { editedInstrument = instrument }
                Button(role: .destructive) { instrumentPendingDeletion = true } label: {
                    Label("Usuń z bazy", systemImage: "trash")
                }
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
                Button("Wpisz kurs") { editingPrice = true }
            }
            if let quotePrice = instrument.quotePriceTenThousandthCurrencyUnits,
               let quoteCurrency = instrument.quoteCurrency,
               let timestamp = instrument.quoteTimestamp {
                let isPence = quoteCurrency == .gbpPence
                let pounds = isPence
                    ? MetalUnits.rounded(Decimal(quotePrice) / 100).map(StockDecimal.format) : nil
                Text("Yahoo Finance: \(StockDecimal.format(quotePrice)) \(isPence ? "GBp" : quoteCurrency.rawValue) za akcję\(pounds.map { " = \($0) GBP" } ?? "") · \(timestamp)\(instrument.quoteExchange.map { " · \($0)" } ?? "")\(instrument.exchangeRateDate.map { " · kurs NBP z \($0)" } ?? "")")
                    .font(.caption).foregroundStyle(.secondary)
            }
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
                Button { editedTrade = StockTrade(id: UUID().uuidString, date: LoanDates.format(Date()),
                                                  kind: .buy, quantityHundredMillionthShares: 0,
                                                  amountCents: 0) } label: {
                    Label("Dodaj zakup", systemImage: "plus")
                }
                Button { editedTrade = StockTrade(id: UUID().uuidString, date: LoanDates.format(Date()),
                                                  kind: .sell, quantityHundredMillionthShares: 0,
                                                  amountCents: 0) } label: {
                    Label("Dodaj sprzedaż", systemImage: "minus")
                }
            }
            if position?.trades.isEmpty != false {
                Text("Brak transakcji.").foregroundStyle(.secondary)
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
                    Button { editedTrade = trade } label: { Image(systemName: "pencil") }
                        .accessibilityLabel("Edytuj \(trade.kind.title.lowercased()) z \(trade.date)")
                    Button(role: .destructive) { tradePendingDeletion = trade } label: {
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

private struct StockInstrumentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var instrument: StockInstrument
    @State private var error: String?
    let onSave: (StockInstrument) -> Bool

    init(instrument: StockInstrument, onSave: @escaping (StockInstrument) -> Bool) {
        _instrument = State(initialValue: instrument)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Akcja we wspólnej bazie").font(.title2.bold())
            Form {
                TextField("Ticker", text: $instrument.symbol)
                TextField("Nazwa spółki lub funduszu", text: $instrument.name)
                Picker("Kraj pochodzenia", selection: $instrument.countryCode) {
                    Text("Wybierz kraj").tag(nil as String?)
                    ForEach(stockCountryCodes, id: \.self) { code in
                        Text(stockCountryLocale.localizedString(forRegionCode: code) ?? code)
                            .tag(Optional(code))
                    }
                }
                Picker("Sektor", selection: $instrument.sector) {
                    Text("Wybierz sektor").tag(nil as StockSector?)
                    ForEach(StockSector.allCases) { sector in
                        Text(sector.title).tag(Optional(sector))
                    }
                }
                TextField("Symbol notowań (opcjonalnie)", text: Binding(
                    get: { instrument.quoteSymbol ?? "" },
                    set: { instrument.quoteSymbol = $0.isEmpty ? nil : $0 }
                ))
            }
            Text("Akcja pojawi się na IKE, IKZE i rachunku zwykłym. Dla AAPL symbol notowań może pozostać pusty; dla giełdy warszawskiej wpisz np. CDR.WA. Zmiana tickera wyczyści wspólny kurs, ale zachowa transakcje każdego rachunku.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard instrument.countryCode != nil, instrument.sector != nil else {
                        error = "Wybierz kraj pochodzenia i sektor akcji."
                        return
                    }
                    guard onSave(instrument) else {
                        error = "Podaj nazwę i unikalny ticker we wspólnej bazie."
                        return
                    }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 500)
    }
}

private struct StockTradeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var trade: StockTrade
    @State private var date: Date
    @State private var quantity: String
    @State private var amount: String
    @State private var currency: StockCurrency
    @State private var amountPLN: String
    @State private var isFetchingFX = false
    @State private var fxInfo: String?
    @State private var autoFilledAmountPLN: String?
    @State private var platform: String
    @State private var error: String?
    let symbol: String
    let account: StockAccount
    let platforms: [String]
    let salePlatforms: [StockPlatformHolding]
    let fxRateClient: any StockFXRateFetching
    let onSave: (StockTrade) -> Bool

    init(trade: StockTrade, symbol: String, account: StockAccount,
         platforms: [String], salePlatforms: [StockPlatformHolding],
         fxRateClient: any StockFXRateFetching = NBPStockFXClient(),
         onSave: @escaping (StockTrade) -> Bool) {
        _trade = State(initialValue: trade)
        _date = State(initialValue: LoanDates.parse(trade.date))
        _quantity = State(initialValue: trade.quantityHundredMillionthShares == 0 ? ""
                          : StockShares.format(trade.quantityHundredMillionthShares))
        _amount = State(initialValue: trade.quantityHundredMillionthShares == 0 ? ""
                        : stockMoneyInput(trade.amountCents))
        _currency = State(initialValue: trade.effectiveCurrency)
        _amountPLN = State(initialValue: trade.quantityHundredMillionthShares == 0 ? ""
                           : (trade.amountPLNCents.map(stockMoneyInput) ?? ""))
        _platform = State(initialValue: trade.kind == .buy ? (trade.platform ?? "")
                          : (trade.quantityHundredMillionthShares == 0 ? "not-selected"
                             : StockPosition.platformKey(trade.platform)))
        self.symbol = symbol
        self.account = account
        self.platforms = Array(Set(platforms + ["Bossa", "Revolut", "XTB"])).sorted()
        self.salePlatforms = salePlatforms
        self.fxRateClient = fxRateClient
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("\(trade.kind.title) \(symbol) · \(account.title)").font(.title2.bold())
            Form {
                DatePicker("Data", selection: $date, displayedComponents: .date)
                if trade.kind == .buy {
                    HStack {
                        TextField("Platforma", text: $platform)
                        Menu("Wybierz") {
                            ForEach(platforms, id: \.self) { name in
                                Button(name) { platform = name }
                            }
                        }
                    }
                } else {
                    Picker("Platforma sprzedaży", selection: $platform) {
                        Text("Wybierz platformę").tag("not-selected")
                        ForEach(salePlatforms) { holding in
                            Text(holding.name).tag(holding.id)
                        }
                    }
                }
                TextField("Liczba akcji", text: $quantity)
                Picker("Waluta transakcji", selection: $currency) {
                    ForEach(StockCurrency.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                TextField(trade.kind == .buy ? "Wydana kwota (\(currency.rawValue))"
                          : "Otrzymana kwota (\(currency.rawValue))",
                          text: $amount)
                if currency != .pln {
                    TextField(trade.kind == .buy ? "Rzeczywisty koszt w PLN"
                              : "Rzeczywisty wpływ w PLN", text: $amountPLN)
                    HStack {
                        Button("Przelicz po kursie NBP") {
                            Task { await fetchFXRate() }
                        }
                        .disabled(isFetchingFX)
                        if isFetchingFX { ProgressView().controlSize(.small) }
                    }
                }
            }
            if let fxInfo { Text(fxInfo).font(.caption).foregroundStyle(.secondary) }
            Text("Liczba akcji może mieć do 8 miejsc po przecinku. GBP oznacza funty, a GBp pensy (100 GBp = 1 GBP). Przy EUR, USD, GBP i GBp możesz pobrać orientacyjny kurs NBP albo wpisać rzeczywistą kwotę w PLN z platformy. Sprzedaż dotyczy jednej platformy.")
                .font(.caption).foregroundStyle(.secondary)
            .onChange(of: date) { _, _ in invalidateFetchedFX() }
            .onChange(of: currency) { _, _ in invalidateFetchedFX() }
            .onChange(of: amount) { _, _ in invalidateFetchedFX() }
            .onChange(of: amountPLN) { _, newValue in
                if autoFilledAmountPLN != nil && newValue != autoFilledAmountPLN {
                    autoFilledAmountPLN = nil
                    fxInfo = nil
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let units = StockShares.parse(quantity), units > 0,
                          let cents = Money.parse(amount) else {
                        error = "Podaj dodatnią liczbę akcji i kwotę transakcji."
                        return
                    }
                    let plnCents: Int?
                    if currency == .pln {
                        plnCents = nil
                    } else {
                        guard let parsed = Money.parse(amountPLN) else {
                            error = "Podaj rzeczywistą równowartość transakcji w PLN."
                            return
                        }
                        plnCents = parsed
                    }
                    let chosenPlatform = platform.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trade.kind == .buy && chosenPlatform.isEmpty {
                        error = "Podaj platformę, na której kupiono akcje."
                        return
                    }
                    let saleHolding = salePlatforms.first { $0.id == chosenPlatform }
                    if trade.kind == .sell && saleHolding == nil {
                        error = "Wybierz platformę, na której posiadasz akcje."
                        return
                    }
                    trade.date = LoanDates.format(date)
                    trade.quantityHundredMillionthShares = units
                    trade.amountCents = cents
                    trade.currency = currency
                    trade.amountPLNCents = plnCents
                    trade.platform = trade.kind == .sell
                        ? (saleHolding?.id.isEmpty == true ? nil : saleHolding?.name)
                        : chosenPlatform
                    guard onSave(trade) else {
                        error = "Brakuje akcji na tej platformie w wybranym dniu lub zmiana unieważnia późniejsze sprzedaże."
                        return
                    }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 500)
    }

    private func invalidateFetchedFX() {
        if amountPLN == autoFilledAmountPLN { amountPLN = "" }
        autoFilledAmountPLN = nil
        fxInfo = nil
    }

    @MainActor private func fetchFXRate() async {
        guard let foreignCents = Money.parse(amount) else {
            error = "Podaj kwotę transakcji przed przeliczeniem."
            return
        }
        let requestedDate = date
        let requestedCurrency = currency
        let requestedAmount = amount
        let previousPLN = amountPLN
        isFetchingFX = true
        error = nil
        defer { isFetchingFX = false }
        do {
            let quote = try await fxRateClient.fetchRate(currency: requestedCurrency, on: requestedDate)
            guard date == requestedDate, currency == requestedCurrency,
                  amount == requestedAmount, amountPLN == previousPLN else { return }
            guard let converted = quote.convertedCents(foreignCents) else {
                error = "Kwota po przeliczeniu jest zbyt duża."
                return
            }
            let convertedText = stockMoneyInput(converted)
            amountPLN = convertedText
            autoFilledAmountPLN = convertedText
            let ratePerEnteredUnit = quote.currency == .gbpPence
                ? quote.plnPerUnit / 100 : quote.plnPerUnit
            fxInfo = "Kurs średni NBP: 1 \(quote.currency.rawValue) = \(NSDecimalNumber(decimal: ratePerEnteredUnit).stringValue.replacingOccurrences(of: ".", with: ",")) PLN; tabela z \(quote.effectiveDate). Sprawdź rzeczywisty koszt na platformie."
        } catch let failure {
            error = failure.localizedDescription
        }
    }
}

private struct StockPriceEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var price: String
    @State private var error: String?
    let instrument: StockInstrument
    let onSave: (Int) -> Bool

    init(instrument: StockInstrument, onSave: @escaping (Int) -> Bool) {
        self.instrument = instrument
        _price = State(initialValue: instrument.pricePerShareTenThousandthPLN == 0 ? ""
                       : StockDecimal.format(instrument.pricePerShareTenThousandthPLN))
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Wspólny kurs \(instrument.symbol)").font(.title2.bold())
            TextField("Cena za 1 akcję (PLN)", text: $price)
            Text("Kurs wpisujesz ręcznie z dokładnością do 4 miejsc po przecinku. Zmieni wycenę na wszystkich rachunkach.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let units = StockDecimal.parse(price), units > 0, onSave(units) else {
                        error = "Podaj dodatnią cenę za jedną akcję."
                        return
                    }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 460)
    }
}
