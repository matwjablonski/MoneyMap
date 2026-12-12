import SwiftUI

private enum SavingsTab: String, CaseIterable, Identifiable {
    case accounts = "Konta"
    case deposits = "Lokaty"
    case bonds = "Obligacje"
    var id: String { rawValue }
}

private enum RateText {
    /// "5,25" → 525 basis points; nil when not a valid percentage in 0…100.
    static func parse(_ text: String) -> Int? {
        let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty, normalized.filter({ $0 == "." }).count <= 1,
              normalized.allSatisfy({ $0.isNumber || $0 == "." }),
              let value = Decimal(string: normalized), value >= 0, value <= 100 else { return nil }
        var scaled = value * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    static func format(_ basisPoints: Int) -> String {
        String(format: "%d,%02d", basisPoints / 100, basisPoints % 100)
    }

    static func display(_ basisPoints: Int) -> String { format(basisPoints) + "%" }
}

private func fmt(_ cents: Int, _ currency: CashCurrency) -> String { SavingsCurrency.format(cents, currency) }

private func plainAmount(_ cents: Int) -> String {
    String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

struct SavingsWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var tab: SavingsTab = .accounts
    @State private var editingAccount: SavingsAccount?
    @State private var editingDeposit: TermDeposit?
    @State private var editingBond: BondPosition?
    @State private var pendingDeletion: PendingDeletion?

    private struct PendingDeletion: Identifiable {
        let id: String
        let kind: SavingsTab
        let name: String
    }

    private var document: BudgetDocument { store.document }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Picker("Widok", selection: $tab) {
                    ForEach(SavingsTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                addButton
            }
            switch tab {
            case .accounts: accountsTab
            case .deposits: depositsTab
            case .bonds: bondsTab
            }
        }
        .sheet(item: $editingAccount) { account in
            SavingsAccountEditor(account: account) { saved in
                guard store.document.upsertSavingsAccount(saved) else { return false }
                store.save()
                return store.errorMessage == nil
            }
        }
        .sheet(item: $editingDeposit) { deposit in
            TermDepositEditor(deposit: deposit) { saved in
                guard store.document.upsertTermDeposit(saved) else { return false }
                store.save()
                return store.errorMessage == nil
            }
        }
        .sheet(item: $editingBond) { bond in
            BondEditor(bond: bond, quoteRate: { store.document.cashQuote(for: $0)?.rateTenThousandthsPLN }) { saved in
                guard store.document.upsertBondPosition(saved) else { return false }
                store.save()
                return store.errorMessage == nil
            }
        }
        .confirmationDialog("Usunąć pozycję?", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion) { item in
            Button("Usuń \(item.name)", role: .destructive) {
                switch item.kind {
                case .accounts: store.document.removeSavingsAccount(id: item.id)
                case .deposits: store.document.removeTermDeposit(id: item.id)
                case .bonds: store.document.removeBondPosition(id: item.id)
                }
                store.save()
            }
        } message: { _ in
            Text("Pozycja zniknie też z wartości netto i celów portfela.")
        }
    }

    private var addButton: some View {
        Button {
            let today = SavingsDates.text(SavingsDates.today())
            switch tab {
            case .accounts:
                editingAccount = SavingsAccount(id: UUID().uuidString, name: "", bank: "", balanceCents: 0,
                                                balanceDate: today)
            case .deposits:
                editingDeposit = TermDeposit(id: UUID().uuidString, name: "", bank: "", principalCents: 0,
                    annualRateBasisPoints: 0, startDate: today,
                    endDate: SavingsDates.text(SavingsDates.adding(months: 12, to: SavingsDates.date(today) ?? Date())),
                    capitalization: .atMaturity)
            case .bonds:
                editingBond = BondPosition(id: UUID().uuidString, name: "", kind: .treasury, units: 1,
                                           costCents: 0, currentValueCents: 0, valueDate: today)
            }
        } label: {
            Label(tab == .accounts ? "Dodaj konto" : tab == .deposits ? "Dodaj lokatę" : "Dodaj obligację",
                  systemImage: "plus")
        }
        .buttonStyle(.borderedProminent)
    }

