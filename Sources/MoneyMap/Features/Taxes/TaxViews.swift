import SwiftUI
import UniformTypeIdentifiers

enum TaxFormat {
    static func amount(_ cents: Int) -> String { cents == 0 ? "nie dotyczy" : Money.format(cents) }

    static func input(_ cents: Int) -> String {
        String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
    }

    /// "2026-06-22" → "22.06.2026".
    static func day(_ text: String?) -> String {
        guard let text, text.count == 10 else { return "—" }
        return "\(text.suffix(2)).\(text.dropFirst(5).prefix(2)).\(text.prefix(4))"
    }

    static var today: String { LoanDates.format(Date()) }
}

/// A payment being edited, or a new one for a period without a payment.
private enum TaxColumns {
    static let period: CGFloat = 92
    static let name: CGFloat = 110
    static let amount: CGFloat = 110
    static let date: CGFloat = 88
    static let status: CGFloat = 110
    static let button: CGFloat = 24
}

struct TaxPaymentDraft: Identifiable {
    var payment: TaxPayment
    var isNew: Bool
    var id: String { payment.id }
}

private enum TaxStatusFilter: String, CaseIterable, Identifiable {
    case all = "Wszystkie", due = "Do zapłaty", paid = "Zapłacono", remitted = "Umorzono", missing = "Do uzupełnienia"
    var id: String { rawValue }
}

private enum TaxListItem: Identifiable {
    case payment(TaxPayment)
    case missing(TaxPeriodDue)

    var id: String {
        switch self {
        case .payment(let payment): "payment:\(payment.id)"
        case .missing(let due): "missing:\(due.id)"
        }
    }
    var taxID: String {
        switch self {
        case .payment(let payment): payment.taxID
        case .missing(let due): due.taxID
        }
    }
    var period: TaxPeriod {
        switch self {
        case .payment(let payment): payment.period
        case .missing(let due): due.period
        }
    }
    var dueDate: String {
        switch self {
        case .payment(let payment): payment.dueDate
        case .missing(let due): due.dueDate
        }
    }
}

