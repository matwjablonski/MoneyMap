import SwiftUI

enum GoldQuantity {
    private static let gramsPerOunce = Decimal(string: "31.1035")!

    static func format(_ units: Int) -> String {
        let value = Double(units) / 10_000
        return value.formatted(.number.locale(Locale(identifier: "pl_PL")).precision(.fractionLength(0...4)))
    }

    static func parse(_ text: String) -> Int? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty,
              normalized.filter({ $0 == "." }).count <= 1,
              normalized.allSatisfy({ $0.isNumber || $0 == "." }),
              let value = Decimal(string: normalized), value >= 0 else { return nil }
        let units = value * 10_000
        guard units <= Decimal(Int.max),
              units == Decimal(Int(truncating: NSDecimalNumber(decimal: units))) else { return nil }
        return NSDecimalNumber(decimal: units).intValue
    }

    static func grams(fromOunces units: Int) -> Int? {
        roundedUnits(Decimal(units) * gramsPerOunce)
    }

    static func ounces(fromGrams units: Int) -> Int? {
        roundedUnits(Decimal(units) / gramsPerOunce)
    }

    private static func roundedUnits(_ value: Decimal) -> Int? {
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 0, .plain)
        guard rounded >= 0, rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

private func goldAmountInput(_ cents: Int) -> String {
    String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

struct InvestmentWorkspaceView: View {
    private enum Page: String, CaseIterable, Identifiable {
        case gold = "Złoto"
        case silver = "Srebro"
        case crypto = "Kryptowaluty"
        case stocks = "Akcje"

        var id: String { rawValue }
    }

    @State private var page: Page = .gold

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Picker("Inwestycje", selection: $page) {
                ForEach(Page.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 550)
            switch page {
            case .gold: MetalWorkspaceView(metal: .gold).id(page)
            case .silver: MetalWorkspaceView(metal: .silver).id(page)
            case .crypto: CryptoWorkspaceView().id(page)
            case .stocks: StockWorkspaceView().id(page)
            }
        }
    }
}

