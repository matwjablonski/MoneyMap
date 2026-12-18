import SwiftUI

private func cashAmountText(_ cents: Int) -> String {
    String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

private func cashQuantity(_ cents: Int, currency: CashCurrency) -> String {
    let amount = (Double(cents) / 100).formatted(.number.locale(Locale(identifier: "pl_PL"))
        .precision(.fractionLength(2)))
    return "\(amount) \(currency.rawValue)"
}

private struct CashPurchaseEdit: Identifiable {
    let positionID: String
    let currency: CashCurrency
    let purchase: CashPurchase
    var id: String { purchase.id }
}

private struct CashWithdrawalEdit: Identifiable {
    let positionID: String
    let currency: CashCurrency
    let withdrawal: CashWithdrawal
    var id: String { withdrawal.id }
}

private struct CashQuoteEdit: Identifiable {
    let currency: CashCurrency
    let quote: CashQuote?
    var id: String { currency.rawValue }
}

struct CashWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    /// Opens the cash report section; nil hides the button.
    var onOpenCashReport: (() -> Void)? = nil
    @State private var editedPosition: CashPosition?
    @State private var editedPurchase: CashPurchaseEdit?
    @State private var editedWithdrawal: CashWithdrawalEdit?
    @State private var editedQuote: CashQuoteEdit?
    @State private var positionPendingDeletion: CashPosition?
    @State private var purchasePendingDeletion: CashPurchaseEdit?
    @State private var withdrawalPendingDeletion: CashWithdrawalEdit?
    @State private var error: String?

    private var positions: [CashPosition] {
        store.document.allCashPositions.sorted {
            if $0.currency != $1.currency { return $0.currency.rawValue < $1.currency.rawValue }
            return $0.location.localizedStandardCompare($1.location) == .orderedAscending
        }
    }
    /// A message for the alert: an error of this view or the active context's rate download error.
    private var alertMessage: String? { error ?? store.cashQuoteError }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Gotówka").font(.largeTitle.bold())
                    Text("Waluty, miejsca przechowywania i historia zakupu")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await store.refreshCashQuotes() }
                } label: {
                    Label(store.isRefreshingCashQuotes ? "Pobieranie…" : "Pobierz kursy NBP",
                          systemImage: "arrow.clockwise")
                }
                .disabled(store.isRefreshingCashQuotes || store.document.cashCurrenciesToRefresh.isEmpty)
                Button {
                    editedPosition = CashPosition(id: UUID().uuidString, currency: .pln,
                        location: "", purchases: [])
                } label: { Label("Dodaj miejsce", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
            }
            if let register = store.document.cashRegisterBalance(asOf: LoanDates.format(Date())) {
                cashRegisterCard(register)
            }
            if positions.isEmpty && store.document.allCashReports.isEmpty {
                ContentUnavailableView("Brak gotówki", systemImage: "banknote",
                    description: Text("Dodaj miejsce przechowywania, a następnie wpisz posiadane kwoty."))
                    .frame(maxWidth: .infinity, minHeight: 230)
            } else if !positions.isEmpty {
                let valued = positions.compactMap {
                    $0.valueCents(quote: store.document.cashQuote(for: $0.currency))
                }
                HStack {
                    Text("\(positions.count) miejsc przechowywania")
                    Spacer()
                    Text(valued.isEmpty ? "Brak wycenionych środków" :
                        "Wartość w PLN: \(Money.format(valued.reduce(0, +)))")
                        .fontWeight(.semibold)
                }.foregroundStyle(.secondary)
                ForEach(positions) { position in positionCard(position) }
            }
            Text("Zakupy i wypłaty gotówki nie tworzą automatycznie wpisów budżetowych. Zakup akcji za tę gotówkę nie pomniejsza jej stanu automatycznie — dodaj wypłatę. Wynik finansowy jest dostępny tylko przy znanym koszcie wszystkich zakupów i bieżącym kursie.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: $editedPosition) { position in
            CashPositionEditor(position: position) { updated in
                guard store.document.upsertCashPosition(updated) else { return false }
                store.save()
                return store.errorMessage == nil
            }
        }
        .sheet(item: $editedPurchase) { edit in
            CashPurchaseEditor(purchase: edit.purchase, currency: edit.currency) { updated in
                guard store.document.upsertCashPurchase(updated, in: edit.positionID) else { return false }
                store.save()
                return store.errorMessage == nil
            }
        }
        .sheet(item: $editedWithdrawal) { edit in
            CashWithdrawalEditor(withdrawal: edit.withdrawal, currency: edit.currency) { updated in
                guard store.document.upsertCashWithdrawal(updated, in: edit.positionID) else { return false }
                store.save()
                return store.errorMessage == nil
            }
        }
        .sheet(item: $editedQuote) { edit in
            CashQuoteEditor(currency: edit.currency, quote: edit.quote) { updated in
                guard store.document.setCashQuote(updated) else { return false }
                store.save()
                return store.errorMessage == nil
            }
        }
        .confirmationDialog("Usunąć miejsce przechowywania?", isPresented: Binding(
            get: { positionPendingDeletion != nil }, set: { if !$0 { positionPendingDeletion = nil } }
        )) {
            Button("Usuń miejsce i historię operacji", role: .destructive) {
                if let positionPendingDeletion,
                   store.document.removeCashPosition(id: positionPendingDeletion.id) { store.save() }
                positionPendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { positionPendingDeletion = nil }
        } message: { Text("Kwoty i historia zakupów oraz wypłat tego miejsca znikną z majątku.") }
        .confirmationDialog("Usunąć zakup?", isPresented: Binding(
            get: { purchasePendingDeletion != nil }, set: { if !$0 { purchasePendingDeletion = nil } }
        )) {
            Button("Usuń zakup", role: .destructive) {
                if let purchasePendingDeletion {
                    if store.document.removeCashPurchase(id: purchasePendingDeletion.purchase.id,
                        from: purchasePendingDeletion.positionID) { store.save() }
                    else { error = "Nie można usunąć zakupu, ponieważ wcześniejsza wypłata przekroczyłaby dostępne środki. Najpierw popraw wypłaty." }
                }
                purchasePendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { purchasePendingDeletion = nil }
        } message: { Text("Kwota zakupu przestanie być uwzględniana w posiadanej gotówce.") }
        .confirmationDialog("Usunąć wypłatę?", isPresented: Binding(
            get: { withdrawalPendingDeletion != nil }, set: { if !$0 { withdrawalPendingDeletion = nil } }
        )) {
            Button("Usuń wypłatę", role: .destructive) {
                if let withdrawalPendingDeletion,
                   store.document.removeCashWithdrawal(id: withdrawalPendingDeletion.withdrawal.id,
                       from: withdrawalPendingDeletion.positionID) { store.save() }
                withdrawalPendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { withdrawalPendingDeletion = nil }
        } message: { Text("Kwota wypłaty wróci do stanu posiadanej gotówki.") }
        .alert("Gotówka", isPresented: Binding(get: { alertMessage != nil },
                                               set: { if !$0 { dismissAlert() } })) {
            Button("OK") { dismissAlert() }
        } message: { Text(alertMessage ?? "") }
        .onChange(of: store.activeContextID) { error = nil }
    }

    private func cashRegisterCard(_ balance: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Kasa (raport kasowy)").font(.headline)
                Text("PLN · stan z raportu kasowego; zmieniasz go w raporcie.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Money.format(balance)).font(.title3.bold()).monospacedDigit()
                .foregroundStyle(balance < 0 ? Color.red : Color.primary)
            if let onOpenCashReport {
                Button("Otwórz raport kasowy", systemImage: "arrow.right.circle", action: onOpenCashReport)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
    }

    private func positionCard(_ position: CashPosition) -> some View {
        let quote = store.document.cashQuote(for: position.currency)
        let value = position.valueCents(quote: quote)
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(position.currency.rawValue) · \(position.location)").font(.title3.bold())
                    Text("\(position.purchases.count) zakupów · \(position.allWithdrawals.count) wypłat · \(cashQuantity(position.amountCents, currency: position.currency))")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if position.currency != .pln {
                    Button("Ustaw kurs") { editedQuote = CashQuoteEdit(currency: position.currency, quote: quote) }
                }
                Button { editedPosition = position } label: { Image(systemName: "pencil") }
                    .accessibilityLabel("Edytuj miejsce \(position.location)")
                Button(role: .destructive) { positionPendingDeletion = position } label: {
                    Image(systemName: "trash")
                }.accessibilityLabel("Usuń miejsce \(position.location)")
            }
            HStack(spacing: 14) {
                metric("Ilość", cashQuantity(position.amountCents, currency: position.currency))
                metric("Koszt pozostałej gotówki", position.costPLNCents.map(Money.format) ?? "Nieznany")
                metric("Bieżąca wartość", value.map(Money.format) ?? "Brak kursu")
                metric("Zysk / strata", position.gainCents(quote: quote).map(Money.format) ?? "—")
            }
            HStack(spacing: 14) {
                metric("Średni kurs zakupu", position.averagePurchaseRateTenThousandthsPLN
                    .map { "\(CashRate.format($0, fractionDigits: 2)) PLN" } ?? "Nieznany")
                metric("Średnia wartość zakupu", position.averagePurchaseCostCents.map(Money.format) ?? "Nieznana")
            }
            Text(position.currency == .pln ? "Kurs: 1 PLN = 1 PLN" : quote.map {
                "Kurs: 1 \(position.currency.rawValue) = \(CashRate.format($0.rateTenThousandthsPLN)) PLN · \($0.source == .nbp ? "NBP" : "ręczny") z \($0.effectiveDate)"
            } ?? "Brak bieżącego kursu. Dodaj kurs ręcznie lub pobierz z NBP.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Historia zakupów").font(.headline)
                Spacer()
                Button { editedPurchase = CashPurchaseEdit(positionID: position.id,
                    currency: position.currency,
                    purchase: CashPurchase(id: UUID().uuidString, date: LoanDates.format(Date()),
                        amountCents: 0, purchaseRateTenThousandthsPLN: position.currency == .pln ? 10_000 : nil,
                        costPLNCents: position.currency == .pln ? 0 : nil)) } label: {
                    Label("Dodaj zakup", systemImage: "plus")
                }
            }
            if position.purchases.isEmpty {
                Text("Brak zakupów w tym miejscu.").foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("Data").frame(width: 110, alignment: .leading)
                    Text("Ilość").frame(width: 140, alignment: .trailing)
                    Text("Kurs zakupu").frame(width: 140, alignment: .trailing)
                    Text("Koszt PLN").frame(width: 140, alignment: .trailing)
                    Spacer()
                    Color.clear.frame(width: 68)
                }.font(.caption.bold()).foregroundStyle(.secondary)
                ForEach(position.purchases.sorted { $0.date > $1.date }) { purchase in
                    HStack {
                        Text(purchase.date).frame(width: 110, alignment: .leading)
                        Text(cashQuantity(purchase.amountCents, currency: position.currency))
                            .frame(width: 140, alignment: .trailing)
                        Text(purchase.purchaseRateTenThousandthsPLN.map { CashRate.format($0) } ?? "—")
                            .frame(width: 140, alignment: .trailing)
                        Text(purchase.costPLNCents.map(Money.format) ?? "Nieznany")
                            .frame(width: 140, alignment: .trailing)
                        Spacer()
                        Button { editedPurchase = CashPurchaseEdit(positionID: position.id,
                            currency: position.currency, purchase: purchase) } label: {
                            Image(systemName: "pencil")
                        }.accessibilityLabel("Edytuj zakup z \(purchase.date)")
                        Button(role: .destructive) { purchasePendingDeletion = CashPurchaseEdit(
                            positionID: position.id, currency: position.currency, purchase: purchase) } label: {
                                Image(systemName: "trash")
                            }.accessibilityLabel("Usuń zakup z \(purchase.date)")
                    }.padding(.vertical, 4)
                }
            }
            HStack {
                Text("Wypłaty i wykorzystanie gotówki").font(.headline)
                Spacer()
                Button { editedWithdrawal = CashWithdrawalEdit(positionID: position.id,
                    currency: position.currency, withdrawal: CashWithdrawal(id: UUID().uuidString,
                        date: LoanDates.format(Date()), amountCents: 0)) } label: {
                    Label("Dodaj wypłatę", systemImage: "minus")
                }.disabled(position.amountCents == 0)
            }
            if position.allWithdrawals.isEmpty {
                Text("Brak wypłat.").foregroundStyle(.secondary)
            } else {
                ForEach(position.allWithdrawals.sorted { $0.date > $1.date }) { withdrawal in
                    HStack {
                        Text(withdrawal.date).frame(width: 110, alignment: .leading)
                        Text("−\(cashQuantity(withdrawal.amountCents, currency: position.currency))")
                            .monospacedDigit()
                        Spacer()
                        Button { editedWithdrawal = CashWithdrawalEdit(positionID: position.id,
                            currency: position.currency, withdrawal: withdrawal) } label: {
                            Image(systemName: "pencil")
                        }.accessibilityLabel("Edytuj wypłatę z \(withdrawal.date)")
                        Button(role: .destructive) { withdrawalPendingDeletion = CashWithdrawalEdit(
                            positionID: position.id, currency: position.currency, withdrawal: withdrawal) } label: {
                                Image(systemName: "trash")
                            }.accessibilityLabel("Usuń wypłatę z \(withdrawal.date)")
                    }.padding(.vertical, 4)
                }
            }
        }
        .padding(20)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
    }

    private func dismissAlert() {
        error = nil
        store.cashQuoteError = nil
    }
}

