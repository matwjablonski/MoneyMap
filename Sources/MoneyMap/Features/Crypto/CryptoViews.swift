import SwiftUI

private func cryptoMoneyInput(_ cents: Int) -> String {
    String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

struct CryptoWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var selectedID = ""
    @State private var editedAsset: CryptoAsset?
    @State private var editedTrade: CryptoTrade?
    @State private var editedHolding: CryptoHolding?
    @State private var editingPrice = false
    @State private var allocating = false
    @State private var tradePendingDeletion: CryptoTrade?
    @State private var holdingPendingDeletion: CryptoHolding?
    @State private var assetPendingDeletion = false

    private var assets: [CryptoAsset] { store.document.allCryptoAssets }
    private var selected: CryptoAsset? { assets.first(where: { $0.id == selectedID }) ?? assets.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Kryptowaluty").font(.largeTitle.bold())
                    Text("Zakupy, sprzedaże, miejsca przechowywania i kursy Coinbase lub ręczne")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { editedAsset = CryptoAsset(id: UUID().uuidString, symbol: "", name: "",
                                                   trades: [], holdings: [], pricePerUnitPLNUnits: 0) } label: {
                    Label("Dodaj kryptowalutę", systemImage: "plus")
                }
            }
            if let asset = selected {
                HStack {
                    Picker("Kryptowaluta", selection: Binding(
                        get: { asset.id }, set: { selectedID = $0 }
                    )) {
                        ForEach(assets) { item in
                            Text("\(item.name) (\(item.symbol))").tag(item.id)
                        }
                    }
                    .frame(maxWidth: 350)
                    Button("Edytuj") { editedAsset = asset }
                    Button(role: .destructive) { assetPendingDeletion = true } label: {
                        Label("Usuń kryptowalutę", systemImage: "trash")
                    }
                }
                HStack(spacing: 14) {
                    metric("Kupiono", CryptoQuantity.format(asset.boughtUnits), asset.symbol)
                    metric("Sprzedano", CryptoQuantity.format(asset.soldUnits), asset.symbol)
                    metric("Pozostało", CryptoQuantity.format(asset.remainingUnits), asset.symbol)
                    metric("Wycena", asset.pricePerUnitPLNUnits > 0 ? Money.format(asset.valueCents) : "Brak kursu", "")
                }
                Text("W miejscach: \(CryptoQuantity.format(asset.heldUnits)) \(asset.symbol) · Nieprzypisane: \(CryptoQuantity.format(asset.unallocatedUnits)) \(asset.symbol)")
                    .foregroundStyle(.secondary)
                HStack {
                    Text("Kurs: \(asset.pricePerUnitPLNUnits > 0 ? CryptoQuantity.format(asset.pricePerUnitPLNUnits) + " zł" : "brak") za 1 \(asset.symbol)")
                    Spacer()
                    Button("Pobierz kurs Coinbase") {
                        Task { await store.refreshCryptoPrice(id: asset.id) }
                    }
                    .disabled(store.refreshingCryptoIDs.contains(asset.id))
                    Button("Wpisz kurs") { editingPrice = true }
                }
                Text(quoteDescription(asset)).font(.caption).foregroundStyle(.secondary)
                if store.refreshingCryptoIDs.contains(asset.id) {
                    ProgressView("Pobieranie kursu \(asset.symbol)…")
                }
                if let error = store.cryptoPriceErrors[asset.id] {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                Text("Wycena jest orientacyjna. Kwoty zakupów i sprzedaży zapisujemy osobno; ekran nie wylicza podatku ani zrealizowanego wyniku.")
                    .font(.caption).foregroundStyle(.secondary)
                holdingPanel(asset)
                tradePanel(asset)
            } else {
                ContentUnavailableView("Brak kryptowalut", systemImage: "bitcoinsign.circle",
                                       description: Text("Dodaj pierwszą walutę, aby zapisywać zakupy, sprzedaże i miejsca przechowywania."))
            }
        }
        .sheet(item: $editedAsset) { asset in
            CryptoAssetEditor(asset: asset) { updated in
                let saved = store.upsertCryptoAsset(updated)
                if saved { selectedID = updated.id }
                return saved
            }
        }
        .sheet(item: $editedTrade) { trade in
            if let asset = selected {
                CryptoTradeEditor(trade: trade, symbol: asset.symbol,
                                  holdings: asset.holdings,
                                  isNew: !asset.trades.contains(where: { $0.id == trade.id })) { updated in
                    store.updateCryptoAsset(id: asset.id) { $0.upsertTrade(updated) }
                }
            }
        }
        .sheet(item: $editedHolding) { holding in
            if let asset = selected {
                CryptoHoldingEditor(holding: holding) { updated in
                    store.updateCryptoAsset(id: asset.id) { $0.upsertHolding(updated) }
                }
            }
        }
        .sheet(isPresented: $editingPrice) {
            if let asset = selected {
                CryptoPriceEditor(priceUnits: asset.pricePerUnitPLNUnits, symbol: asset.symbol) { price in
                    store.setCryptoPrice(id: asset.id, priceUnits: price)
                }
            }
        }
        .sheet(isPresented: $allocating) {
            if let asset = selected {
                CryptoAllocationEditor(asset: asset) { amounts in
                    store.updateCryptoAsset(id: asset.id) { $0.setAllocations(amounts) }
                }
            }
        }
        .confirmationDialog("Usunąć transakcję?", isPresented: Binding(
            get: { tradePendingDeletion != nil },
            set: { if !$0 { tradePendingDeletion = nil } }
        )) {
            Button("Usuń transakcję", role: .destructive) {
                if let asset = selected, let trade = tradePendingDeletion,
                   !store.updateCryptoAsset(id: asset.id, { $0.removeTrade(id: trade.id) }) {
                    store.errorMessage = "Nie można usunąć transakcji: późniejsze sprzedaże przekroczyłyby posiadaną ilość albo ilość w miejscach byłaby zbyt duża."
                }
                tradePendingDeletion = nil
            }
        } message: { Text("Ilość i przydziały miejsc zostaną przeliczone po usunięciu transakcji.") }
        .confirmationDialog("Usunąć miejsce przechowywania?", isPresented: Binding(
            get: { holdingPendingDeletion != nil },
            set: { if !$0 { holdingPendingDeletion = nil } }
        )) {
            Button("Usuń miejsce", role: .destructive) {
                if let asset = selected, let holding = holdingPendingDeletion {
                    _ = store.updateCryptoAsset(id: asset.id) { $0.removeHolding(id: holding.id) }
                }
                holdingPendingDeletion = nil
            }
        } message: { Text("Ilość z tego miejsca stanie się nieprzypisana. Historia transakcji pozostanie bez zmian.") }
        .confirmationDialog("Usunąć kryptowalutę?", isPresented: $assetPendingDeletion) {
            Button("Usuń walutę i jej historię", role: .destructive) {
                if let asset = selected { store.removeCryptoAsset(id: asset.id) }
                selectedID = ""
            }
        } message: { Text("Zostaną usunięte zakupy, sprzedaże, miejsca i kurs tej waluty.") }
        .task(id: selected.map { "\($0.id):\($0.symbol)" }) {
            if let id = selected?.id { await store.refreshCryptoPriceIfNeeded(id: id) }
        }
    }

    private func quoteDescription(_ asset: CryptoAsset) -> String {
        switch asset.quoteSource {
        case .coinbase:
            if let timestamp = asset.quoteFetchedAt,
               let date = ISO8601DateFormatter().date(from: timestamp) {
                return "Coinbase · pobrano \(date.formatted(.dateTime.day().month().year().hour().minute().locale(Locale(identifier: "pl_PL")))) · kurs może różnić się od ceny transakcyjnej."
            }
            return "Coinbase · czas pobrania nieznany · kurs może różnić się od ceny transakcyjnej."
        case .manual:
            return "Kurs wpisany ręcznie. Automatyczne odświeżanie jest wyłączone; przycisk pobierania przełączy z powrotem na Coinbase."
        case nil:
            return asset.pricePerUnitPLNUnits > 0
                ? "Kurs ze starszego zapisu. Użyj przycisku, aby pobrać notowanie Coinbase."
                : "Brak kursu. Aplikacja spróbuje pobrać notowanie Coinbase; nieobsługiwany symbol można wycenić ręcznie."
        }
    }

    private func metric(_ title: String, _ amount: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(amount + (unit.isEmpty ? "" : " \(unit)"))
                .font(.title3.bold()).minimumScaleFactor(0.65).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private func holdingPanel(_ asset: CryptoAsset) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Miejsca przechowywania").font(.title3.bold())
                Spacer()
                Button("Rozdziel ilość") { allocating = true }
                    .disabled(asset.remainingUnits == 0 || asset.holdings.isEmpty)
                Button { editedHolding = CryptoHolding(id: UUID().uuidString, name: "", quantityUnits: 0) } label: {
                    Label("Dodaj miejsce", systemImage: "plus")
                }
            }
            ForEach(asset.holdings) { holding in
                HStack {
                    Text(holding.name).frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(CryptoQuantity.format(holding.quantityUnits)) \(asset.symbol)")
                        .monospacedDigit()
                    Button { editedHolding = holding } label: { Image(systemName: "pencil") }
                        .accessibilityLabel("Edytuj miejsce \(holding.name)")
                    Button(role: .destructive) { holdingPendingDeletion = holding } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("Usuń miejsce \(holding.name)")
                }
                .padding(12)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
            }
            if asset.unallocatedUnits > 0 {
                HStack {
                    Text("Nieprzypisane").fontWeight(.medium)
                    Spacer()
                    Text("\(CryptoQuantity.format(asset.unallocatedUnits)) \(asset.symbol)")
                }
                .padding(12)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func tradePanel(_ asset: CryptoAsset) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Historia transakcji").font(.title3.bold())
                Spacer()
                Button { editedTrade = CryptoTrade(id: UUID().uuidString, date: LoanDates.format(Date()),
                                                   kind: .buy, quantityUnits: 0, amountCents: 0) } label: {
                    Label("Dodaj zakup", systemImage: "plus")
                }
                Button { editedTrade = CryptoTrade(id: UUID().uuidString, date: LoanDates.format(Date()),
                                                   kind: .sell, quantityUnits: 0, amountCents: 0) } label: {
                    Label("Dodaj sprzedaż", systemImage: "minus")
                }
            }
            if asset.trades.isEmpty {
                Text("Brak transakcji.").foregroundStyle(.secondary)
            }
            ForEach(asset.trades.sorted { $0.date > $1.date }) { trade in
                HStack {
                    Text(trade.date).frame(width: 105, alignment: .leading)
                    Text(trade.kind.title).foregroundStyle(trade.kind == .buy ? .green : .orange)
                        .frame(width: 90, alignment: .leading)
                    if trade.kind == .sell {
                        Text(trade.sourceHoldingID.flatMap { source in
                            asset.holdings.first(where: { $0.id == source })?.name
                        } ?? (trade.sourceHoldingID == nil ? "Nieprzypisane" : "Usunięte miejsce"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("\(CryptoQuantity.format(trade.quantityUnits)) \(asset.symbol)")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Text(Money.format(trade.amountCents)).frame(width: 130, alignment: .trailing)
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
    }
}

private struct CryptoAssetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var asset: CryptoAsset
    @State private var error: String?
    let onSave: (CryptoAsset) -> Bool

    init(asset: CryptoAsset, onSave: @escaping (CryptoAsset) -> Bool) {
        _asset = State(initialValue: asset)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Kryptowaluta").font(.title2.bold())
            Form {
                TextField("Symbol (np. BTC)", text: $asset.symbol)
                TextField("Nazwa", text: $asset.name)
            }
            Text("Każdy symbol może wystąpić tylko raz. Po zapisaniu aplikacja spróbuje pobrać kurs Coinbase; transakcje dodasz w widoku waluty.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard onSave(asset) else {
                        error = "Podaj nazwę i unikalny symbol kryptowaluty."
                        return
                    }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 500)
    }
}

private struct CryptoTradeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var trade: CryptoTrade
    @State private var date: StoredDateInput
    @State private var quantity: String
    @State private var amount: String
    @State private var sourceHoldingID: String?
    @State private var error: String?
    let symbol: String
    let holdings: [CryptoHolding]
    let isNew: Bool
    let onSave: (CryptoTrade) -> Bool

    init(trade: CryptoTrade, symbol: String, holdings: [CryptoHolding], isNew: Bool,
         onSave: @escaping (CryptoTrade) -> Bool) {
        _trade = State(initialValue: trade)
        _date = State(initialValue: StoredDateInput(trade.date))
        _quantity = State(initialValue: trade.quantityUnits == 0 ? "" : CryptoQuantity.format(trade.quantityUnits))
        _amount = State(initialValue: trade.quantityUnits == 0 ? "" : cryptoMoneyInput(trade.amountCents))
        _sourceHoldingID = State(initialValue: trade.sourceHoldingID)
        self.symbol = symbol
        self.holdings = holdings
        self.isNew = isNew
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("\(trade.kind.title) \(symbol)").font(.title2.bold())
            Form {
                StoredDatePicker("Data", input: $date)
                TextField("Ilość (\(symbol))", text: $quantity)
                TextField(trade.kind == .buy ? "Wydana kwota (PLN)" : "Otrzymana kwota (PLN)", text: $amount)
                if trade.kind == .sell {
                    Picker("Sprzedaj z", selection: $sourceHoldingID) {
                        Text("Nieprzypisane").tag(String?.none)
                        ForEach(holdings) { holding in
                            Text(holding.name).tag(Optional(holding.id))
                        }
                    }
                    .disabled(!isNew)
                }
            }
            Text("Ilość można podać do 8 miejsc po przecinku. Kwota w PLN może wynosić zero. Przy sprzedaży wskaż miejsce z wystarczającą ilością; źródła zapisanej sprzedaży nie można później zmienić.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let units = CryptoQuantity.parse(quantity), units > 0,
                          let cents = Money.parse(amount) else {
                        error = "Podaj dodatnią ilość i kwotę w PLN."
                        return
                    }
                    guard let day = date.text else {
                        error = StoredDateInput.missingMessage
                        return
                    }
                    trade.date = day
                    trade.quantityUnits = units
                    trade.amountCents = cents
                    if trade.kind == .sell { trade.sourceHoldingID = sourceHoldingID }
                    guard onSave(trade) else {
                        error = "Brakuje ilości w wybranym miejscu albo sprzedaż przekracza zakupy do tej daty lub unieważnia późniejsze transakcje."
                        return
                    }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 500)
    }
}

