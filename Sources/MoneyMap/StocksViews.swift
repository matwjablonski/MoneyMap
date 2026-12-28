import SwiftUI

func stockMoneyInput(_ cents: Int) -> String {
    String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

private let stockCountryLocale = Locale(identifier: "pl_PL")
private let stockCountryCodes = Locale.Region.isoRegions.map(\.identifier).sorted {
    let first = stockCountryLocale.localizedString(forRegionCode: $0) ?? $0
    let second = stockCountryLocale.localizedString(forRegionCode: $1) ?? $1
    return first.localizedStandardCompare(second) == .orderedAscending
}

func stockCountryName(_ code: String) -> String {
    stockCountryLocale.localizedString(forRegionCode: code) ?? code
}

func stockClassification(_ instrument: StockInstrument) -> String {
    let country = instrument.countryCode.map(stockCountryName) ?? "Kraj nieuzupełniony"
    return "\(country) · \(instrument.sector?.title ?? "Sektor nieuzupełniony")"
}

struct StockWorkspaceView: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case accounts = "Rachunki"
        case performance = "Wyniki"
        case catalog = "Baza akcji"

        var id: String { rawValue }
    }

    @EnvironmentObject private var store: BudgetStore
    @State private var tab: Tab = .accounts
    // Kept here so that switching tabs does not reset what was chosen in them.
    /// Nil means all accounts together.
    @State private var account: StockAccount? = .ike
    @State private var selectedID = ""
    @State private var accountFilter = StockFilter()
    @State private var catalogFilter = StockFilter()
    @StateObject private var performance = PerformanceModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Akcje giełdowe").font(.largeTitle.bold())
                    Text(tab == .catalog ? "Wszystkie spółki i fundusze, wspólne dla rachunków"
                         : tab == .performance ? "Stopa zwrotu portfela na tle benchmarków"
                         : account == nil ? "Statystyki wszystkich rachunków razem"
                         : "Twoje pozycje i transakcje na wybranym rachunku")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await store.refreshStockPrices() }
                } label: {
                    Label("Pobierz kursy akcji", systemImage: "arrow.clockwise")
                }
                .disabled(store.document.allStockInstruments.isEmpty || store.isRefreshingStockPrices)
            }
            Picker("Widok akcji", selection: $tab) {
                ForEach(Tab.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 420)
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
            switch tab {
            case .accounts:
                accountPicker
                if let account {
                    StockAccountView(account: account, selectedID: $selectedID, filter: $accountFilter)
                } else {
                    StockCombinedView()
                }
            case .performance:
                accountPicker
                PerformanceView(model: performance, account: account)
            case .catalog:
                StockCatalogView(filter: $catalogFilter)
            }
        }
    }

    private var accountPicker: some View {
        Picker("Rachunek", selection: $account) {
            Text("Wszystkie").tag(nil as StockAccount?)
            ForEach(StockAccount.allCases) { item in
                Text(item.title).tag(Optional(item))
            }
        }
        .pickerStyle(.segmented).frame(width: 540)
    }
}

struct StockFilterBar: View {
    /// The unfiltered list: only classifications present in it are offered.
    let instruments: [StockInstrument]
    @Binding var filter: StockFilter

    private var countries: [String] {
        var codes = Set(instruments.compactMap(\.countryCode))
        // A chosen value stays listed even when no company has it any more.
        if case .value(let code) = filter.country { codes.insert(code) }
        return codes.sorted {
            stockCountryName($0).localizedStandardCompare(stockCountryName($1)) == .orderedAscending
        }
    }
    private var sectors: [StockSector] {
        var present = Set(instruments.compactMap(\.sector))
        if case .value(let sector) = filter.sector { present.insert(sector) }
        return StockSector.allCases.filter(present.contains)
    }

