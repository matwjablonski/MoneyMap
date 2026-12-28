import SwiftUI
import Charts

private func incomeAmount(_ cents: Int, _ currency: CashCurrency) -> String {
    let value = (Decimal(cents) / 100).formatted(.number.locale(Locale(identifier: "pl_PL"))
        .precision(.fractionLength(2)))
    return "\(value) \(currency.rawValue)"
}

struct InvestmentIncomeWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var selectedYear = ""
    @State private var editedIncome: InvestmentIncome?
    @State private var editedAccount: BrokerCashAccount?
    @State private var editedMovement: MovementDraft?
    @State private var incomeToDelete: InvestmentIncome?
    @State private var accountToDelete: BrokerCashAccount?
    @State private var movementToDelete: MovementDraft?
    @State private var error: String?

    private var document: BudgetDocument { store.document }
    private var years: [InvestmentIncomeYearSummary] { document.investmentIncomeYears }
    private var year: String { years.contains(where: { $0.year == selectedYear }) ? selectedYear : (years.first?.year ?? "") }
    private var summary: InvestmentIncomeYearSummary? { years.first { $0.year == year } }
    private var entries: [InvestmentIncome] {
        (summary?.entries ?? []).sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }
    private var companies: [CompanyDividendRow] { document.dividendReportsByCompany() }
    private var platforms: [String] {
        Array(Set(document.allStockPositions.flatMap { $0.trades.compactMap(\.platform) } +
                  document.allBrokerCashAccounts.map(\.platform))).filter { !$0.isEmpty }.sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                Text("Wpływy z inwestycji").font(.title2.bold())
                Spacer()
                Button("Dodaj wpływ", systemImage: "plus") {
                    editedIncome = InvestmentIncome(id: UUID().uuidString, date: LoanDates.format(Date()),
                        kind: .dividend, name: "", currency: .pln, amountCents: 0,
                        account: .brokerage)
                }
            }
            Text("Dywidendy, odsetki, lokaty i kupony. Sprzedaż krypto jest wpływem, a nie zyskiem.")
                .foregroundStyle(.secondary)

            if let summary {
                HStack {
                    Picker("Rok", selection: Binding(get: { year }, set: { selectedYear = $0 })) {
                        ForEach(years) { year in Text(year.year).tag(year.year) }
                    }.frame(width: 170)
                    Spacer()
                    Text("Suma w PLN: \(Money.format(summary.knownPLNCents))").font(.headline)
                }
                if summary.missingPLNCount > 0 {
                    Label("Suma częściowa: \(summary.missingPLNCount) wpływów w walutach obcych nie ma jeszcze kursu PLN.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                ForEach(summary.foreignAmounts, id: \.currency) { item in
                    Text("Wpływy w \(item.currency.rawValue): \(incomeAmount(item.amountCents, item.currency))")
                        .foregroundStyle(.secondary)
                }
                if summary.knownPLNCents > 0 {
                    Chart(summary.amountsByKind, id: \.kind) { item in
                        BarMark(x: .value("Rodzaj", item.kind.title), y: .value("PLN", Double(item.knownPLNCents) / 100))
                    }.frame(height: 180)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Roczny raport").font(.headline)
                    ForEach(summary.amountsByKind, id: \.kind) { item in
                        HStack {
                            Text(item.kind.title)
                            Spacer()
                            Text(Money.format(item.knownPLNCents))
                            if item.missingPLNCount > 0 { Text("+ \(item.missingPLNCount) bez kursu").foregroundStyle(.orange) }
                        }
                    }
                }.padding().background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
                let companies = self.companies
                if !companies.isEmpty { DividendCompaniesPanel(companies: companies) }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Historia wpływów").font(.headline)
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(entry.date).monospacedDigit()
                                Text(entry.kind.title).foregroundStyle(.secondary)
                                Text(entry.name).lineLimit(1)
                                Spacer()
                                Text(incomeAmount(entry.amountCents, entry.currency))
                                Button("Edytuj", systemImage: "pencil") { editedIncome = entry }.labelStyle(.iconOnly)
                                Button("Usuń", systemImage: "trash") { incomeToDelete = entry }.labelStyle(.iconOnly)
                            }
                            HStack {
                                if entry.currency != .pln {
                                    Text(entry.amountPLNCents.map { "W PLN: \(Money.format($0))" } ?? "Brak kursu PLN")
                                        .foregroundStyle(entry.amountPLNCents == nil ? .orange : .secondary)
                                    if entry.amountPLNCents == nil {
                                        Button {
                                            Task { await store.refreshInvestmentIncomeRate(id: entry.id) }
                                        } label: {
                                            Label(store.refreshingInvestmentIncomeRateIDs.contains(entry.id)
                                                  ? "Pobieranie…" : "Pobierz kurs NBP dla daty wypłaty",
                                                  systemImage: "arrow.clockwise")
                                        }
                                        .buttonStyle(.borderless)
                                        .disabled(store.refreshingInvestmentIncomeRateIDs.contains(entry.id))
                                    } else if let rateDate = entry.fxRateDate,
                                              let rate = entry.fxRateTenThousandthsPLN {
                                        Text("Kurs NBP z \(rateDate): \(CashRate.format(rate)) zł/\(entry.currency.rawValue)")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                if let account = entry.account {
                                    Text("\(account.title) · \(entry.platform ?? "Brak platformy")")
                                        .foregroundStyle(entry.platform == nil ? .orange : .secondary)
                                }
                            }.font(.caption)
                            if entry.kind == .dividend, document.dividendCompany(named: entry.name) == nil {
                                Label("Nie znaleziono spółki „\(entry.name)” na liście Akcje. Popraw wpis i wybierz właściwy ticker.",
                                      systemImage: "exclamationmark.triangle")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            if entry.amountPLNCents == nil,
                               let rateError = store.investmentIncomeRateErrors[entry.id] {
                                Text(rateError).font(.caption).foregroundStyle(.red)
                            }
                        }.padding(.vertical, 4)
                        Divider()
                    }
                }
            } else {
                ContentUnavailableView("Brak wpływów", systemImage: "chart.bar")
            }

            Divider()
            HStack {
                Text("Gotówka na rachunkach maklerskich").font(.title2.bold())
                Spacer()
                Button("Dodaj rachunek", systemImage: "plus") {
                    editedAccount = BrokerCashAccount(id: UUID().uuidString, account: .brokerage,
                        platform: "", currency: .pln, openingDate: LoanDates.format(
                            Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()),
                        openingBalanceCents: 0, movements: [])
                }
            }
            Text("Ustaw saldo początkowe i jego datę. Wpłaty, wypłaty, transakcje akcji oraz przypisane wpływy po tej dacie zmieniają saldo w danej walucie.")
                .foregroundStyle(.secondary)
            if document.allBrokerCashAccounts.isEmpty {
                Text("Brak skonfigurowanych sald. Historyczne dywidendy bez platformy nie zasilają żadnego rachunku.")
                    .foregroundStyle(.secondary)
            }
            ForEach(document.allBrokerCashAccounts) { account in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(account.account.title) · \(account.platform) · \(account.currency.rawValue)").font(.headline)
                        Spacer()
                        if let balance = account.balanceCents(in: document),
                           !account.hasCashLocationOverlap(in: document) {
                            Text(incomeAmount(balance, account.currency))
                                .foregroundStyle(balance < 0 ? .red : .primary)
                        } else { Text("Saldo wymaga uzgodnienia").foregroundStyle(.orange) }
                        Button("Dodaj wpłatę lub wypłatę", systemImage: "plus") {
                            editedMovement = MovementDraft(accountID: account.id,
                                movement: BrokerCashMovement(id: UUID().uuidString,
                                    date: LoanDates.format(Date()), kind: .deposit, amountCents: 0, note: ""))
                        }
                        Button("Edytuj rachunek", systemImage: "pencil") { editedAccount = account }.labelStyle(.iconOnly)
                        Button("Usuń rachunek", systemImage: "trash") { accountToDelete = account }.labelStyle(.iconOnly)
                    }
                    Text("Saldo na \(account.openingDate): \(incomeAmount(account.openingBalanceCents, account.currency))")
                        .foregroundStyle(.secondary)
                    if account.hasUnassignedTrades(in: document) {
                        Label("Transakcje akcji bez platformy mogą należeć do tego rachunku. Uzupełnij platformy, aby wycenić saldo.",
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    if account.hasUnassignedIncome(in: document) {
                        Label("Wpływy bez platformy mogą należeć do tego rachunku. Przypisz je, aby wycenić saldo.",
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    if account.hasCashLocationOverlap(in: document) {
                        Label("Tę samą platformę i walutę zapisano także w Gotówce. Rozdziel pozycje, aby uniknąć podwójnego liczenia.",
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    ForEach(account.movements.sorted { $0.date > $1.date }) { movement in
                        HStack {
                            Text(movement.date)
                            Text(movement.kind.title)
                            Text(movement.note).foregroundStyle(.secondary)
                            Spacer()
                            Text(incomeAmount(movement.amountCents, account.currency))
                            Button("Edytuj operację", systemImage: "pencil") {
                                editedMovement = MovementDraft(accountID: account.id, movement: movement)
                            }.labelStyle(.iconOnly)
                            Button("Usuń operację", systemImage: "trash") {
                                movementToDelete = MovementDraft(accountID: account.id, movement: movement)
                            }.labelStyle(.iconOnly)
                        }
                    }
                }.padding().background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .sheet(item: $editedIncome) { entry in
            InvestmentIncomeEditor(entry: entry, platforms: platforms, stocks: document.allStockInstruments
                .sorted { $0.symbol < $1.symbol }, resolve: { document.dividendCompany(named: $0) }) { updated in
                guard store.document.upsertInvestmentIncome(updated) else { error = "Niepoprawne dane wpływu."; return }
                store.save()
            }
        }
        .sheet(item: $editedAccount) { account in
            BrokerCashAccountEditor(account: account, platforms: platforms) { updated in
                guard store.document.upsertBrokerCashAccount(updated) else { return false }
                store.save()
                return true
            }
        }
        .sheet(item: $editedMovement) { draft in
            BrokerCashMovementEditor(draft: draft) { updated in
                guard store.document.upsertBrokerCashMovement(updated.movement, accountID: updated.accountID)
                else { return false }
                store.save()
                return true
            }
        }
        .confirmationDialog("Usunąć wpływ?", isPresented: Binding(get: { incomeToDelete != nil }, set: { if !$0 { incomeToDelete = nil } })) {
            Button("Usuń", role: .destructive) {
                if let incomeToDelete { _ = store.document.removeInvestmentIncome(id: incomeToDelete.id); store.save() }
                incomeToDelete = nil
            }
        }
        .confirmationDialog("Usunąć rachunek?", isPresented: Binding(get: { accountToDelete != nil }, set: { if !$0 { accountToDelete = nil } })) {
            Button("Usuń", role: .destructive) {
                if let accountToDelete { _ = store.document.removeBrokerCashAccount(id: accountToDelete.id); store.save() }
                accountToDelete = nil
            }
        }
        .confirmationDialog("Usunąć operację?", isPresented: Binding(get: { movementToDelete != nil }, set: { if !$0 { movementToDelete = nil } })) {
            Button("Usuń", role: .destructive) {
                if let movementToDelete { _ = store.document.removeBrokerCashMovement(id: movementToDelete.id,
                    accountID: movementToDelete.accountID); store.save() }
                movementToDelete = nil
            }
        }
        .alert("Błąd", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
}

private struct MovementDraft: Identifiable {
    var accountID: String
    var movement: BrokerCashMovement
    var id: String { movement.id }
}

private struct InvestmentIncomeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var entry: InvestmentIncome
    let platforms: [String]
    let stocks: [StockInstrument]
    let resolve: (String) -> StockInstrument?
    let onSave: (InvestmentIncome) -> Void
    @State private var amount = ""
    @State private var amountPLN = ""
    @State private var withheldTax = ""
    @State private var fetching = false
    @State private var rateError: String?
    @State private var rateInfo: String?
    @State private var fetchedAmountPLN: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Wpływ z inwestycji").font(.title2.bold())
            Form {
                TextField("Data (RRRR-MM-DD)", text: $entry.date)
                Picker("Rodzaj", selection: $entry.kind) {
                    ForEach(InvestmentIncomeKind.allCases) { Text($0.title).tag($0) }
                }
                if entry.kind == .dividend {
                    Picker("Spółka (z listy Akcje)", selection: Binding(
                        get: { resolve(entry.name)?.symbol ?? "" },
                        set: { entry.name = $0 })) {
                        Text("Wybierz spółkę").tag("")
                        ForEach(stocks) { Text("\($0.symbol) · \($0.name)").tag($0.symbol) }
                    }
                    if stocks.isEmpty {
                        Label("Lista Akcje jest pusta. Najpierw dodaj spółkę w zakładce Akcje.",
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else if !entry.name.trimmingCharacters(in: .whitespaces).isEmpty && resolve(entry.name) == nil {
                        Label("„\(entry.name)” nie jest na liście Akcje. Wybierz spółkę z listy.",
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                } else {
                    TextField("Nazwa", text: $entry.name)
                }
                Picker("Waluta", selection: $entry.currency) {
                    ForEach(CashCurrency.allCases) { Text($0.rawValue).tag($0) }
                }
                TextField("Kwota", text: $amount)
                if entry.kind == .dividend {
                    TextField("Pobrany podatek (\(entry.currency.rawValue), opcjonalnie)", text: $withheldTax)
                }
                if entry.currency != .pln {
                    HStack {
                        TextField("Równowartość w PLN", text: $amountPLN)
                        Button(fetching ? "Pobieranie…" : "Kurs NBP z dnia wpływu") {
                            Task { await fetchRate() }
                        }.disabled(fetching || !PropertyPeriod.isValid(entry.date) || entry.date.count != 10)
                    }
                    if let rateInfo { Text(rateInfo).foregroundStyle(.secondary) }
                }
                Picker("Rachunek", selection: Binding(get: { entry.account?.rawValue ?? "none" },
                    set: { entry.account = StockAccount(rawValue: $0); if entry.account == nil { entry.platform = nil } })) {
                    Text("Poza maklerem").tag("none")
                    ForEach(StockAccount.allCases) { Text($0.title).tag($0.rawValue) }
                }
                if entry.account != nil {
                    TextField("Platforma (Bossa, XTB, Revolut…)", text: Binding(get: { entry.platform ?? "" },
                        set: { entry.platform = $0.isEmpty ? nil : $0 }))
                    if !platforms.isEmpty {
                        Picker("Znana platforma", selection: Binding(get: { entry.platform ?? "" },
                            set: { entry.platform = $0.isEmpty ? nil : $0 })) {
                            Text("Wybierz").tag("")
                            ForEach(platforms, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
            }
            if let rateError { Text(rateError).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let parsed = Money.parse(amount) else { return }
                    entry.amountCents = parsed
                    entry.amountPLNCents = entry.currency == .pln ? nil : Money.parse(amountPLN)
                    entry.withheldTaxCents = entry.kind == .dividend ? Money.parse(withheldTax) : nil
                    if onSaveIfValid() { dismiss() }
                }.buttonStyle(.borderedProminent)
                    .disabled(Money.parse(amount) == nil || Money.parse(amount) == 0 ||
                        (entry.currency != .pln && !amountPLN.isEmpty && Money.parse(amountPLN) == nil) ||
                        (entry.kind == .dividend && !withheldTax.isEmpty && Money.parse(withheldTax) == nil) ||
                        (entry.kind == .dividend && (entry.account == nil || resolve(entry.name) == nil)))
            }
        }.padding(24).frame(width: 670)
            .onAppear {
                amount = String(format: "%.2f", Double(entry.amountCents) / 100)
                withheldTax = entry.withheldTaxCents.map { String(format: "%.2f", Double($0) / 100) } ?? ""
                amountPLN = entry.amountPLNCents.map { String(format: "%.2f", Double($0) / 100) } ?? ""
                if let date = entry.fxRateDate, let rate = entry.fxRateTenThousandthsPLN {
                    rateInfo = "Kurs NBP z \(date): \(CashRate.format(rate)) zł/\(entry.currency.rawValue)"
                }
            }
            .onChange(of: entry.kind) { _, kind in
                // Switching to a dividend drops a free-text name that is not a company from the list.
                if kind == .dividend && resolve(entry.name) == nil { entry.name = "" }
            }
            .onChange(of: entry.date) { _, _ in clearRate() }
            .onChange(of: entry.currency) { _, _ in clearRate() }
            .onChange(of: amount) { old, _ in
                if !old.isEmpty { clearRate() }
            }
            .onChange(of: amountPLN) { old, new in
                if !old.isEmpty && old != new && new != fetchedAmountPLN {
                    rateInfo = nil
                    self.fetchedAmountPLN = nil
                    entry.fxRateDate = nil
                    entry.fxRateTenThousandthsPLN = nil
                }
            }
    }

    private func onSaveIfValid() -> Bool {
        if entry.kind == .dividend, let company = resolve(entry.name) { entry.name = company.symbol }
        guard entry.isValid else { rateError = "Sprawdź datę, nazwę i przypisanie rachunku."; return false }
        onSave(entry)
        return true
    }

    private func clearRate() {
        amountPLN = ""
        rateInfo = nil
        fetchedAmountPLN = nil
        entry.fxRateDate = nil
        entry.fxRateTenThousandthsPLN = nil
    }

    private func fetchRate() async {
        fetching = true
        defer { fetching = false }
        guard let date = LoanDates.formatter.date(from: entry.date),
              let cents = Money.parse(amount) else { return }
        let requestedDate = entry.date
        let requestedCurrency = entry.currency
        let requestedAmount = amount
        let requestedPLN = amountPLN
        do {
            let quote = try await NBPStockFXClient().fetchRate(currency: requestedCurrency.stockCurrency, on: date)
            guard entry.date == requestedDate, entry.currency == requestedCurrency,
                  amount == requestedAmount, amountPLN == requestedPLN else { return }
            guard let pln = quote.convertedCents(cents) else { throw StockFXError.invalidResponse }
            guard let rateUnits = CashRate.units(from: quote) else { throw StockFXError.invalidResponse }
            fetchedAmountPLN = String(format: "%.2f", Double(pln) / 100)
            amountPLN = fetchedAmountPLN ?? ""
            entry.fxRateDate = quote.effectiveDate
            entry.fxRateTenThousandthsPLN = rateUnits
            rateInfo = "Kurs NBP z \(quote.effectiveDate): \(CashRate.format(rateUnits)) zł/\(entry.currency.rawValue)"
            rateError = nil
        } catch { rateError = error.localizedDescription }
    }
}

private struct BrokerCashAccountEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var account: BrokerCashAccount
    let platforms: [String]
    let onSave: (BrokerCashAccount) -> Bool
    @State private var opening = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Gotówka na rachunku").font(.title2.bold())
            Form {
                Picker("Typ rachunku", selection: $account.account) {
                    ForEach(StockAccount.allCases) { Text($0.title).tag($0) }
                }
                TextField("Platforma", text: $account.platform)
                if !platforms.isEmpty {
                    Picker("Znana platforma", selection: $account.platform) {
                        Text("Wybierz").tag("")
                        ForEach(platforms, id: \.self) { Text($0).tag($0) }
                    }
                }
                Picker("Waluta", selection: $account.currency) {
                    ForEach(CashCurrency.allCases) { Text($0.rawValue).tag($0) }
                }
                TextField("Data salda początkowego (RRRR-MM-DD)", text: $account.openingDate)
                TextField("Saldo początkowe", text: $opening)
            }
            Text("Saldo początkowe oznacza stan na koniec podanego dnia. Operacje z tej daty są już w nim zawarte; historia liczy się od następnego dnia.")
                .foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    account.openingBalanceCents = Money.parse(opening) ?? -1
                    guard account.isValid else { error = "Sprawdź platformę, datę, saldo i daty operacji."; return }
                    if onSave(account) { dismiss() }
                    else { error = "Ten rachunek i waluta są już zapisane." }
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 620)
            .onAppear { opening = String(format: "%.2f", Double(account.openingBalanceCents) / 100) }
    }
}

private struct BrokerCashMovementEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: MovementDraft
    let onSave: (MovementDraft) -> Bool
    @State private var amount = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Operacja gotówkowa").font(.title2.bold())
            Form {
                TextField("Data (RRRR-MM-DD)", text: $draft.movement.date)
                Picker("Rodzaj", selection: $draft.movement.kind) {
                    ForEach(BrokerCashMovementKind.allCases) { Text($0.title).tag($0) }
                }
                TextField("Kwota", text: $amount)
                TextField("Opis", text: $draft.movement.note)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    draft.movement.amountCents = Money.parse(amount) ?? 0
                    if onSave(draft) { dismiss() }
                    else { error = "Data musi być późniejsza niż data salda początkowego." }
                }.buttonStyle(.borderedProminent)
                    .disabled(Money.parse(amount) == nil || Money.parse(amount) == 0)
            }
        }.padding(24).frame(width: 520)
            .onAppear { amount = String(format: "%.2f", Double(draft.movement.amountCents) / 100) }
    }
}