private struct CashPositionEditor: View {
    @Environment(\.dismiss) private var dismiss
    let position: CashPosition
    let onSave: (CashPosition) -> Bool
    @State private var currency: CashCurrency
    @State private var location: String
    @State private var saveError = false

    init(position: CashPosition, onSave: @escaping (CashPosition) -> Bool) {
        self.position = position; self.onSave = onSave
        _currency = State(initialValue: position.currency)
        _location = State(initialValue: position.location)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(position.location.isEmpty ? "Nowe miejsce gotówki" : "Edytuj miejsce gotówki")
                .font(.title2.bold())
            Picker("Waluta", selection: $currency) {
                ForEach(CashCurrency.allCases) { value in Text(value.rawValue).tag(value) }
            }.disabled(!position.purchases.isEmpty || !position.allWithdrawals.isEmpty)
            TextField("Miejsce przechowywania", text: $location)
            if !position.purchases.isEmpty || !position.allWithdrawals.isEmpty {
                Text("Aby zmienić walutę, utwórz nowe miejsce i przenieś wpisy ręcznie.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if saveError { Text("Podaj unikalne miejsce dla wybranej waluty.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    var updated = position
                    updated.currency = currency
                    updated.location = location.trimmingCharacters(in: .whitespacesAndNewlines)
                    if onSave(updated) { dismiss() } else { saveError = true }
                }.buttonStyle(.borderedProminent)
                    .disabled(location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 480)
    }
}

private struct CashPurchaseEditor: View {
    @Environment(\.dismiss) private var dismiss
    let purchase: CashPurchase
    let currency: CashCurrency
    let onSave: (CashPurchase) -> Bool
    @State private var date: String
    @State private var amount: String
    @State private var rate: String
    @State private var cost: String
    @State private var hasCost: Bool
    @State private var saveError = false