private struct CryptoHoldingEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var holding: CryptoHolding
    @State private var error: String?
    let onSave: (CryptoHolding) -> Bool

    init(holding: CryptoHolding, onSave: @escaping (CryptoHolding) -> Bool) {
        _holding = State(initialValue: holding)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Miejsce przechowywania").font(.title2.bold())
            TextField("Nazwa, np. portfel sprzętowy lub giełda", text: $holding.name)
            Text("Ilość przypiszesz po dodaniu miejsca przez „Rozdziel ilość”.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard onSave(holding) else { error = "Podaj nazwę miejsca."; return }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 470)
    }
}

private struct CryptoPriceEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var price: String
    @State private var error: String?
    let symbol: String
    let onSave: (Int) -> Bool

    init(priceUnits: Int, symbol: String, onSave: @escaping (Int) -> Bool) {
        _price = State(initialValue: priceUnits == 0 ? "" : CryptoQuantity.format(priceUnits))
        self.symbol = symbol
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Kurs \(symbol)").font(.title2.bold())
            TextField("Cena za 1 \(symbol) (PLN)", text: $price)
            Text("Kurs wpisujesz ręcznie, do 8 miejsc po przecinku. Zmiana przelicza wartość pozostałych jednostek.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let units = CryptoQuantity.parse(price), units > 0, onSave(units) else {
                        error = "Podaj dodatni kurs w PLN."
                        return
                    }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 470)
    }
}

