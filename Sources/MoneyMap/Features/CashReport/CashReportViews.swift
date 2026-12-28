import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum CashColumns {
    static let lp: CGFloat = 28
    static let date: CGFloat = 76
    static let number: CGFloat = 96
    static let amount: CGFloat = 96
    static let action: CGFloat = 24
}

/// An entry being edited in a report month; `isNew` decides the title and the delete button.
struct CashEntryDraft: Identifiable {
    var month: String
    var entry: CashReportEntry
    var isNew: Bool
    var id: String { entry.id }
}

/// The "Raport kasowy" section of a limited company.
struct CashReportWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var selectedMonth: String?
    @State private var editedEntry: CashEntryDraft?
    @State private var createsFirstReport = false
    @State private var editsOpeningBalance = false
    @State private var editsCompanyDetails = false
    @State private var confirmsReportDeletion = false
    @State private var message: String?

    private var document: BudgetDocument { store.document }
    private var context: FinanceContext? { store.file.context(id: store.activeContextID) }
    private var reports: [CashReport] { document.allCashReports }
    private var month: String? {
        if let selectedMonth, reports.contains(where: { $0.month == selectedMonth }) { return selectedMonth }
        return reports.last?.month
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Raport kasowy").font(.largeTitle.bold())
                Text("Tylko płatności gotówkowe spółki. Raport nie tworzy wpisów w Wydatkach; stan kasy liczy się do Gotówki.")
                    .foregroundStyle(.secondary)
            }
            if let month {
                HStack {
                    Picker("Raport", selection: Binding(get: { month }, set: { selectedMonth = $0 })) {
                        ForEach(reports.reversed()) { Text($0.number).tag($0.month) }
                    }
                    .frame(width: 150)
                    if let next = document.nextCashReportMonth {
                        Button { addReport(next) } label: { Label("Nowy raport", systemImage: "plus") }
                    }
                    Spacer()
                    Button { savePDF(month: month) } label: { Label("Zapisz PDF…", systemImage: "arrow.down.doc") }
                        .buttonStyle(.borderedProminent)
                }
            }
            if let month, let summary = document.cashReportSummary(month: month) {
                reportHeader(summary)
                table(summary)
                totals(summary)
                HStack {
                    Button {
                        editedEntry = CashEntryDraft(month: month, entry: CashReportEntry(
                            id: UUID().uuidString, date: defaultDate(in: month), documentNumber: "", counterparty: "",
                            description: "", costType: "", incomeCents: 0, expenseCents: 0), isNew: true)
                    } label: { Label("Dodaj operację", systemImage: "plus") }
                    Spacer()
                    if month == reports.last?.month {
                        Button("Usuń raport \(summary.report.number)", role: .destructive) { confirmsReportDeletion = true }
                    }
                }
            } else {
                ContentUnavailableView {
                    Label("Brak raportów kasowych", systemImage: "tray.full")
                } description: {
                    Text("Utwórz pierwszy raport: wybierz miesiąc i wpisz stan kasy na jego początek.")
                } actions: {
                    Button("Utwórz pierwszy raport") { createsFirstReport = true }.buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        .sheet(item: $editedEntry) { draft in CashReportEntryEditor(draft: draft) }
        .sheet(isPresented: $createsFirstReport) { FirstCashReportSheet { selectedMonth = $0 } }
        .sheet(isPresented: $editsOpeningBalance) { OpeningBalanceSheet() }
        .sheet(isPresented: $editsCompanyDetails) {
            if let context { CompanyDetailsSheet(context: context) }
        }
        .confirmationDialog("Usunąć raport \(reports.last?.number ?? "")?", isPresented: $confirmsReportDeletion,
                            titleVisibility: .visible) {
            Button("Usuń raport", role: .destructive) {
                if !store.changeCashReports({ $0.removeLastCashReport() }) { message = "Nie udało się usunąć raportu." }
                selectedMonth = nil
            }
            Button("Anuluj", role: .cancel) {}
        } message: { Text("Raport i wszystkie jego operacje zostaną usunięte.") }
        .alert("Raport kasowy", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    private func reportHeader(_ summary: CashReportSummary) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Raport kasowy nr \(summary.report.number)").font(.headline)
                Text("za okres \(summary.report.periodTitle)").foregroundStyle(.secondary)
                if summary.report.openingBalanceCents != nil {
                    Button("Zmień stan początkowy") { editsOpeningBalance = true }
                        .buttonStyle(.link)
                }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 2) {
                if let details = context?.companyDetails {
                    Text(details.legalName).bold()
                    if !details.address.isEmpty { Text(details.address) }
                    if !details.taxID.isEmpty { Text("NIP \(details.taxID)") }
                    Button("Zmień dane spółki") { editsCompanyDetails = true }.buttonStyle(.link)
                } else {
                    Text("Brak danych spółki w nagłówku raportu.").foregroundStyle(.secondary)
                    Button("Uzupełnij nazwę, adres i NIP") { editsCompanyDetails = true }.buttonStyle(.link)
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
    }

    private func table(_ summary: CashReportSummary) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Lp").frame(width: CashColumns.lp, alignment: .trailing)
                Text("Data").frame(width: CashColumns.date, alignment: .leading)
                Text("Nr dokumentu").frame(width: CashColumns.number, alignment: .leading)
                Text("Kontrahent · opis · rodzaj kosztu").frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
                Text("Przychód").frame(width: CashColumns.amount, alignment: .trailing)
                Text("Rozchód").frame(width: CashColumns.amount, alignment: .trailing)
                Text("Stan kasy").frame(width: CashColumns.amount, alignment: .trailing)
                Color.clear.frame(width: CashColumns.action)
            }
            .font(.caption.bold()).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            HStack {
                Text("z przeniesienia").bold()
                Spacer()
                Text(Money.format(summary.carriedOverCents)).monospacedDigit()
                    .frame(width: CashColumns.amount, alignment: .trailing)
                Color.clear.frame(width: CashColumns.action)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.quaternary.opacity(0.3))
            if summary.rows.isEmpty {
                Text("Brak operacji w tym miesiącu.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            ForEach(summary.rows) { row in
                entryRow(row, month: summary.report.month)
                Divider()
            }
        }
        .background(.quaternary.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
    }

    private func entryRow(_ row: CashReportRow, month: String) -> some View {
        let entry = row.entry
        let details = [entry.counterparty, entry.description, entry.costType].filter { !$0.isEmpty }
        return HStack(spacing: 8) {
            Text("\(row.lp)").monospacedDigit().frame(width: CashColumns.lp, alignment: .trailing)
            Text(CashReportFormat.date(entry.date)).monospacedDigit().frame(width: CashColumns.date, alignment: .leading)
            Text(entry.documentNumber).lineLimit(1).frame(width: CashColumns.number, alignment: .leading)
            Text(details.joined(separator: " · ")).lineLimit(1)
                .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
            Text(entry.incomeCents > 0 ? Money.format(entry.incomeCents) : "").monospacedDigit()
                .frame(width: CashColumns.amount, alignment: .trailing)
            Text(entry.expenseCents > 0 ? Money.format(entry.expenseCents) : "").monospacedDigit()
                .frame(width: CashColumns.amount, alignment: .trailing)
            Text(Money.format(row.balanceCents)).monospacedDigit()
                .foregroundStyle(row.balanceCents < 0 ? Color.red : Color.primary)
                .frame(width: CashColumns.amount, alignment: .trailing)
            Button { editedEntry = CashEntryDraft(month: month, entry: entry, isNew: false) } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .frame(width: CashColumns.action)
            .accessibilityLabel("Edytuj operację \(row.lp): \(entry.documentNumber)")
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .accessibilityElement(children: .contain)
    }

    private func totals(_ summary: CashReportSummary) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 24, verticalSpacing: 6) {
            GridRow {
                Text("")
                Text("Przychód").font(.caption.bold()).foregroundStyle(.secondary)
                Text("Rozchód").font(.caption.bold()).foregroundStyle(.secondary)
            }
            GridRow {
                Text("Razem obroty").bold()
                Text(Money.format(summary.incomeCents)).monospacedDigit()
                Text(Money.format(summary.expenseCents)).monospacedDigit()
            }
            GridRow {
                Text("Stan kasy poprzedni").bold()
                Text(Money.format(summary.carriedOverCents)).monospacedDigit()
                Text("—").foregroundStyle(.tertiary)
            }
            GridRow {
                Text("Stan kasy obecny").bold()
                Text("—").foregroundStyle(.tertiary)
                Text(Money.format(summary.closingCents)).monospacedDigit()
                    .foregroundStyle(summary.closingCents < 0 ? Color.red : Color.primary)
            }
            GridRow {
                Text("Razem").bold()
                Text(Money.format(summary.totalCents)).monospacedDigit().bold()
                Text(Money.format(summary.totalCents)).monospacedDigit().bold()
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func defaultDate(in month: String) -> String {
        let today = LoanDates.format(Date())
        return today.hasPrefix(month) ? today : "\(month)-01"
    }

    private func addReport(_ month: String) {
        if store.changeCashReports({ $0.addCashReport(month: month, openingBalanceCents: nil) }) {
            selectedMonth = month
        } else {
            message = "Nie udało się utworzyć raportu."
        }
    }

    private func savePDF(month: String) {
        guard let summary = document.cashReportSummary(month: month) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = CashReportPDF.fileName(for: summary.report)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data = CashReportPDF.data(summary: summary, company: context?.companyDetails,
                                      companyName: context?.name ?? "")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            message = "Nie udało się zapisać PDF: \(error.localizedDescription)"
        }
    }
}

/// Adds or edits one cash operation and warns about later reports and a negative balance.
struct CashReportEntryEditor: View {
    @EnvironmentObject private var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    let draft: CashEntryDraft
    @State private var date: StoredDateInput
    @State private var documentNumber: String
    @State private var counterparty: String
    @State private var description: String
    @State private var costType: String
    @State private var isIncome: Bool
    @State private var amount: String
    @State private var error: String?
    @State private var confirmsDeletion = false

    init(draft: CashEntryDraft) {
        self.draft = draft
        let entry = draft.entry
        _date = State(initialValue: StoredDateInput(entry.date))
        _documentNumber = State(initialValue: entry.documentNumber)
        _counterparty = State(initialValue: entry.counterparty)
        _description = State(initialValue: entry.description)
        _costType = State(initialValue: entry.costType)
        _isIncome = State(initialValue: entry.incomeCents > 0)
        let cents = max(entry.incomeCents, entry.expenseCents)
        _amount = State(initialValue: cents > 0 ? TaxFormat.input(cents) : "")
    }

    private var range: ClosedRange<Date>? {
        guard let first = LoanDates.parse("\(draft.month)-01"),
              let last = LoanDates.parse(String(format: "%@-%02d", draft.month, TaxMonth.lastDay(of: draft.month)))
        else { return nil }
        return first...last
    }

    private var affected: [CashReport] { store.document.cashReportsAffected(byChangeIn: draft.month) }

    private var entry: CashReportEntry? {
        guard let day = date.text, let cents = Money.parse(amount), cents > 0 else { return nil }
        return CashReportEntry(id: draft.entry.id, date: day,
                               documentNumber: documentNumber.trimmingCharacters(in: .whitespacesAndNewlines),
                               counterparty: counterparty.trimmingCharacters(in: .whitespacesAndNewlines),
                               description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                               costType: costType.trimmingCharacters(in: .whitespacesAndNewlines),
                               incomeCents: isIncome ? cents : 0, expenseCents: isIncome ? 0 : cents)
    }

    /// True when saving this entry leaves a negative balance in this or a later report.
    private var makesBalanceNegative: Bool {
        guard let entry else { return false }
        var preview = store.document
        guard preview.upsertCashReportEntry(entry, month: draft.month) else { return false }
        return preview.allCashReports.filter { $0.month >= draft.month }.contains { report in
            preview.cashReportSummary(month: report.month)?.rows.contains { $0.balanceCents < 0 } ?? false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.isNew ? "Nowa operacja" : "Operacja").font(.title2.bold())
            Form {
                StoredDatePicker("Data dokumentu", input: $date, in: range)
                TextField("Nr dokumentu", text: $documentNumber)
                TextField("Kontrahent", text: $counterparty)
                TextField("Opis", text: $description)
                HStack {
                    TextField("Rodzaj kosztu", text: $costType)
                    let types = store.document.cashCostTypes
                    if !types.isEmpty {
                        Menu {
                            ForEach(types, id: \.self) { type in Button(type) { costType = type } }
                        } label: { Image(systemName: "list.bullet") }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .accessibilityLabel("Wybierz wcześniej użyty rodzaj kosztu")
                    }
                }
                Picker("Rodzaj operacji", selection: $isIncome) {
                    Text("Rozchód").tag(false)
                    Text("Przychód").tag(true)
                }
                .pickerStyle(.segmented)
                TextField("Kwota (PLN)", text: $amount)
            }
            if !affected.isEmpty {
                Label("Zmienią się stany w raportach: \(affected.map(\.number).joined(separator: ", ")).",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if makesBalanceNegative {
                Label("Po zapisaniu stan kasy spadnie poniżej zera.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                if !draft.isNew {
                    Button("Usuń operację", role: .destructive) { confirmsDeletion = true }
                }
                Spacer()
                Button("Anuluj") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Zapisz") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .confirmationDialog("Usunąć operację?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button("Usuń operację", role: .destructive) {
                if store.changeCashReports({ $0.removeCashReportEntry(id: draft.entry.id, month: draft.month) }) { dismiss() }
            }
            Button("Anuluj", role: .cancel) {}
        } message: {
            Text(affected.isEmpty ? "Operacja zniknie z raportu." :
                 "Zmienią się stany w raportach: \(affected.map(\.number).joined(separator: ", ")).")
        }
    }

    private func save() {
        guard date.date != nil else {
            error = StoredDateInput.missingMessage
            return
        }
        guard let entry else {
            error = "Podaj kwotę większą od zera, np. 30,00."
            return
        }
        guard store.changeCashReports({ $0.upsertCashReportEntry(entry, month: draft.month) }) else {
            error = "Nie udało się zapisać operacji. Data musi należeć do miesiąca raportu."
            return
        }
        dismiss()
    }
}

/// Creates the first report: its month and the cash balance at its start.
private struct FirstCashReportSheet: View {
    @EnvironmentObject private var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    let onCreate: (String) -> Void
    @State private var month = String(LoanDates.format(Date()).prefix(7))
    @State private var opening = ""
    @State private var error: String?

    private var months: [String] {
        let current = String(LoanDates.format(Date()).prefix(7))
        return (0..<24).compactMap { TaxMonth.adding(-$0, to: current) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pierwszy raport kasowy").font(.title2.bold())
            Form {
                Picker("Miesiąc", selection: $month) {
                    ForEach(months, id: \.self) { value in
                        Text("\(value.suffix(2))/\(value.prefix(4))").tag(value)
                    }
                }
                TextField("Stan początkowy (PLN)", text: $opening)
            }
            Text("Kolejne raporty przejmą stan z poprzedniego miesiąca.").font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Utwórz") { create() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private func create() {
        guard let cents = Money.parse(opening.isEmpty ? "0" : opening) else {
            error = "Podaj stan kasy, np. 12345,67."
            return
        }
        guard store.changeCashReports({ $0.addCashReport(month: month, openingBalanceCents: cents) }) else {
            error = "Nie udało się utworzyć raportu."
            return
        }
        onCreate(month)
        dismiss()
    }
}

/// Changes the opening balance of the first report.
private struct OpeningBalanceSheet: View {
    @EnvironmentObject private var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    @State private var opening = ""
    @State private var error: String?

    private var first: CashReport? { store.document.allCashReports.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Stan początkowy kasy").font(.title2.bold())
            TextField("Stan kasy na początek \(first?.number ?? "") (PLN)", text: $opening)
            if let first, !store.document.cashReportsAffected(byChangeIn: first.month).isEmpty {
                Label("Zmienią się stany w raportach: \(store.document.cashReportsAffected(byChangeIn: first.month).map(\.number).joined(separator: ", ")).",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Zapisz") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear { opening = first?.openingBalanceCents.map(TaxFormat.input) ?? "" }
    }

    private func save() {
        guard let cents = Money.parse(opening), store.changeCashReports({ $0.setCashOpeningBalance(cents) }) else {
            error = "Podaj stan kasy, np. 12345,67."
            return
        }
        dismiss()
    }
}

/// Name, address and NIP printed in the cash report header.
struct CompanyDetailsSheet: View {
    @EnvironmentObject private var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    let context: FinanceContext
    @State private var legalName: String
    @State private var address: String
    @State private var taxID: String
    @State private var error: String?

    init(context: FinanceContext) {
        self.context = context
        _legalName = State(initialValue: context.companyDetails?.legalName ?? context.name)
        _address = State(initialValue: context.companyDetails?.address ?? "")
        _taxID = State(initialValue: context.companyDetails?.taxID ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Dane spółki").font(.title2.bold())
            Text("Pojawiają się w nagłówku raportu kasowego.").foregroundStyle(.secondary)
            Form {
                TextField("Pełna nazwa", text: $legalName)
                TextField("Adres", text: $address)
                TextField("NIP", text: $taxID)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Zapisz") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private func save() {
        let details = CompanyDetails(legalName: legalName.trimmingCharacters(in: .whitespacesAndNewlines),
                                     address: address.trimmingCharacters(in: .whitespacesAndNewlines),
                                     taxID: taxID.trimmingCharacters(in: .whitespacesAndNewlines))
        guard details.isValid else {
            error = details.legalName.isEmpty ? "Podaj nazwę spółki." : "NIP musi mieć 10 cyfr albo zostać pusty."
            return
        }
        guard store.setCompanyDetails(details, contextID: context.id) else {
            error = "Nie udało się zapisać danych spółki."
            return
        }
        dismiss()
    }
}