    init(purchase: CashPurchase, currency: CashCurrency, onSave: @escaping (CashPurchase) -> Bool) {
        self.purchase = purchase; self.currency = currency; self.onSave = onSave
        _date = State(initialValue: purchase.date)
        _amount = State(initialValue: purchase.amountCents == 0 ? "" : cashAmountText(purchase.amountCents))
        _rate = State(initialValue: purchase.purchaseRateTenThousandthsPLN.map { CashRate.format($0) } ?? "")
        _cost = State(initialValue: purchase.costPLNCents.map(cashAmountText) ?? "")
        _hasCost = State(initialValue: currency == .pln || purchase.costPLNCents != nil || purchase.amountCents == 0)
    }

    private var valid: Bool {
        guard date.count == 10, PropertyPeriod.isValid(date),
              date <= LoanDates.format(Date()),
              let amountCents = Money.parse(amount), amountCents > 0 else { return false }
        if currency == .pln || !hasCost { return true }
        return CashRate.parse(rate) != nil && Money.parse(cost) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Zakup gotówki · \(currency.rawValue)").font(.title2.bold())
            TextField("Data (RRRR-MM-DD)", text: $date)
            TextField("Ilość (\(currency.rawValue))", text: $amount)
            if currency != .pln {
                Toggle("Znam kurs i koszt zakupu w PLN", isOn: $hasCost)
                if hasCost {
                    TextField("Kurs zakupu (PLN za 1 \(currency.rawValue))", text: $rate)
                    TextField("Rzeczywisty koszt (PLN)", text: $cost)
                    Button("Wylicz koszt z kursu") {
                        if let amountCents = Money.parse(amount), let rateUnits = CashRate.parse(rate),
                           let calculated = CashRate.valueCents(amountCents: amountCents,
                                rateTenThousandthsPLN: rateUnits) { cost = cashAmountText(calculated) }
                    }.disabled(Money.parse(amount) == nil || CashRate.parse(rate) == nil)
                    Text("Koszt możesz skorygować np. o prowizję. Kurs ma dokładność do 4 miejsc po przecinku.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Dla PLN kurs wynosi 1, a koszt jest równy wpisanej kwocie.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if saveError { Text("Nie udało się zapisać zakupu.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let amountCents = Money.parse(amount) else { return }
                    let updated = CashPurchase(id: purchase.id, date: date, amountCents: amountCents,
                        purchaseRateTenThousandthsPLN: currency == .pln ? 10_000 :
                            (hasCost ? CashRate.parse(rate) : nil),
                        costPLNCents: currency == .pln ? amountCents : (hasCost ? Money.parse(cost) : nil))
                    if onSave(updated) { dismiss() } else { saveError = true }
                }.buttonStyle(.borderedProminent).disabled(!valid)
            }
        }.padding(24).frame(width: 530)
    }
}

private struct CashWithdrawalEditor: View {
    @Environment(\.dismiss) private var dismiss
    let withdrawal: CashWithdrawal
    let currency: CashCurrency
    let onSave: (CashWithdrawal) -> Bool
    @State private var date: String
    @State private var amount: String
    @State private var saveError = false