private struct CryptoAllocationEditor: View {
    @Environment(\.dismiss) private var dismiss
    let asset: CryptoAsset
    let onSave: ([String: Int]) -> Bool
    @State private var inputs: [String: String]
    @State private var error: String?

    init(asset: CryptoAsset, onSave: @escaping ([String: Int]) -> Bool) {
        self.asset = asset
        self.onSave = onSave
        _inputs = State(initialValue: Dictionary(uniqueKeysWithValues: asset.holdings.map {
            ($0.id, CryptoQuantity.format($0.quantityUnits))
        }))
    }

    private var amounts: [String: Int]? {
        var result: [String: Int] = [:]
        var remaining = asset.remainingUnits
        for holding in asset.holdings {
            guard let amount = CryptoQuantity.parse(inputs[holding.id] ?? "0"),
                  amount <= remaining else { return nil }
            result[holding.id] = amount
            remaining -= amount
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Rozdziel \(asset.symbol)").font(.title2.bold())
            Text("Pozostało po sprzedażach: \(CryptoQuantity.format(asset.remainingUnits)) \(asset.symbol). Nieprzydzielona część pozostanie widoczna osobno.")
                .foregroundStyle(.secondary)
            ForEach(asset.holdings) { holding in
                HStack {
                    Text(holding.name).frame(maxWidth: .infinity, alignment: .leading)
                    TextField(asset.symbol, text: Binding(
                        get: { inputs[holding.id] ?? "" }, set: { inputs[holding.id] = $0 }
                    ))
                    .textFieldStyle(.roundedBorder).frame(width: 170)
                    .accessibilityLabel("Ilość \(asset.symbol) w miejscu \(holding.name)")
                }
            }
            if let amounts {
                Text("Nieprzypisane: \(CryptoQuantity.format(asset.remainingUnits - amounts.values.reduce(0, +))) \(asset.symbol)")
            } else {
                Text("Suma przydziałów przekracza posiadaną ilość lub wpisano niepoprawną liczbę.")
                    .foregroundStyle(.red)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz podział") {
                    guard let amounts, onSave(amounts) else {
                        error = "Popraw przydziały przed zapisaniem."
                        return
                    }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 540)
    }
}