struct MetalWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    let metal: InvestmentMetal
    @State private var editedPurchase: GoldPurchase?
    @State private var editedHolding: GoldHolding?
    @State private var purchasePendingDeletion: GoldPurchase?
    @State private var holdingPendingDeletion: GoldHolding?
    @State private var editingQuote = false
    @State private var distributing = false

    var body: some View {
        if let gold = store.document.portfolio(for: metal) {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(metal.rawValue).font(.largeTitle.bold())
                        Text(metal == .gold
                             ? "Zakupy, posiadanie i wycena według ceny NBP lub kursu ręcznego"
                             : "Zakupy, posiadanie i wycena według notowania XAG lub kursu ręcznego")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(metal == .gold ? "Pobierz kurs NBP" : "Pobierz kurs srebra") {
                        Task {
                            if metal == .gold { await store.refreshGoldPrice() }
                            else { await store.refreshSilverPrice() }
                        }
                    }
                    .disabled(metal == .gold ? store.isRefreshingGoldPrice : store.isRefreshingSilverPrice)
                    Button("Wpisz kurs ręcznie") { editingQuote = true }
                }
                HStack(spacing: 14) {
                    metric("Kupione", "\(GoldQuantity.format(gold.purchasedTenThousandthGrams)) g")
                    metric("W miejscach", "\(GoldQuantity.format(gold.heldTenThousandthGrams)) g")
                    metric("Nieprzypisane", "\(GoldQuantity.format(gold.unallocatedTenThousandthGrams)) g")
                }
                HStack(spacing: 14) {
                    metric("Wydano", Money.format(gold.spentCents))
                    metric("Wartość", gold.pricePerOunceCents > 0 ? Money.format(gold.valueCents) : "—")
                }
                VStack(alignment: .leading, spacing: 8) {
                    if gold.pricePerOunceCents > 0 {
                        Text("Zysk / strata względem zapisanych zakupów: \(Money.format(gold.gainCents))")
                            .font(.title3.bold())
                            .foregroundStyle(gold.gainCents >= 0 ? .green : .red)
                    } else {
                        Text("Wpisz kurs lub pobierz notowanie, aby zobaczyć wycenę i wynik.")
                            .foregroundStyle(.secondary)
                    }
                    Text("Średnia ważona cena zakupu: \(gold.weightedPricePerGramCents.map(Money.format) ?? "—")/g · średnia z cen w wierszach: \(gold.averagePricePerGramCents.map(Money.format) ?? "—")/g")
                        .foregroundStyle(.secondary)
                    Text("Bilans ilości: \(GoldQuantity.format(gold.heldTenThousandthGrams)) g w miejscach + \(GoldQuantity.format(gold.unallocatedTenThousandthGrams)) g nieprzypisane = \(GoldQuantity.format(gold.purchasedTenThousandthGrams)) g zakupów.")
                        .foregroundStyle(.secondary)
                    Text(gold.pricePerOunceCents > 0
                         ? "Kurs: \(Money.format(gold.pricePerOunceCents))/oz · \(Money.format(gold.pricePerGramCents))/g · \(quoteDescription(gold))."
                         : "Kurs: brak · \(quoteDescription(gold)).")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(metal == .gold
                         ? "Wycena obejmuje również nieprzypisane zakupy i jest liczona z gramów. Cena NBP dotyczy 1 g złota próby 1000 i nie jest ceną sprzedaży Twojego złota."
                         : "Wycena obejmuje również nieprzypisane zakupy i jest liczona z gramów. Kurs srebra jest orientacyjną ceną spot XAG/USD przeliczoną średnim kursem USD/PLN NBP; nie obejmuje marży, podatków ani ceny sprzedaży produktu.")
                        .font(.caption).foregroundStyle(.secondary)
                    if metal == .gold ? store.isRefreshingGoldPrice : store.isRefreshingSilverPrice {
                        ProgressView(metal == .gold ? "Pobieranie ceny złota z NBP…" : "Pobieranie notowania srebra i kursu USD…")
                    }
                    if let error = metal == .gold ? store.goldPriceError : store.silverPriceError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if let note = gold.sourceDescription {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
                holdings(gold)
                purchases(gold)
            }
            .sheet(item: $editedPurchase) { purchase in
                GoldPurchaseEditor(purchase: purchase,
                                   isNew: !gold.purchases.contains(where: { $0.id == purchase.id }), metal: metal) {
                    if metal == .gold { store.upsertGoldPurchase($0) }
                    else { store.upsertSilverPurchase($0) }
                }
            }
            .sheet(item: $editedHolding) { holding in
                GoldHoldingEditor(holding: holding) {
                    if metal == .gold { store.upsertGoldHolding($0) }
                    else { store.upsertSilverHolding($0) }
                }
            }
            .sheet(isPresented: $editingQuote) {
                GoldQuoteEditor(cents: gold.pricePerOunceCents, metal: metal) {
                    if metal == .gold { store.setGoldPricePerOunce($0) }
                    else { store.setSilverPricePerOunce($0) }
                }
            }
            .sheet(isPresented: $distributing) {
                MetalAllocationEditor(portfolio: gold, metal: metal) {
                    store.setMetalAllocations($0, for: metal)
                }
            }
            .confirmationDialog("Usunąć zakup \(metal.purchaseName)?", isPresented: Binding(
                get: { purchasePendingDeletion != nil },
                set: { if !$0 { purchasePendingDeletion = nil } }
            ), titleVisibility: .visible) {
                Button("Usuń zakup", role: .destructive) {
                    if let purchase = purchasePendingDeletion {
                        if metal == .gold { store.removeGoldPurchase(id: purchase.id) }
                        else { store.removeSilverPurchase(id: purchase.id) }
                    }
                    purchasePendingDeletion = nil
                }
                Button("Anuluj", role: .cancel) { purchasePendingDeletion = nil }
            } message: { Text("Zakup zostanie usunięty z historii. Jeśli przydziały przekroczą nową sumę zakupów, zostaną proporcjonalnie zmniejszone.") }
            .confirmationDialog("Usunąć miejsce przechowywania?", isPresented: Binding(
                get: { holdingPendingDeletion != nil },
                set: { if !$0 { holdingPendingDeletion = nil } }
            ), titleVisibility: .visible) {
                Button("Usuń miejsce", role: .destructive) {
                    if let holding = holdingPendingDeletion {
                        if metal == .gold { store.removeGoldHolding(id: holding.id) }
                        else { store.removeSilverHolding(id: holding.id) }
                    }
                    holdingPendingDeletion = nil
                }
                Button("Anuluj", role: .cancel) { holdingPendingDeletion = nil }
            } message: { Text("Miejsce zostanie usunięte. Jego ilość \(metal.purchaseName) będzie nieprzypisana, a historia zakupów i łączna wycena pozostaną bez zmian.") }
            .task(id: store.activeContextID) {
                if metal == .gold { await store.refreshGoldPriceIfNeeded() }
                else { await store.refreshSilverPriceIfNeeded() }
            }
        } else {
            ContentUnavailableView("Brak danych \(metal.purchaseName)", systemImage: "circle.hexagongrid", description: Text("Nie udało się wczytać portfela \(metal.purchaseName)."))
        }
    }

    private func quoteDescription(_ gold: GoldPortfolio) -> String {
        if metal == .silver {
            switch gold.effectiveQuoteSource {
            case .silverSpot:
                return gold.quoteDate.map { "XAG/USD z \($0), USD/PLN NBP z \(gold.exchangeRateDate ?? "nieznanej daty")" } ?? "oczekuje na notowanie XAG/USD i kurs NBP"
            case .manual: return "kurs wpisany ręcznie"
            default: return "kurs ze starszego zapisu"
            }
        }
        if gold.quoteSource == nil { return "kurs ze starszego zapisu; pobierz NBP przyciskiem" }
        switch gold.effectiveQuoteSource {
        case .nbp: return "NBP, notowanie z \(gold.quoteDate ?? "nieznanej daty")"
        case .manual: return "kurs wpisany ręcznie"
        case .spreadsheet: return "kurs z przekazanego arkusza"
        case .silverSpot: return "notowanie srebra"
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(value).font(.title3.bold()).minimumScaleFactor(0.7).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private func holdings(_ gold: GoldPortfolio) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Miejsca przechowywania").font(.title3.bold())
                Spacer()
                Button("Rozdziel zakupy") { distributing = true }
                    .disabled(gold.purchases.isEmpty || gold.holdings.isEmpty)
                Button { editedHolding = GoldHolding(id: UUID().uuidString, name: "", quantityTenThousandthGrams: 0, quantityTenThousandthOunces: 0) }
                    label: { Label("Dodaj miejsce", systemImage: "plus") }
            }
            if gold.holdings.isEmpty {
                Text("Nie zapisano jeszcze miejsc przechowywania \(metal.purchaseName).")
                    .foregroundStyle(.secondary)
            }
            ForEach(gold.holdings) { holding in
                HStack {
                    Text(holding.name).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(GoldQuantity.format(holding.quantityTenThousandthGrams)) g · \(GoldQuantity.format(holding.quantityTenThousandthOunces)) oz")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Text(gold.pricePerOunceCents > 0 ? Money.format(gold.valueCents(of: holding)) : "—")
                        .frame(width: 145, alignment: .trailing)
                    Button { editedHolding = holding } label: { Image(systemName: "pencil") }
                        .accessibilityLabel("Edytuj miejsce \(holding.name)")
                    Button(role: .destructive) { holdingPendingDeletion = holding } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Usuń miejsce \(holding.name)")
                }
                .padding(12)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
            }
            if gold.unallocatedTenThousandthGrams > 0 {
                HStack {
                    Text("Nieprzypisane").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(GoldQuantity.format(gold.unallocatedTenThousandthGrams)) g · ~\(GoldQuantity.format(MetalUnits.ounces(fromGrams: gold.unallocatedTenThousandthGrams) ?? 0)) oz")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Text(gold.pricePerOunceCents > 0
                         ? Money.format(MetalUnits.valueCents(grams: gold.unallocatedTenThousandthGrams,
                                                             pricePerOunceCents: gold.pricePerOunceCents)) : "—")
                        .frame(width: 145, alignment: .trailing)
                }
                .padding(12)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func purchases(_ gold: GoldPortfolio) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Historia zakupów").font(.title3.bold())
                Spacer()
                Button { editedPurchase = GoldPurchase(id: UUID().uuidString, date: LoanDates.format(Date()), quantityTenThousandthGrams: 0, pricePerGramCents: 0, amountCents: 0) }
                    label: { Label("Dodaj zakup", systemImage: "plus") }
            }
            Text("\(gold.purchases.count) wpisów · zakup o wartości 0 zł pozostaje osobnym wpisem")
                .font(.caption).foregroundStyle(.secondary)
            if gold.purchases.isEmpty {
                Text("Nie zapisano jeszcze zakupów \(metal.purchaseName).")
                    .foregroundStyle(.secondary)
            }
            LazyVStack(spacing: 5) {
                ForEach(gold.purchases.sorted { $0.date > $1.date }) { purchase in
                    HStack {
                        Text(purchase.date).frame(width: 105, alignment: .leading)
                        Text("\(GoldQuantity.format(purchase.quantityTenThousandthGrams)) g")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Text("\(Money.format(purchase.pricePerGramCents))/g")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Text(Money.format(purchase.amountCents)).frame(width: 140, alignment: .trailing)
                        Button { editedPurchase = purchase } label: { Image(systemName: "pencil") }
                            .accessibilityLabel("Edytuj zakup z \(purchase.date)")
                        Button(role: .destructive) { purchasePendingDeletion = purchase } label: { Image(systemName: "trash") }
                            .accessibilityLabel("Usuń zakup z \(purchase.date)")
                    }
                    .padding(12)
                    .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }
}