    init(withdrawal: CashWithdrawal, currency: CashCurrency,
         onSave: @escaping (CashWithdrawal) -> Bool) {
        self.withdrawal = withdrawal; self.currency = currency; self.onSave = onSave
        _date = State(initialValue: withdrawal.date)
        _amount = State(initialValue: withdrawal.amountCents == 0 ? "" : cashAmountText(withdrawal.amountCents))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Wypłata · \(currency.rawValue)").font(.title2.bold())
            TextField("Data (RRRR-MM-DD)", text: $date)
            TextField("Kwota (\(currency.rawValue))", text: $amount)
            Text("Wypłata pomniejsza posiadaną ilość. Koszt pozostałej gotówki jest przeliczany według średniego kosztu w dniu wypłaty.")
                .font(.caption).foregroundStyle(.secondary)
            if saveError { Text("Wypłata przekracza środki dostępne w tym dniu albo nie udało się zapisać danych.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let cents = Money.parse(amount) else { return }
                    if onSave(CashWithdrawal(id: withdrawal.id, date: date, amountCents: cents)) {
                        dismiss()
                    } else { saveError = true }
                }.buttonStyle(.borderedProminent)
                    .disabled(date.count != 10 || !PropertyPeriod.isValid(date) ||
                        date > LoanDates.format(Date()) || (Money.parse(amount) ?? 0) <= 0)
            }
        }.padding(24).frame(width: 530)
    }
}

