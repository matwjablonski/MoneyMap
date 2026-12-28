import SwiftUI

enum Section: String, CaseIterable, Identifiable {
    case overview = "Przegląd"
    case netWorth = "Wartość netto"
    case expenses = "Wydatki"
    case income = "Przychody"
    case loans = "Kredyty"
    case liabilities = "Zobowiązania"
    case taxes = "Podatki"
    case insurance = "Ubezpieczenia"
    case protectionMap = "Mapa ochrony"
    case investments = "Inwestycje"
    case investmentIncome = "Zyski z inwestycji"
    case watchlist = "Obserwowane"
    case advice = "Podpowiedzi"
    case realEstate = "Nieruchomości"
    case movables = "Majątek ruchomy"
    case cash = "Gotówka"
    case cashReport = "Raport kasowy"
    case savings = "Oszczędności"
    case settings = "Ustawienia"
    var id: String { rawValue }
    var usesMonth: Bool {
        switch self {
        case .overview, .expenses, .income, .loans: return true
        case .netWorth, .liabilities, .taxes, .insurance, .protectionMap, .investments, .investmentIncome, .watchlist, .advice,
             .realEstate, .movables, .cash, .cashReport, .savings, .settings: return false
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "chart.pie"
        case .netWorth: return "scale.3d"
        case .expenses: return "list.bullet.rectangle"
        case .income: return "arrow.down.left.circle"
        case .loans: return "building.columns"
        case .liabilities: return "creditcard"
        case .taxes: return "doc.text"
        case .insurance: return "checkmark.shield"
        case .protectionMap: return "shield.lefthalf.filled"
        case .investments: return "chart.line.uptrend.xyaxis"
        case .investmentIncome: return "chart.bar.xaxis"
        case .watchlist: return "bell.badge"
        case .advice: return "lightbulb"
        case .realEstate: return "house"
        case .movables: return "car"
        case .cash: return "banknote"
        case .cashReport: return "tray.full"
        case .savings: return "percent"
        case .settings: return "gearshape"
        }
    }
}

enum StatusFilter: String, CaseIterable, Identifiable {
    case all = "Wszystkie"
    case unpaid = "Do opłacenia"
    case paid = "Opłacone"
    case noPayment = "Brak płatności"

    var id: String { rawValue }

    func matches(_ entry: BudgetEntry, in month: String) -> Bool {
        switch self {
        case .all: return true
        case .unpaid: return entry.paymentStatus(in: month) == .unpaid
        case .paid: return entry.paymentStatus(in: month) == .paid
        case .noPayment: return entry.paymentStatus(in: month) == .noPayment
        }
    }
}

struct PendingEntryDeletion {
    let entry: BudgetEntry
    let month: String
}

struct PendingIncomeDeletion {
    let entry: IncomeEntry
    let month: String
}