    private func total(_ title: String, _ cents: Int) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(Money.format(cents)).font(.title3.bold()).monospacedDigit()
        }
        .padding(16)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
    }

    private func card<Content: View>(title: String, subtitle: String, badge: (String, Color)? = nil,
                                     edit: @escaping () -> Void, delete: @escaping () -> Void,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let badge { Text(badge.0).font(.caption.bold()).foregroundStyle(badge.1) }
                Button(action: edit) { Image(systemName: "pencil") }
                    .buttonStyle(.plain).help("Edytuj").accessibilityLabel("Edytuj \(title)")
                Button(role: .destructive, action: delete) { Image(systemName: "trash") }
                    .buttonStyle(.plain).help("Usuń").foregroundStyle(.red).accessibilityLabel("Usuń \(title)")
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.title3.bold()).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func missingRateNote(_ currencies: [CashCurrency]) -> some View {
        let codes = Array(Set(currencies.map(\.rawValue))).sorted()
        if !codes.isEmpty {
            Label("Brak kursu \(codes.joined(separator: ", ")). Pozycje w tych walutach nie są wliczone do sumy. Ustaw kurs w sekcji Gotówka.",
                  systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.orange)
        }
    }

    private func empty(_ title: String, _ symbol: String, _ text: String) -> some View {
        ContentUnavailableView(title, systemImage: symbol, description: Text(text))
            .frame(maxWidth: .infinity, minHeight: 240)
    }

    // MARK: Accounts

    @ViewBuilder private var accountsTab: some View {
        let accounts = document.allSavingsAccounts
        if accounts.isEmpty {
            empty("Brak kont oszczędnościowych", "banknote", "Dodaj konto i wpisz jego saldo.")
        } else {
            total("Razem na kontach (w PLN)", accounts.compactMap { $0.valuePLNCents(in: document) }.reduce(0, +))
            missingRateNote(accounts.filter { $0.valuePLNCents(in: document) == nil }.map(\.effectiveCurrency))
            ForEach(accounts) { account in
                card(title: account.name, subtitle: account.bank.isEmpty ? "Konto oszczędnościowe" : account.bank,
                     edit: { editingAccount = account },
                     delete: { pendingDeletion = PendingDeletion(id: account.id, kind: .accounts, name: account.name) }) {
                    HStack(spacing: 14) {
                        metric("Saldo z \(account.balanceDate)", fmt(account.balanceCents, account.effectiveCurrency))
                        if account.effectiveCurrency != .pln {
                            metric("Wartość w PLN", account.valuePLNCents(in: document).map(Money.format) ?? "brak kursu")
                        }
                        metric("Oprocentowanie", account.annualRateBasisPoints.map(RateText.display) ?? "—")
                        metric("Odsetki w skali roku (brutto)",
                               account.projectedYearlyInterestCents.map { fmt($0, account.effectiveCurrency) } ?? "—")
                    }
                }
            }
        }
    }

    // MARK: Deposits

    @ViewBuilder private var depositsTab: some View {
        let deposits = document.allTermDeposits
        if deposits.isEmpty {
            empty("Brak lokat", "lock", "Dodaj lokatę z kwotą, oprocentowaniem i terminem.")
        } else {
            let open = deposits.filter { $0.isClosed != true }
            total("Wartość otwartych lokat dziś (brutto)", open.reduce(0) { $0 + $1.valueCents() })
            Text("Wartości lokat są liczone brutto, przed podatkiem od zysków kapitałowych, metodą rzeczywista liczba dni / 365 (w roku przestępnym odsetki są więc minimalnie wyższe). Mogą się różnić od wyciągu z banku.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(deposits) { deposit in
                let status = deposit.status()
                card(title: deposit.name, subtitle: deposit.bank.isEmpty ? "Lokata" : deposit.bank,
                     badge: (status.title, status == .matured ? .orange : status == .closed ? .secondary : .green),
                     edit: { editingDeposit = deposit },
                     delete: { pendingDeletion = PendingDeletion(id: deposit.id, kind: .deposits, name: deposit.name) }) {
                    HStack(spacing: 14) {
                        metric("Wpłacono", Money.format(deposit.principalCents))
                        metric("Wartość dziś", Money.format(deposit.valueCents()))
                        metric("Na koniec lokaty", Money.format(deposit.valueAtMaturityCents))
                        metric("Odsetki na koniec", Money.format(deposit.interestAtMaturityCents))
                    }
                    Text("\(RateText.display(deposit.annualRateBasisPoints)) · kapitalizacja: \(deposit.capitalization.title.lowercased()) · \(deposit.startDate) → \(deposit.endDate)")
                        .font(.caption).foregroundStyle(.secondary)
                    if status == .matured {
                        Label("Termin minął. Zamknij lokatę w edycji, gdy środki wrócą na konto.", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    // MARK: Bonds

    @ViewBuilder private var bondsTab: some View {
        let bonds = document.allBondPositions
        if bonds.isEmpty {
            empty("Brak obligacji", "doc.text", "Dodaj obligacje i wpisz ich bieżącą wartość z konta maklerskiego lub banku.")
        } else {
            total("Razem w obligacjach (w PLN)", bonds.compactMap { $0.valuePLNCents(in: document) }.reduce(0, +))
            missingRateNote(bonds.filter { $0.valuePLNCents(in: document) == nil }.map(\.effectiveCurrency))
            Text("Cenę brudną (kurs plus narosłe odsetki) za sztukę wpisujesz ręcznie, wartość liczy się jako sztuki × cena. Po \(BondPosition.staleAfterDays) dniach od ostatniej aktualizacji pojawia się ostrzeżenie.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(bonds) { bond in
                card(title: bond.name, subtitle: "\(bond.kind.title) · \(bond.units) szt.",
                     badge: bond.isMatured() ? ("Po wykupie", .orange) : nil,
                     edit: { editingBond = bond },
                     delete: { pendingDeletion = PendingDeletion(id: bond.id, kind: .bonds, name: bond.name) }) {
                    HStack(spacing: 14) {
                        metric("Koszt zakupu", fmt(bond.costCents, bond.effectiveCurrency))
                        if let price = bond.effectivePriceTicks {
                            metric("Cena brudna za szt.", SavingsCurrency.formatPrice(price, bond.effectiveCurrency))
                            if bond.effectiveCurrency != .pln {
                                metric("Cena brudna w PLN", bond.pricePLNTicks(in: document)
                                    .map { SavingsCurrency.formatPrice($0, .pln) } ?? "brak kursu")
                            }
                        }
                        metric("Wartość z \(bond.valueDate)", fmt(bond.currentValueCents, bond.effectiveCurrency))
                        if bond.effectiveCurrency != .pln {
                            metric("Wartość w PLN", bond.valuePLNCents(in: document).map(Money.format) ?? "brak kursu")
                        }
                        metric("Zysk względem kosztu", fmt(bond.gainCents, bond.effectiveCurrency))
                    }
                    let details = [bond.rateDescription, bond.maturityDate.map { "wykup \($0)" }]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                    if !details.isEmpty {
                        Text(details).font(.caption).foregroundStyle(.secondary)
                    }
                    if bond.isStale() {
                        Label("Wartość sprzed \(bond.ageInDays() ?? 0) dni. Zaktualizuj ją w edycji.", systemImage: "clock.badge.exclamationmark")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }
        }
    }
}

// MARK: Editors

private struct SavingsAccountEditor: View {
    @Environment(\.dismiss) private var dismiss
    let account: SavingsAccount
    let onSave: (SavingsAccount) -> Bool
    @State private var name: String
    @State private var bank: String
    @State private var balance: String
    @State private var date: String
    @State private var rate: String
    @State private var currency: CashCurrency
    @State private var saveError = false

    init(account: SavingsAccount, onSave: @escaping (SavingsAccount) -> Bool) {
        self.account = account; self.onSave = onSave
        _name = State(initialValue: account.name)
        _bank = State(initialValue: account.bank)
        _balance = State(initialValue: account.balanceCents == 0 ? "" : plainAmount(account.balanceCents))
        _date = State(initialValue: account.balanceDate)
        _currency = State(initialValue: account.effectiveCurrency)
        _rate = State(initialValue: account.annualRateBasisPoints.map(RateText.format) ?? "")
    }

    private var rateValid: Bool { rate.trimmingCharacters(in: .whitespaces).isEmpty || RateText.parse(rate) != nil }
    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && Money.parse(balance) != nil
            && SavingsDates.date(date.trimmingCharacters(in: .whitespaces)) != nil && rateValid
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Konto oszczędnościowe").font(.title2.bold())
            TextField("Nazwa", text: $name)
            TextField("Bank", text: $bank)
            Picker("Waluta", selection: $currency) {
                ForEach(CashCurrency.allCases) { Text($0.rawValue).tag($0) }
            }
            TextField("Saldo (\(currency.rawValue))", text: $balance)
            TextField("Data salda (RRRR-MM-DD)", text: $date)
            TextField("Oprocentowanie roczne (%, opcjonalnie)", text: $rate)
            if !valid { Text("Uzupełnij nazwę, saldo (liczba), poprawną datę RRRR-MM-DD i ewentualnie oprocentowanie 0–100.").font(.caption).foregroundStyle(.secondary) }
            if saveError { Text("Nie udało się zapisać konta. Sprawdź, czy takie konto już nie istnieje, albo czy plik z danymi jest dostępny.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let cents = Money.parse(balance) else { return }
                    var updated = account
                    updated.name = name.trimmingCharacters(in: .whitespaces)
                    updated.bank = bank.trimmingCharacters(in: .whitespaces)
                    updated.balanceCents = cents
                    updated.currency = currency == .pln ? nil : currency
                    updated.balanceDate = date.trimmingCharacters(in: .whitespaces)
                    updated.annualRateBasisPoints = rate.trimmingCharacters(in: .whitespaces).isEmpty ? nil : RateText.parse(rate)
                    if onSave(updated) { dismiss() } else { saveError = true }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }
        .padding(24).frame(width: 500)
    }
}

private struct TermDepositEditor: View {
    @Environment(\.dismiss) private var dismiss
    let deposit: TermDeposit
    let onSave: (TermDeposit) -> Bool
    @State private var name: String
    @State private var bank: String
    @State private var principal: String
    @State private var rate: String
    @State private var start: String
    @State private var end: String
    @State private var capitalization: DepositCapitalization
    @State private var isClosed: Bool
    @State private var saveError = false

    init(deposit: TermDeposit, onSave: @escaping (TermDeposit) -> Bool) {
        self.deposit = deposit; self.onSave = onSave
        _name = State(initialValue: deposit.name)
        _bank = State(initialValue: deposit.bank)
        _principal = State(initialValue: deposit.principalCents == 0 ? "" : plainAmount(deposit.principalCents))
        _rate = State(initialValue: deposit.annualRateBasisPoints == 0 ? "" : RateText.format(deposit.annualRateBasisPoints))
        _start = State(initialValue: deposit.startDate)
        _end = State(initialValue: deposit.endDate)
        _capitalization = State(initialValue: deposit.capitalization)
        _isClosed = State(initialValue: deposit.isClosed == true)
    }

    private var candidate: TermDeposit? {
        guard let cents = Money.parse(principal), let basisPoints = RateText.parse(rate) else { return nil }
        var updated = deposit
        updated.name = name.trimmingCharacters(in: .whitespaces)
        updated.bank = bank.trimmingCharacters(in: .whitespaces)
        updated.principalCents = cents
        updated.annualRateBasisPoints = basisPoints
        updated.startDate = start.trimmingCharacters(in: .whitespaces)
        updated.endDate = end.trimmingCharacters(in: .whitespaces)
        updated.capitalization = capitalization
        updated.isClosed = isClosed ? true : nil
        return updated.isValid ? updated : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Lokata").font(.title2.bold())
            TextField("Nazwa", text: $name)
            TextField("Bank", text: $bank)
            TextField("Kwota lokaty (zł)", text: $principal)
            TextField("Oprocentowanie roczne (%)", text: $rate)
            TextField("Początek (RRRR-MM-DD)", text: $start)
            TextField("Koniec (RRRR-MM-DD)", text: $end)
            Picker("Kapitalizacja odsetek", selection: $capitalization) {
                ForEach(DepositCapitalization.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Lokata zamknięta (środki wróciły na konto)", isOn: $isClosed)
            if let candidate {
                Text("Na koniec lokaty: \(Money.format(candidate.valueAtMaturityCents)) brutto, odsetki \(Money.format(candidate.interestAtMaturityCents)).")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Uzupełnij nazwę, kwotę, oprocentowanie i poprawne daty RRRR-MM-DD (koniec po początku, najwyżej 50 lat).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if saveError { Text("Nie udało się zapisać lokaty.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let candidate else { return }
                    if onSave(candidate) { dismiss() } else { saveError = true }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(candidate == nil)
            }
        }
        .padding(24).frame(width: 520)
    }
}

private struct BondEditor: View {
    @Environment(\.dismiss) private var dismiss
    let bond: BondPosition
    let onSave: (BondPosition) -> Bool
    let quoteRate: (CashCurrency) -> Int?
    @State private var name: String
    @State private var kind: BondKind
    @State private var units: String
    @State private var cost: String
    @State private var price: String
    @State private var valueDate: String
    @State private var maturity: String
    @State private var rateDescription: String
    @State private var currency: CashCurrency
    @State private var saveError = false

    init(bond: BondPosition, quoteRate: @escaping (CashCurrency) -> Int?,
         onSave: @escaping (BondPosition) -> Bool) {
        self.bond = bond; self.onSave = onSave; self.quoteRate = quoteRate
        _name = State(initialValue: bond.name)
        _kind = State(initialValue: bond.kind)
        _currency = State(initialValue: bond.effectiveCurrency)
        _units = State(initialValue: String(bond.units))
        _cost = State(initialValue: bond.costCents == 0 ? "" : plainAmount(bond.costCents))
        _price = State(initialValue: bond.effectivePriceTicks.map {
            (Decimal($0) / 10_000).formatted(.number.locale(Locale(identifier: "pl_PL")).precision(.fractionLength(4))
                .grouping(.never))
        } ?? "")
        _valueDate = State(initialValue: bond.valueDate)
        _maturity = State(initialValue: bond.maturityDate ?? "")
        _rateDescription = State(initialValue: bond.rateDescription ?? "")
    }

    private var candidate: BondPosition? {
        guard let count = Int(units.trimmingCharacters(in: .whitespaces)),
              let costCents = Money.parse(cost), let priceTicks = PriceTicks.parse(price) else { return nil }
        var updated = bond
        updated.name = name.trimmingCharacters(in: .whitespaces)
        updated.kind = kind
        updated.currency = currency == .pln ? nil : currency
        updated.units = count
        updated.costCents = costCents
        updated.dirtyPriceTicks = priceTicks
        updated.currentValueCents = BondPosition.valueCents(units: count, priceTicks: priceTicks)
        updated.valueDate = valueDate.trimmingCharacters(in: .whitespaces)
        let trimmedMaturity = maturity.trimmingCharacters(in: .whitespaces)
        updated.maturityDate = trimmedMaturity.isEmpty ? nil : trimmedMaturity
        let trimmedRate = rateDescription.trimmingCharacters(in: .whitespaces)
        updated.rateDescription = trimmedRate.isEmpty ? nil : trimmedRate
        return updated.isValid ? updated : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Obligacja").font(.title2.bold())
            Picker("Rodzaj", selection: $kind) {
                ForEach(BondKind.allCases) { Text($0.title).tag($0) }
            }
            TextField("Nazwa lub seria (np. EDO0634)", text: $name)
            TextField("Liczba sztuk / jednostek", text: $units)
            Picker("Waluta", selection: $currency) {
                ForEach(CashCurrency.allCases) { Text($0.rawValue).tag($0) }
            }
            TextField("Koszt zakupu (\(currency.rawValue))", text: $cost)
            TextField("Cena brudna za sztukę (\(currency == .pln ? "zł" : currency.rawValue), 4 miejsca po przecinku)", text: $price)
            if let candidate, let ticks = candidate.dirtyPriceTicks {
                let plnRate = currency == .pln ? 10_000 : quoteRate(currency)
                Text("Wartość: \(SavingsCurrency.format(candidate.currentValueCents, currency))"
                     + (currency == .pln ? "" : plnRate.map {
                        ", cena w PLN: \(SavingsCurrency.formatPrice(SavingsCurrency.plnPriceTicks(ticks, rateTenThousandths: $0), .pln))"
                     } ?? ", brak kursu \(currency.rawValue) (ustaw w Gotówce)"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            TextField("Data wartości (RRRR-MM-DD)", text: $valueDate)
            TextField("Termin wykupu (RRRR-MM-DD, opcjonalnie)", text: $maturity)
            TextField("Oprocentowanie (opis, opcjonalnie)", text: $rateDescription)
            Text("Cena brudna to kurs plus narosłe odsetki od ostatniego kuponu, czyli kwota, którą dostałbyś przy sprzedaży. Aplikacja jej nie pobiera, więc aktualizuj ją okresowo.")
                .font(.caption).foregroundStyle(.secondary)
            if candidate == nil { Text("Uzupełnij nazwę, liczbę sztuk (całkowitą), koszt, wartość oraz poprawne daty RRRR-MM-DD.").font(.caption).foregroundStyle(.secondary) }
            if saveError { Text("Nie udało się zapisać obligacji. Sprawdź, czy plik z danymi jest dostępny.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let candidate else { return }
                    if onSave(candidate) { dismiss() } else { saveError = true }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(candidate == nil)
            }
        }
        .padding(24).frame(width: 540)
    }
}