private struct CashQuoteEditor: View {
    @Environment(\.dismiss) private var dismiss
    let currency: CashCurrency
    let onSave: (CashQuote) -> Bool
    @State private var rate: String
    @State private var date: String
    @State private var saveError = false

    init(currency: CashCurrency, quote: CashQuote?, onSave: @escaping (CashQuote) -> Bool) {
        self.currency = currency; self.onSave = onSave
        _rate = State(initialValue: quote.map { CashRate.format($0.rateTenThousandthsPLN) } ?? "")
        _date = State(initialValue: quote?.effectiveDate ?? LoanDates.format(Date()))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Kurs \(currency.rawValue) do PLN").font(.title2.bold())
            TextField("PLN za 1 \(currency.rawValue)", text: $rate)
            TextField("Data kursu (RRRR-MM-DD)", text: $date)
            Text("Kurs ręczny zastąpi zapisany kurs NBP dla tej waluty we wszystkich miejscach.")
                .font(.caption).foregroundStyle(.secondary)
            if saveError { Text("Nie udało się zapisać kursu.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let units = CashRate.parse(rate) else { return }
                    if onSave(CashQuote(currency: currency, rateTenThousandthsPLN: units,
                        effectiveDate: date, source: .manual)) { dismiss() } else { saveError = true }
                }.buttonStyle(.borderedProminent)
                    .disabled(CashRate.parse(rate) == nil || date.count != 10 ||
                        !PropertyPeriod.isValid(date) || date > LoanDates.format(Date()))
            }
        }.padding(24).frame(width: 500)
    }
}