struct TaxWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var editedPayment: TaxPaymentDraft?
    @State private var showsSettings = false
    @State private var isImporting = false
    @State private var importPlan: TaxImportPlan?
    @State private var taxFilter = ""
    @State private var statusFilter = TaxStatusFilter.all
    @State private var expandedYears: Set<String> = []

    private var document: BudgetDocument { store.document }
    private var today: String { TaxFormat.today }
    private var contextKind: FinanceContextKind {
        store.file.context(id: store.activeContextID)?.kind ?? .personal
    }
    private var missing: [TaxPeriodDue] { document.missingTaxPeriods(asOf: today) }

    private var upcoming: [TaxListItem] {
        guard let nextMonth = TaxMonth.adding(1, to: String(today.prefix(7))) else { return [] }
        let payments = document.allTaxPayments.filter {
            $0.status == .due && $0.amountCents > 0 && String($0.dueDate.prefix(7)) <= nextMonth
        }
        return (payments.map(TaxListItem.payment) + missing.map(TaxListItem.missing)).sorted { $0.dueDate < $1.dueDate }
    }

    private var listItems: [TaxListItem] {
        var items: [TaxListItem] = []
        if statusFilter == .all || statusFilter == .missing { items += missing.map(TaxListItem.missing) }
        if statusFilter != .missing {
            items += document.allTaxPayments.filter { payment in
                switch statusFilter {
                case .all, .missing: true
                case .due: payment.status == .due
                case .paid: payment.status == .paid
                case .remitted: payment.status == .remitted
                }
            }.map(TaxListItem.payment)
        }
        return items.filter { taxFilter.isEmpty || $0.taxID == taxFilter }
            .sorted { $0.period.start == $1.period.start ? $0.dueDate > $1.dueDate : $0.period.start > $1.period.start }
    }

    private var years: [(year: String, items: [TaxListItem])] {
        Dictionary(grouping: listItems) { String($0.period.end.prefix(4)) }
            .map { ($0.key, $0.value) }
            .sorted { $0.year > $1.year }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Podatki").font(.largeTitle.bold())
                    Text("Terminy i płatności podatków oraz składek. Kwoty wpisujesz sam; Money Map ich nie wylicza.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { isImporting = true } label: { Label("Importuj z arkusza", systemImage: "square.and.arrow.down") }
                Button { showsSettings = true } label: { Label("Ustaw podatki", systemImage: "slider.horizontal.3") }
                    .buttonStyle(.borderedProminent)
            }
            if document.allTaxes.isEmpty {
                ContentUnavailableView {
                    Label("Brak podatków", systemImage: "doc.text")
                } description: {
                    Text("Wskaż podatki, które płacisz, albo zaimportuj historię z arkusza.")
                } actions: {
                    Button("Ustaw podatki") { showsSettings = true }.buttonStyle(.borderedProminent)
                    Button("Importuj z arkusza") { isImporting = true }
                }
                .frame(maxWidth: .infinity, minHeight: 280)
            } else {
                upcomingCard
                TaxPaidSummaryCard(document: document)
                filters
                if years.isEmpty {
                    Text("Brak płatności dla wybranych filtrów.").foregroundStyle(.secondary)
                } else {
                    paymentList
                }
            }
        }
        .sheet(item: $editedPayment) { draft in
            TaxPaymentEditor(draft: draft, tax: document.tax(id: draft.payment.taxID))
        }
        .sheet(isPresented: $showsSettings) {
            TaxSettingsSheet(contextID: store.activeContextID)
        }
        .sheet(item: Binding(get: { importPlan.map(IdentifiedPlan.init) }, set: { importPlan = $0?.plan })) { item in
            TaxImportSheet(plan: item.plan, contextID: store.activeContextID)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            importSheet(result)
        }
    }

    private var upcomingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Najbliższe terminy").font(.headline)
                Spacer()
                let sum = upcoming.reduce(0) { total, item in
                    if case .payment(let payment) = item { return total + payment.amountCents }
                    return total
                }
                if sum > 0 { Text("Razem do zapłaty: \(Money.format(sum))").monospacedDigit() }
            }
            if upcoming.isEmpty {
                Text("Nic do zapłaty do końca przyszłego miesiąca.").foregroundStyle(.secondary)
            } else {
                ForEach(upcoming) { item in row(item) }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
    }

    private var filters: some View {
        HStack {
            Picker("Podatek", selection: $taxFilter) {
                Text("Wszystkie").tag("")
                ForEach(document.allTaxes) { Text($0.name).tag($0.id) }
            }
            .frame(maxWidth: 280)
            Picker("Status", selection: $statusFilter) {
                ForEach(TaxStatusFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .frame(maxWidth: 260)
            Spacer()
        }
    }

    private var paymentList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Okres").frame(width: TaxColumns.period, alignment: .leading)
                Text("Podatek").frame(minWidth: TaxColumns.name, maxWidth: .infinity, alignment: .leading)
                Text("Kwota").frame(width: TaxColumns.amount, alignment: .trailing)
                Text("Termin").frame(width: TaxColumns.date, alignment: .leading)
                Text("Status").frame(width: TaxColumns.status, alignment: .leading)
                Text("Zapłacono").frame(width: TaxColumns.date, alignment: .leading)
                Color.clear.frame(width: TaxColumns.button)
            }
            .font(.caption.bold()).foregroundStyle(.secondary).padding(12)
            Divider()
            ForEach(Array(years.enumerated()), id: \.element.year) { index, group in
                let isOpen = expandedYears.contains(group.year) || (index == 0 && !expandedYears.contains("-" + group.year))
                Button {
                    if index == 0 {
                        if isOpen { expandedYears.insert("-" + group.year) } else { expandedYears.remove("-" + group.year) }
                    } else if isOpen { expandedYears.remove(group.year) } else { expandedYears.insert(group.year) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right").frame(width: 12)
                        Text("\(group.year) · \(group.items.count) poz.").font(.headline)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .accessibilityLabel("Rok \(group.year), \(group.items.count) pozycji")
                .accessibilityValue(isOpen ? "rozwinięty" : "zwinięty")
                Divider()
                if isOpen {
                    ForEach(group.items) { item in
                        row(item)
                        Divider()
                    }
                }
            }
        }
        .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func row(_ item: TaxListItem) -> some View {
        let tax = document.tax(id: item.taxID)
        let name = tax?.name ?? "—"
        HStack {
            Text(item.period.title).frame(width: TaxColumns.period, alignment: .leading)
            Text(name).lineLimit(1).truncationMode(.tail)
                .frame(minWidth: TaxColumns.name, maxWidth: .infinity, alignment: .leading)
            switch item {
            case .payment(let payment):
                let overdue = payment.status == .due && payment.amountCents > 0 && payment.dueDate < today
                Text(TaxFormat.amount(payment.amountCents)).monospacedDigit()
                    .foregroundStyle(payment.amountCents == 0 ? .secondary : .primary)
                    .frame(width: TaxColumns.amount, alignment: .trailing)
                Text(TaxFormat.day(payment.dueDate)).foregroundStyle(overdue ? .red : .primary)
                    .frame(width: TaxColumns.date, alignment: .leading)
                Text(overdue ? "Po terminie" : payment.status.title)
                    .font(.caption.bold())
                    .foregroundStyle(overdue ? .red : payment.status == .paid ? .green : payment.status == .remitted ? .secondary : .orange)
                    .frame(width: TaxColumns.status, alignment: .leading)
                Text(TaxFormat.day(payment.paidDate)).frame(width: TaxColumns.date, alignment: .leading)
                Button { editedPayment = TaxPaymentDraft(payment: payment, isNew: false) } label: { Image(systemName: "pencil") }
                    .buttonStyle(.plain).frame(width: TaxColumns.button)
                    .accessibilityLabel("Edytuj \(name) za \(item.period.title)")
            case .missing(let due):
                let overdue = due.dueDate < today
                Text("—").foregroundStyle(.secondary).frame(width: TaxColumns.amount, alignment: .trailing)
                Text(TaxFormat.day(due.dueDate)).foregroundStyle(overdue ? .red : .primary)
                    .frame(width: TaxColumns.date, alignment: .leading)
                Text("Do uzupełnienia").font(.caption.bold()).foregroundStyle(overdue ? .red : .orange)
                    .frame(width: TaxColumns.status, alignment: .leading)
                Text("—").frame(width: TaxColumns.date, alignment: .leading)
                Button {
                    editedPayment = TaxPaymentDraft(payment: TaxPayment(
                        id: UUID().uuidString, taxID: due.taxID, periodStart: due.period.start,
                        periodEnd: due.period.end, amountCents: 0, dueDate: due.dueDate, status: .due), isNew: true)
                } label: { Image(systemName: "plus.circle") }
                    .buttonStyle(.plain).frame(width: TaxColumns.button)
                    .accessibilityLabel("Wpisz kwotę \(name) za \(item.period.title)")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func importSheet(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let text = try String(contentsOf: url, encoding: .utf8)
            let sheet = try TaxSheetParser.parse(text)
            guard !sheet.rows.isEmpty || !sheet.unreadAmounts.isEmpty else {
                store.errorMessage = "Arkusz nie zawiera żadnych kwot podatków."
                return
            }
            importPlan = TaxImportPlanner.plan(rows: sheet.rows, unreadAmounts: sheet.unreadAmounts,
                                               document: document, contextKind: contextKind)
        } catch {
            store.errorMessage = "Nie udało się wczytać arkusza: \(error.localizedDescription)"
        }
    }
}

private struct IdentifiedPlan: Identifiable {
    var plan: TaxImportPlan
    var id: String { plan.payments.first?.id ?? "empty" }
}

struct TaxPaymentEditor: View {
    @EnvironmentObject private var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    let draft: TaxPaymentDraft
    let tax: TaxObligation?
    @State private var amount: String
    @State private var status: TaxPaymentStatus
    @State private var dueDate: StoredDateInput
    @State private var paidDate: StoredDateInput
    @State private var error: String?
    @State private var confirmsDeletion = false

    init(draft: TaxPaymentDraft, tax: TaxObligation?) {
        self.draft = draft
        self.tax = tax
        _amount = State(initialValue: draft.isNew ? "" : TaxFormat.input(draft.payment.amountCents))
        _status = State(initialValue: draft.payment.status)
        _dueDate = State(initialValue: StoredDateInput(draft.payment.dueDate))
        _paidDate = State(initialValue: draft.payment.paidDate.map { StoredDateInput($0) } ?? StoredDateInput(date: Date()))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("\(tax?.name ?? "Podatek") · \(draft.payment.period.title)").font(.title2.bold())
            Form {
                TextField("Kwota (PLN; 0 = nie dotyczy)", text: $amount)
                Picker("Status", selection: $status) {
                    ForEach(TaxPaymentStatus.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    // Keeps the warning under the date instead of next to the button.
                    VStack(alignment: .leading) {
                        StoredDatePicker("Termin płatności", input: $dueDate)
                    }
                    if let tax {
                        Button("Przywróć z reguły") {
                            if let date = LoanDates.parse(tax.dueDate(for: draft.payment.period)) { dueDate.date = date }
                        }
                    }
                }
                if status != .due {
                    StoredDatePicker(status == .remitted ? "Data umorzenia" : "Data zapłaty", input: $paidDate)
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                if !draft.isNew {
                    Button("Usuń płatność", role: .destructive) { confirmsDeletion = true }
                }
                Spacer()
                Button("Anuluj") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Zapisz") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .confirmationDialog("Usunąć płatność?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button("Usuń płatność", role: .destructive) {
                if store.changeTaxes({ $0.removeTaxPayment(id: draft.payment.id) }) { dismiss() }
            }
            Button("Anuluj", role: .cancel) {}
        } message: { Text("Płatność zniknie też z Wydatków.") }
    }

    private func save() {
        guard let cents = Money.parse(amount), cents >= 0 else {
            error = "Podaj kwotę, np. 1234,56. Wpisz 0, jeśli w tym okresie nic nie płacisz."
            return
        }
        guard let dueDay = dueDate.text, status == .due || paidDate.text != nil else {
            error = StoredDateInput.missingMessage
            return
        }
        var payment = draft.payment
        payment.amountCents = cents
        payment.status = status
        payment.dueDate = dueDay
        payment.paidDate = status == .due ? nil : paidDate.text
        guard store.changeTaxes({ $0.upsertTaxPayment(payment) }) else {
            error = "Nie udało się zapisać płatności. Sprawdź, czy okres nie pokrywa się z inną płatnością tego podatku."
            return
        }
        dismiss()
    }
}