struct BudgetView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var section: Section = .overview
    private var isCompany: Bool { store.file.context(id: store.activeContextID)?.kind == .limitedCompany }
    @State private var month = ""
    @State private var editedEntry: BudgetEntry?
    @State private var editedIncome: IncomeEntry?
    @State private var selectedLiabilityID = ""
    @State private var liabilityTab: LiabilityTab = .progress
    @State private var entryPendingDeletion: PendingEntryDeletion?
    @State private var incomePendingDeletion: PendingIncomeDeletion?
    @State private var editingReserve = false
    @State private var addingMonth = false
    @State private var search = ""
    @State private var incomeSearch = ""
    @State private var category = "Wszystkie"
    @State private var statusFilter: StatusFilter = .all

    private var document: BudgetDocument { store.document }
    private var selectedMonth: String { document.months.contains(month) ? month : (document.months.last ?? month) }
    /// A category missing from the active document (e.g. after a context switch) filters nothing.
    private var selectedCategory: String { document.categories.contains(category) ? category : "Wszystkie" }
    private var filteredEntries: [BudgetEntry] {
        document.visibleEntries(in: selectedMonth).filter { entry in
            (selectedCategory == "Wszystkie" || entry.category == selectedCategory) &&
            statusFilter.matches(entry, in: selectedMonth) &&
            (search.isEmpty || entry.name.localizedCaseInsensitiveContains(search) || entry.category.localizedCaseInsensitiveContains(search))
        }
    }
    private var filteredIncomeEntries: [IncomeEntry] {
        document.visibleIncomeEntries(in: selectedMonth).filter {
            incomeSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(incomeSearch)
        }
    }

    var body: some View {
        Group {
            if store.isLoading {
                ProgressView("Otwieranie budżetu…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.isLoadBlocked || store.hasPendingSave {
                recoveryView
            } else {
                NavigationSplitView {
                    List(Section.allCases.filter { $0 != .cashReport || isCompany }, selection: $section) { item in
                        Label(item.rawValue, systemImage: item.symbol)
                            .tag(item)
                    }
                    .safeAreaInset(edge: .top) {
                        ContextSwitcher()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .navigationTitle("Money Map")
                    .frame(minWidth: 180)
                } detail: {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        Divider()
                        ScrollView {
                            VStack(alignment: .leading, spacing: 24) {
                                switch section {
                                case .overview: overview
                                case .netWorth: NetWorthWorkspaceView()
                                case .expenses: expenses
                                case .income: incomes
                                case .loans: LoanWorkspaceView(month: selectedMonth)
                                case .liabilities: LiabilityWorkspaceView(selectedID: $selectedLiabilityID, tab: $liabilityTab)
                                case .taxes: TaxWorkspaceView()
                                case .insurance: InsuranceWorkspaceView()
                                case .protectionMap: ProtectionMapView()
                                case .investments: InvestmentWorkspaceView()
                                case .investmentIncome: InvestmentIncomeWorkspaceView()
                                case .watchlist: PriceWatchWorkspaceView(showAdvice: { section = .advice })
                                case .advice: PortfolioAdviceWorkspaceView(showWatchlist: { section = .watchlist })
                                case .realEstate: RealEstateWorkspaceView()
                                case .movables: MovablesWorkspaceView()
                                case .cash: CashWorkspaceView(onOpenCashReport: isCompany ? { section = .cashReport } : nil)
                                case .cashReport: CashReportWorkspaceView()
                                case .savings: SavingsWorkspaceView()
                                case .settings: FamilySettingsView()
                                }
                            }
                            .padding(28)
                        }
                    }
                    .background(Color(nsColor: .windowBackgroundColor))
                }
                .onChange(of: store.activeContextID) { _, _ in
                    if section == .cashReport && !isCompany { section = .overview }
                }
                .sheet(item: $editedEntry) { entry in
                    EntryEditor(entry: entry, month: selectedMonth, categories: document.categories) { updated in
                        if let index = store.document.entries.firstIndex(where: { $0.id == updated.id }) {
                            store.document.entries[index] = updated
                        } else {
                            store.document.entries.append(updated)
                        }
                        store.save()
                    }
                }
                .sheet(item: $editedIncome) { entry in
                    IncomeEditor(entry: entry, month: selectedMonth) { updated in
                        store.upsertIncomeEntry(updated)
                    }
                }
                .sheet(isPresented: $editingReserve) {
                    ReserveEditor(month: selectedMonth, reserve: document.reserve[selectedMonth]) { reserve in
                        store.document.reserve[selectedMonth] = reserve
                        store.save()
                    }
                }
                .sheet(isPresented: $addingMonth) {
                    if let next = document.nextMonth {
                        NewMonthSheet(month: next, sourceMonths: document.months, selectedSource: selectedMonth) { copyAmounts, sourceMonth in
                            if let added = store.document.addNextMonth(copyAmounts: copyAmounts, from: sourceMonth) {
                                store.save()
                                month = added
                            }
                        }
                    }
                }
                .confirmationDialog("Usunąć pozycję?", isPresented: Binding(
                    get: { entryPendingDeletion != nil },
                    set: { if !$0 { entryPendingDeletion = nil } }
                ), titleVisibility: .visible) {
                    Button("Usuń z miesiąca \(entryPendingDeletion?.month ?? "")", role: .destructive) {
                        if let pending = entryPendingDeletion {
                            store.removeEntry(id: pending.entry.id, from: pending.month)
                        }
                        entryPendingDeletion = nil
                    }
                    Button("Anuluj", role: .cancel) { entryPendingDeletion = nil }
                } message: {
                    Text("Pozycja „\(entryPendingDeletion?.entry.name ?? "")” zostanie usunięta tylko z miesiąca \(entryPendingDeletion?.month ?? ""). Pozostałe miesiące pozostaną bez zmian.")
                }
                .confirmationDialog("Usunąć przychód?", isPresented: Binding(
                    get: { incomePendingDeletion != nil },
                    set: { if !$0 { incomePendingDeletion = nil } }
                ), titleVisibility: .visible) {
                    Button("Usuń z miesiąca \(incomePendingDeletion?.month ?? "")", role: .destructive) {
                        if let pending = incomePendingDeletion {
                            store.removeIncomeEntry(id: pending.entry.id, from: pending.month)
                        }
                        incomePendingDeletion = nil
                    }
                    Button("Anuluj", role: .cancel) { incomePendingDeletion = nil }
                } message: {
                    Text("Przychód „\(incomePendingDeletion?.entry.name ?? "")” zostanie usunięty tylko z miesiąca \(incomePendingDeletion?.month ?? "").")
                }
                .alert("Błąd", isPresented: Binding(
                    get: { store.errorMessage != nil && !store.hasPendingSave && !store.isLoadBlocked },
                    set: { if !$0 && !store.hasPendingSave && !store.isLoadBlocked { store.errorMessage = nil } }
                )) {
                    Button("OK") { store.errorMessage = nil }
                } message: { Text(store.errorMessage ?? "") }
            }
        }
    }

    private var recoveryView: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.largeTitle)
            Text(store.isLoadBlocked ? "Nie udało się otworzyć budżetu" : "Zmiany nie zostały zapisane")
                .font(.title2.bold())
            Text(store.errorMessage ?? "Sprawdź plik budżetu i spróbuj ponownie.")
                .multilineTextAlignment(.center)
            if let path = store.pendingRecoveryPath {
                Text("Kopia oczekującej zmiany: \(path)")
                    .font(.caption).textSelection(.enabled)
            }
            if store.isLoadBlocked {
                Text(store.budgetFilePath).font(.caption).textSelection(.enabled)
                Button("Ponów odczyt") { store.retryLoad() }
                    .buttonStyle(.borderedProminent)
                Button("Wybierz folder budżetu…") {
                    guard let url = BudgetFolderPicker.choose() else { return }
                    Task {
                        do { try await store.useBudgetFolder(url) }
                        catch { store.errorMessage = error.localizedDescription }
                    }
                }
                if store.hasLocalBudget {
                    Button("Użyj danych lokalnych") {
                        do { try store.useLocalBudget() }
                        catch { store.errorMessage = error.localizedDescription }
                    }
                }
            } else {
                HStack {
                    Button(store.pendingRecoveryPath == nil ? "Odrzuć niezapisane zmiany" :
                        "Wczytaj wersję z dysku") { store.discardPendingSave() }
                    Button("Ponów zapis") { store.retryPendingSave() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(section.rawValue).font(.largeTitle.bold())
                Text(store.usesSelectedFolder ? "Domowy budżet · wybrany folder" : "Domowy budżet · dane lokalne")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if store.isSaving { ProgressView("Zapisywanie…").controlSize(.small) }
            if section.usesMonth {
                Picker("Miesiąc", selection: Binding(get: { selectedMonth }, set: { month = $0 })) {
                    ForEach(document.months, id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 155)
                .accessibilityLabel("Wybierz miesiąc")
                Button {
                    if document.months.isEmpty {
                        let components = Calendar.current.dateComponents([.year, .month], from: Date())
                        if let year = components.year, let monthNumber = components.month {
                            let firstMonth = String(format: "%04d-%02d", year, monthNumber)
                            if store.document.addFirstMonth(firstMonth) {
                                store.save()
                                month = firstMonth
                            }
                        }
                    } else {
                        addingMonth = true
                    }
                } label: {
                    Label("Dodaj miesiąc", systemImage: "plus")
                }
                .disabled(!document.months.isEmpty && document.nextMonth == nil)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 24) {
            OverviewFinanceView(document: document,
                                companyHoldings: store.familyCompanyHoldings,
                                showInvestments: { section = .investments },
                                showCash: { section = .cash },
                                showSavings: { section = .savings },
                                showInsurance: { section = .insurance },
                                showLoans: { section = .loans },
                                showLiabilities: { section = .liabilities },
                                showRealEstate: { section = .realEstate },
                                showMovables: { section = .movables },
                                showNetWorth: { section = .netWorth })
            Divider()
            Text("Budżet · \(selectedMonth)").font(.title2.bold())
            HStack(spacing: 14) {
                metric("Przychody", document.totalIncome(in: selectedMonth).map(Money.format) ?? "Brak danych", "arrow.down.left", .green)
                metric("Planowane wydatki", Money.format(document.total(in: selectedMonth)), "arrow.up.right", .orange)
                metric("Nieopłacone", Money.format(document.unpaid(in: selectedMonth)), "clock", .red)
                metric("Bilans z rezerwą", document.balance(in: selectedMonth).map(Money.format) ?? "Brak danych", "equal.circle", .blue)
            }
            HStack {
                Label("Rezerwa na koszty stałe / roczne: \(document.reserve[selectedMonth].map(Money.format) ?? "brak danych")", systemImage: "tray.full")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Przychody") { section = .income }
                Button("Edytuj rezerwę") { editingReserve = true }
            }
            if let source = document.sourceTotals[selectedMonth], source != document.total(in: selectedMonth) {
                Button { section = .expenses } label: {
                    Label("Suma z arkusza różni się od widocznych pozycji o \(Money.format(abs(source - document.total(in: selectedMonth)))). Zobacz porównanie w Wydatkach.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var sheetComparisonPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Porównanie z arkuszem").font(.title3.bold())
            if let source = document.sourceTotals[selectedMonth] {
                Text("Suma zapisana w arkuszu: \(Money.format(source))")
                let difference = source - document.total(in: selectedMonth)
                if difference != 0 {
                    Label("Różnica względem widocznych pozycji: \(Money.format(abs(difference))). \(difference > 0 ? "Arkusz zawiera wyższą sumę." : "Arkusz zawiera niższą sumę.")", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else {
                    Label("Sumy są zgodne", systemImage: "checkmark.circle").foregroundStyle(.green)
                }
            } else {
                Text("Brak sumy źródłowej dla tego miesiąca.").foregroundStyle(.secondary)
            }
            Text("Bilans wyliczamy z widocznych pozycji, dochodu i rezerwy. Puste komórki nie są wydatkiem.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private func metric(_ title: String, _ value: String, _ icon: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: icon).foregroundStyle(color).font(.title2)
            VStack(alignment: .leading, spacing: 5) {
                Text(value).font(.title2.bold()).minimumScaleFactor(0.7).lineLimit(1)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private var expenses: some View {
        VStack(alignment: .leading, spacing: 16) {
            BudgetMonthSummaryCard(summary: BudgetMonthSummary(document: document, month: selectedMonth),
                                   selectedCategory: selectedCategory) { selected in
                category = selectedCategory == selected ? "Wszystkie" : selected
            }
            filters
            Text("\(filteredEntries.count) pozycji · \(Money.format(filteredEntries.reduce(0) { $0 + ($1.amount(in: selectedMonth) ?? 0) }))")
                .foregroundStyle(.secondary)
            VStack(spacing: 0) {
                HStack {
                    Text("Nazwa").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Kategoria").frame(width: 150, alignment: .leading)
                    Text("Kwota").frame(width: 120, alignment: .trailing)
                    Text("Status").frame(width: 170, alignment: .leading)
                    Color.clear.frame(width: 68)
                }
                .font(.caption.bold()).foregroundStyle(.secondary).padding(12)
                Divider()
                ForEach(filteredEntries) { entry in
                    HStack {
                        Text(entry.name).frame(maxWidth: .infinity, alignment: .leading)
                        Text(entry.category).foregroundStyle(.secondary).frame(width: 150, alignment: .leading)
                        Text(entry.amount(in: selectedMonth).map(Money.format) ?? "—")
                            .monospacedDigit().frame(width: 120, alignment: .trailing)
                        status(for: entry).frame(width: 170, alignment: .leading)
                        HStack(spacing: 8) {
                            Button {
                                if let liabilityID = entry.plannedLiabilityID {
                                    selectedLiabilityID = liabilityID
                                    liabilityTab = .plan
                                    section = .liabilities
                                } else if entry.plannedInsurancePolicyID != nil {
                                    section = .insurance
                                } else if entry.plannedTaxPaymentID != nil {
                                    section = .taxes
                                }
                                else { editedEntry = entry }
                            } label: {
                                Image(systemName: entry.plannedTaxPaymentID != nil ? "doc.text"
                                      : entry.plannedInsurancePolicyID != nil ? "checkmark.shield"
                                      : entry.plannedLiabilityID == nil ? "pencil" : "calendar")
                            }
                                .buttonStyle(.plain)
                                .accessibilityLabel(entry.plannedTaxPaymentID != nil ? "Otwórz podatek \(entry.name)"
                                                    : entry.plannedInsurancePolicyID != nil ? "Otwórz polisę \(entry.name)"
                                                    : entry.plannedLiabilityID == nil ? "Edytuj \(entry.name)" : "Otwórz plan spłaty \(entry.name)")
                                .frame(width: 30)
                            if entry.plannedLiabilityID == nil && entry.plannedInsurancePolicyID == nil
                                && entry.plannedTaxPaymentID == nil {
                                Button(role: .destructive) { entryPendingDeletion = PendingEntryDeletion(entry: entry, month: selectedMonth) } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.red)
                                .accessibilityLabel("Usuń \(entry.name) z miesiąca \(selectedMonth)")
                                .frame(width: 30)
                            } else {
                                Color.clear.frame(width: 30)
                            }
                        }
                        .frame(width: 68)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    Divider()
                }
            }
            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
            sheetComparisonPanel
        }
    }

    private var incomes: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                TextField("Szukaj przychodu", text: $incomeSearch)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 300)
                Spacer()
                Button {
                    editedIncome = IncomeEntry(id: UUID().uuidString, name: "", amounts: [:])
                } label: {
                    Label("Dodaj przychód", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            Text("\(filteredIncomeEntries.count) przychodów · \(Money.format(filteredIncomeEntries.reduce(0) { $0 + ($1.amount(in: selectedMonth) ?? 0) }))")
                .foregroundStyle(.secondary)
            if let aggregate = document.visibleIncomeEntries(in: selectedMonth).first(where: { $0.isLegacyAggregate == true && $0.amount(in: selectedMonth) != nil }) {
                Text("Pozycja „\(aggregate.name)” zawiera dawną sumę. Gdy rozbijasz ją na źródła, pomniejsz tę pozycję, aby nie policzyć przychodów podwójnie.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                HStack {
                    Text("Nazwa").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Kwota").frame(width: 140, alignment: .trailing)
                    Color.clear.frame(width: 68)
                }
                .font(.caption.bold()).foregroundStyle(.secondary).padding(12)
                Divider()
                ForEach(filteredIncomeEntries) { entry in
                    HStack {
                        Text(entry.name).frame(maxWidth: .infinity, alignment: .leading)
                        Text(entry.amount(in: selectedMonth).map(Money.format) ?? "—")
                            .monospacedDigit().frame(width: 140, alignment: .trailing)
                        HStack(spacing: 8) {
                            Button { editedIncome = entry } label: { Image(systemName: "pencil") }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Edytuj przychód \(entry.name)")
                                .frame(width: 30)
                            Button(role: .destructive) {
                                incomePendingDeletion = PendingIncomeDeletion(entry: entry, month: selectedMonth)
                            } label: { Image(systemName: "trash") }
                                .buttonStyle(.plain)
                                .foregroundStyle(.red)
                                .accessibilityLabel("Usuń przychód \(entry.name) z miesiąca \(selectedMonth)")
                                .frame(width: 30)
                        }
                        .frame(width: 68)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    Divider()
                }
            }
            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                searchField
                categoryPicker
                statusPicker
                Spacer(minLength: 0)
                addEntryButton
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    searchField
                    Spacer()
                    addEntryButton
                }
                HStack(spacing: 16) {
                    categoryPicker
                    statusPicker
                    Spacer()
                }
            }
        }
    }

    private var searchField: some View {
        TextField("Szukaj pozycji", text: $search)
            .textFieldStyle(.roundedBorder)
            .frame(width: 300)
    }

    private var categoryPicker: some View {
        Picker("Kategoria", selection: Binding(get: { selectedCategory }, set: { category = $0 })) {
            Text("Wszystkie").tag("Wszystkie")
            ForEach(document.categories, id: \.self) { Text($0).tag($0) }
        }
        .frame(width: 220)
    }

    private var statusPicker: some View {
        Picker("Status", selection: $statusFilter) {
            ForEach(StatusFilter.allCases) { filter in
                Text(filter.rawValue).tag(filter)
            }
        }
        .frame(width: 220)
    }

    private var addEntryButton: some View {
        Button { editedEntry = BudgetEntry(id: UUID().uuidString, name: "", category: document.categories.first ?? "Inne", amounts: [:], paid: [:]) } label: {
            Label("Dodaj pozycję", systemImage: "plus")
        }
        .buttonStyle(.borderedProminent)
    }

    @ViewBuilder private func status(for entry: BudgetEntry) -> some View {
        switch entry.paymentStatus(in: selectedMonth) {
        case .paid:
                VStack(alignment: .leading, spacing: 4) {
                    Text("Opłacone").font(.caption.bold()).foregroundStyle(.green)
                    if entry.plannedInsurancePolicyID != nil || entry.plannedTaxPaymentID != nil {
                        Button("Cofnij opłacenie") {
                            if entry.plannedTaxPaymentID != nil {
                                store.unmarkTaxPaymentPaid(entryID: entry.id, in: selectedMonth)
                            } else {
                                store.unmarkInsurancePremiumPaid(entryID: entry.id, in: selectedMonth)
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .accessibilityLabel("Cofnij opłacenie \(entry.name)")
                    }
                }
        case .unpaid:
                VStack(alignment: .leading, spacing: 4) {
                    Text("Do opłacenia").font(.caption.bold()).foregroundStyle(.orange)
                    Button("Oznacz jako opłaconą") {
                        store.markPaid(entryID: entry.id, in: selectedMonth)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .accessibilityLabel("Oznacz \(entry.name) jako opłaconą")
                }
        case .noPayment:
            Text("—").foregroundStyle(.secondary)
        }
    }
}