    var body: some View {
        HStack(spacing: 16) {
            Picker("Kraj", selection: $filter.country) {
                Text("Wszystkie").tag(StockFilterChoice<String>.all)
                ForEach(countries, id: \.self) { code in
                    Text(stockCountryName(code)).tag(StockFilterChoice.value(code))
                }
                if filter.country == .missing || instruments.contains(where: { $0.countryCode == nil }) {
                    Text("Nieuzupełniony").tag(StockFilterChoice<String>.missing)
                }
            }
            .frame(maxWidth: 260)
            Picker("Sektor", selection: $filter.sector) {
                Text("Wszystkie").tag(StockFilterChoice<StockSector>.all)
                ForEach(sectors) { sector in
                    Text(sector.title).tag(StockFilterChoice.value(sector))
                }
                if filter.sector == .missing || instruments.contains(where: { $0.sector == nil }) {
                    Text("Nieuzupełniony").tag(StockFilterChoice<StockSector>.missing)
                }
            }
            .frame(maxWidth: 320)
            if filter != StockFilter() {
                Button("Wyczyść filtry") { filter = StockFilter() }
            }
        }
    }
}

struct StockQuoteLine: View {
    let instrument: StockInstrument

    var body: some View {
        if let quotePrice = instrument.quotePriceTenThousandthCurrencyUnits,
           let quoteCurrency = instrument.quoteCurrency,
           let timestamp = instrument.quoteTimestamp {
            let isPence = quoteCurrency == .gbpPence
            let pounds = isPence
                ? MetalUnits.rounded(Decimal(quotePrice) / 100).map(StockDecimal.format) : nil
            Text("Yahoo Finance: \(StockDecimal.format(quotePrice)) \(isPence ? "GBp" : quoteCurrency.rawValue) za akcję\(pounds.map { " = \($0) GBP" } ?? "") · \(timestamp)\(instrument.quoteExchange.map { " · \($0)" } ?? "")\(instrument.exchangeRateDate.map { " · kurs NBP z \($0)" } ?? "")")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

extension BudgetStore {
    /// A price typed by hand replaces the downloaded quote.
    func setManualStockPrice(_ price: Int, for instrument: StockInstrument) -> Bool {
        // The caller may hold a copy from before the sheet opened; dividends can arrive in the meantime.
        guard var updated = document.allStockInstruments.first(where: { $0.id == instrument.id }) else { return false }
        updated.pricePerShareTenThousandthPLN = price
        updated.clearQuoteDetails()
        return upsertStockInstrument(updated)
    }
}

struct StockInstrumentEditor: View {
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
            Text("Akcja trafi do wspólnej bazy, a na rachunku pojawi się po pierwszym zakupie. Dla AAPL symbol notowań może pozostać pusty; dla giełdy warszawskiej wpisz np. CDR.WA. Zmiana tickera wyczyści wspólny kurs, ale zachowa transakcje każdego rachunku.")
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

struct StockTradeEditor: View {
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
    @State private var fee: String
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
        _fee = State(initialValue: trade.feeCents.map(stockMoneyInput) ?? "")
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
                TextField("Prowizja (\(currency.rawValue), opcjonalnie)", text: $fee)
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
            Text("Liczba akcji może mieć do 8 miejsc po przecinku. GBP oznacza funty, a GBp pensy (100 GBp = 1 GBP). Przy EUR, USD, GBP i GBp możesz pobrać orientacyjny kurs NBP albo wpisać rzeczywistą kwotę w PLN z platformy. Sprzedaż dotyczy jednej platformy. Prowizja jest częścią wpisanej kwoty; służy tylko do sumy kosztów.")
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
                    let feeText = fee.trimmingCharacters(in: .whitespacesAndNewlines)
                    let feeCents = feeText.isEmpty ? nil : Money.parse(feeText)
                    if !feeText.isEmpty && feeCents == nil {
                        error = "Prowizja musi być kwotą, np. 5,00."
                        return
                    }
                    trade.feeCents = feeCents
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

struct StockPriceEditor: View {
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