private struct GoldQuoteEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var error: String?
    let metal: InvestmentMetal
    let onSave: (Int) -> Void

    init(cents: Int, metal: InvestmentMetal, onSave: @escaping (Int) -> Void) {
        _text = State(initialValue: cents == 0 ? "" : goldAmountInput(cents))
        self.metal = metal
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Kurs \(metal.purchaseName)").font(.title2.bold())
            TextField("Cena za 1 uncję (PLN)", text: $text)
            Text("Kurs wpisujesz ręcznie. Zmiana przelicza wartość całej zakupionej ilości i zysk lub stratę.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let cents = Money.parse(text), cents > 0 else { error = "Podaj dodatnią cenę w PLN."; return }
                    onSave(cents)
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 440)
    }
}

private struct GoldHoldingEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var holding: GoldHolding
    @State private var error: String?
    let onSave: (GoldHolding) -> Void

    init(holding: GoldHolding, onSave: @escaping (GoldHolding) -> Void) {
        _holding = State(initialValue: holding)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Miejsce przechowywania").font(.title2.bold())
            Form {
                TextField("Nazwa", text: $holding.name)
            }
            Text("Po zapisaniu miejsca użyj „Rozdziel zakupy”, aby przydzielić do niego procent, gramy lub uncje z zakupionej ilości.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard !holding.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        error = "Podaj nazwę miejsca."
                        return
                    }
                    onSave(holding)
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 480)
    }
}

private struct GoldPurchaseEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var purchase: GoldPurchase
    @State private var date: Date
    @State private var grams: String
    @State private var price: String
    @State private var amount: String
    @State private var error: String?
    let metal: InvestmentMetal
    let onSave: (GoldPurchase) -> Void

    init(purchase: GoldPurchase, isNew: Bool, metal: InvestmentMetal,
         onSave: @escaping (GoldPurchase) -> Void) {
        _purchase = State(initialValue: purchase)
        _date = State(initialValue: LoanDates.parse(purchase.date))
        _grams = State(initialValue: purchase.quantityTenThousandthGrams == 0 ? "" : GoldQuantity.format(purchase.quantityTenThousandthGrams))
        _price = State(initialValue: purchase.pricePerGramCents == 0 ? "" : goldAmountInput(purchase.pricePerGramCents))
        _amount = State(initialValue: isNew ? "" : goldAmountInput(purchase.amountCents))
        self.metal = metal
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Zakup \(metal.purchaseName)").font(.title2.bold())
            Form {
                DatePicker("Data zakupu", selection: $date, displayedComponents: .date)
                TextField("Ilość (g)", text: $grams)
                TextField("Cena za 1 g (PLN)", text: $price)
                TextField("Wydana kwota (PLN)", text: $amount)
            }
            Text("Wydana kwota może wynosić 0 zł. Jest zapisywana osobno od ilości i ceny za gram.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let quantity = GoldQuantity.parse(grams), quantity > 0,
                          let unitPrice = Money.parse(price),
                          let paid = Money.parse(amount) else {
                        error = "Podaj dodatnią ilość, cenę za gram i wydaną kwotę (wpisz 0,00 dla zakupu bez kosztu)."
                        return
                    }
                    purchase.date = LoanDates.format(date)
                    purchase.quantityTenThousandthGrams = quantity
                    purchase.pricePerGramCents = unitPrice
                    purchase.amountCents = paid
                    onSave(purchase)
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 500)
    }
}
