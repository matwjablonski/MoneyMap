import SwiftUI

enum LoanDates {
    static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.isLenient = false
        return formatter
    }()

    static func parse(_ value: String) -> Date { formatter.date(from: value) ?? Date() }
    static func format(_ value: Date) -> String { formatter.string(from: value) }
}

private func amountInput(_ cents: Int) -> String {
    String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

private struct PaymentDraft: Identifiable {
    let id: String
    let loanID: String
    let payment: LoanPayment
}

struct LoanWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    let month: String
    @State private var selectedLoanID = ""
    @State private var editingLoan: Loan?
    @State private var paymentDraft: PaymentDraft?
    @State private var loanPendingDeletion: Loan?
    @State private var paymentPendingDeletion: PaymentDraft?
    @State private var proposedOverpaymentText = ""
    @State private var showsSchedule = false

    private var document: BudgetDocument { store.document }
    private var selectedLoan: Loan? {
        document.allLoans.first(where: { $0.id == selectedLoanID }) ?? document.allLoans.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                if !document.allLoans.isEmpty {
                    Picker("Kredyt", selection: Binding(
                        get: { selectedLoan?.id ?? "" },
                        set: { selectedLoanID = $0 }
                    )) {
                        ForEach(document.allLoans) { loan in Text(loan.name).tag(loan.id) }
                    }
                    .frame(maxWidth: 350)
                }
                Spacer()
                Button { editingLoan = newLoan() } label: { Label("Dodaj kredyt", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
            }
            if let loan = selectedLoan {
                loanDetails(loan)
            } else {
                ContentUnavailableView("Brak kredytów", systemImage: "building.columns", description: Text("Dodaj kredyt, aby śledzić saldo, spłaty i nadpłaty."))
                    .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        .sheet(item: $editingLoan) { loan in
            LoanEditor(loan: loan, availableExpenses: availableExpenses(for: loan)) { updated in
                store.upsertLoan(updated)
                if store.errorMessage == nil { selectedLoanID = updated.id }
            }
        }
        .sheet(item: $paymentDraft) { draft in
            LoanPaymentEditor(payment: draft.payment) { updated in
                store.upsertLoanPayment(updated, for: draft.loanID)
            }
        }
        .confirmationDialog("Usunąć kredyt?", isPresented: Binding(
            get: { loanPendingDeletion != nil },
            set: { if !$0 { loanPendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Usuń kredyt", role: .destructive) {
                if let loan = loanPendingDeletion { store.removeLoan(id: loan.id) }
                loanPendingDeletion = nil
                selectedLoanID = ""
            }
            Button("Anuluj", role: .cancel) { loanPendingDeletion = nil }
        } message: {
            Text("Kredyt „\(loanPendingDeletion?.name ?? "")” i jego historia spłat zostaną usunięte. Powiązany wydatek pozostanie w budżecie.")
        }
        .confirmationDialog("Usunąć spłatę?", isPresented: Binding(
            get: { paymentPendingDeletion != nil },
            set: { if !$0 { paymentPendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Usuń spłatę", role: .destructive) {
                if let draft = paymentPendingDeletion {
                    store.removeLoanPayment(id: draft.payment.id, from: draft.loanID)
                }
                paymentPendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { paymentPendingDeletion = nil }
        } message: {
            Text("Spłata z dnia \(paymentPendingDeletion?.payment.date ?? "") zostanie usunięta z historii kredytu. Wydatki nie zmienią się automatycznie.")
        }
    }

    private func newLoan() -> Loan {
        Loan(id: UUID().uuidString, name: "", originalPrincipal: 0, openingBalance: 0,
             balanceDate: LoanDates.format(Date()), annualRateBasisPoints: nil,
             monthlyInstallment: 0, linkedExpenseID: nil, payments: [])
    }

    private func availableExpenses(for loan: Loan) -> [BudgetEntry] {
        let used = Set(document.allLoans.filter { $0.id != loan.id }.compactMap(\.linkedExpenseID))
        return document.entries.filter { !used.contains($0.id) }.sorted { $0.name < $1.name }
    }

    private func loanDetails(_ loan: Loan) -> some View {
        let analysis = loan.balanceAnalysis()
        let paidPrincipal = max(0, loan.originalPrincipal - analysis.lastKnownBalance)
        return VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(loan.name).font(.title2.bold())
                    Text("Saldo potwierdzone na \(analysis.asOfDate)").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Edytuj kredyt") { editingLoan = loan }
                Button(role: .destructive) { loanPendingDeletion = loan } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Usuń kredyt \(loan.name)")
            }
            HStack(spacing: 14) {
                loanMetric("Kwota początkowa", Money.format(loan.originalPrincipal))
                loanMetric("Znane saldo", Money.format(analysis.lastKnownBalance))
                loanMetric("Spłacony kapitał", Money.format(paidPrincipal))
                loanMetric("Zapisane nadpłaty", Money.format(loan.totalRecordedOverpayments))
            }
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: Double(min(paidPrincipal, loan.originalPrincipal)), total: Double(max(loan.originalPrincipal, 1)))
                Text("\(Int((Double(paidPrincipal) / Double(max(loan.originalPrincipal, 1)) * 100).rounded()))% kapitału spłacone według ostatniego znanego salda")
                    .font(.caption).foregroundStyle(.secondary)
                if !analysis.isCurrent {
                    Label("Późniejsze wpisy nie mają podziału kapitału ani salda po spłacie. Bieżące saldo i prognoza wymagają uzupełnienia danych.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            .padding(18)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
            projectionPanel(loan)
            overpaymentPanel(loan)
            linkedExpensePanel(loan)
            plannedSchedule(loan)
            paymentHistory(loan)
        }
    }

    private func loanMetric(_ title: String, _ amount: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(amount).font(.title3.bold()).minimumScaleFactor(0.7).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private func projectionPanel(_ loan: Loan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Prognoza spłaty").font(.title3.bold())
            if let projection = loan.projection() {
                    Text("Od salda na \(loan.balanceAnalysis().asOfDate): około \(projection.months) rat do spłaty · szacowane przyszłe odsetki \(Money.format(projection.futureInterest))")
                    .font(.headline)
            } else {
                Text("Brak wiarygodnej prognozy. Uzupełnij oprocentowanie i ratę oraz sprawdź saldo; rata musi przewyższać miesięczne odsetki.")
                    .foregroundStyle(.secondary)
            }
            Text("Uproszczona symulacja: stałe wpisane oprocentowanie i rata, naliczanie miesięczne, bez przyszłych nadpłat, opłat i zmian warunków banku.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private func linkedExpensePanel(_ loan: Loan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Powiązanie z wydatkiem · \(month)").font(.title3.bold())
            if let id = loan.linkedExpenseID, let entry = document.entries.first(where: { $0.id == id }) {
                Text("\(entry.name): \(entry.amount(in: month).map(Money.format) ?? "brak kwoty")")
                if let proposed = document.proposedExpenseAmount(for: loan.id, in: month) {
                    Text("Kwota do przeniesienia: \(Money.format(proposed))")
                    Button("Ustaw tę kwotę w wydatkach") {
                        store.syncLoanExpense(for: loan.id, in: month)
                    }
                    .disabled(entry.amount(in: month) == proposed && !entry.isRemoved(in: month))
                }
                Text("Kwota wydatku zostanie zastąpiona, a nie dodana drugi raz. Status opłacenia pozostanie bez zmian. Jeśli w tym miesiącu są zapisane spłaty, użyta będzie ich łączna kwota; w przeciwnym razie kwota z planu, a gdy jej brak — rata z konfiguracji.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Brak powiązanego wydatku. Wybierz pozycję podczas edycji kredytu.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private func overpaymentPanel(_ loan: Loan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nadpłaty · \(month)").font(.title3.bold())
            if let allowance = loan.overpaymentAllowance(in: month) {
                Text("Rok kredytowy od \(allowance.periodStart) · wykorzystano \(Money.format(allowance.used)) z \(Money.format(allowance.limit))")
                Text("Pozostały limit bez prowizji: \(Money.format(allowance.remaining))")
                    .font(.headline)
                if loan.overpaymentFeeBasisPoints != nil {
                    TextField("Planowana nadpłata (PLN)", text: $proposedOverpaymentText)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 250)
                    if let proposed = Money.parse(proposedOverpaymentText),
                       let fee = loan.estimatedOverpaymentFee(for: proposed, in: month) {
                        Text("Szacowana prowizja od tej nadpłaty: \(Money.format(fee))")
                    }
                }
                Text("Limit i prowizja wynikają wyłącznie z wpisanych parametrów oraz zapisanych nadpłat. Potwierdź zasady i naliczenie w banku.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Skonfiguruj roczny limit nadpłat w kredycie, aby śledzić jego wykorzystanie.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private func plannedSchedule(_ loan: Loan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Planowane raty z arkusza").font(.title3.bold())
            let scheduled = loan.sortedScheduledPayments
            if scheduled.isEmpty {
                Text("Brak osobnego harmonogramu planowanych rat.").foregroundStyle(.secondary)
            } else {
                Text("\(scheduled.count) pozycji w przekazanym harmonogramie · od \(scheduled.first?.date ?? "") do \(scheduled.last?.date ?? ""). To plan, nie potwierdzenie opłacenia rat.")
                    .font(.caption).foregroundStyle(.secondary)
                if let forMonth = loan.scheduledCash(in: month) {
                    Text("Plan na \(month): \(Money.format(forMonth))").font(.headline)
                }
                DisclosureGroup("Pokaż harmonogram", isExpanded: $showsSchedule) {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(scheduled) { payment in
                            HStack {
                                Text(payment.date)
                                Spacer()
                                Text(Money.format(payment.cashPaid))
                            }
                            .font(.caption)
                            .padding(.vertical, 3)
                        }
                    }
                    .padding(.top, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private func paymentHistory(_ loan: Loan) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Historia spłat").font(.title3.bold())
                Spacer()
                Button { paymentDraft = PaymentDraft(id: UUID().uuidString, loanID: loan.id, payment: LoanPayment(
                    id: UUID().uuidString, date: LoanDates.format(Date()), installment: 0,
                    overpayment: 0, principalPaid: nil, interestPaid: nil, balanceAfter: nil
                )) } label: { Label("Dodaj spłatę", systemImage: "plus") }
            }
            Text("\(loan.payments.count) wpisów · raty i nadpłaty \(Money.format(loan.totalRecordedCash)) · odsetki z uzupełnionych wpisów \(Money.format(loan.totalRecordedInterest))")
                .font(.caption).foregroundStyle(.secondary)
            if let sourceDescription = loan.sourceDescription {
                Text(sourceDescription).font(.caption).foregroundStyle(.secondary)
            }
            if loan.payments.isEmpty {
                Text("Nie zapisano jeszcze spłat.").foregroundStyle(.secondary)
            }
            ForEach(loan.sortedPayments.reversed()) { payment in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(payment.date).font(.headline)
                        Text("Kapitał: \(payment.principalPaid.map(Money.format) ?? "—") · Odsetki: \(payment.interestPaid.map(Money.format) ?? "—")")
                            .font(.caption).foregroundStyle(.secondary)
                        if let reported = payment.sourceReportedAmount {
                            Text("Kwota w arkuszu: \(Money.format(reported))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let note = payment.sourceNote {
                            Text(note).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("Rata \(Money.format(payment.installment))")
                        if payment.overpayment > 0 { Text("Nadpłata \(Money.format(payment.overpayment))") }
                        Text("Saldo po: \(payment.balanceAfter.map(Money.format) ?? "—")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button { paymentDraft = PaymentDraft(id: payment.id, loanID: loan.id, payment: payment) } label: { Image(systemName: "pencil") }
                        .buttonStyle(.plain).accessibilityLabel("Edytuj spłatę z \(payment.date)")
                    Button(role: .destructive) { paymentPendingDeletion = PaymentDraft(id: payment.id, loanID: loan.id, payment: payment) } label: { Image(systemName: "trash") }
                        .buttonStyle(.plain).accessibilityLabel("Usuń spłatę z \(payment.date)")
                }
                .padding(12)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

private struct LoanEditor: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (Loan) -> Void
    let availableExpenses: [BudgetEntry]
    @State private var loan: Loan
    @State private var principalText: String
    @State private var balanceText: String
    @State private var rateText: String
    @State private var installmentText: String
    @State private var balanceDate: Date
    @State private var linkedExpenseID: String
    @State private var freeLimitText: String
    @State private var feeRateText: String
    @State private var loanYearStartMonth: Int
    @State private var loanYearStartDay: Int
    @State private var error: String?

    init(loan: Loan, availableExpenses: [BudgetEntry], onSave: @escaping (Loan) -> Void) {
        self.onSave = onSave
        self.availableExpenses = availableExpenses
        _loan = State(initialValue: loan)
        _principalText = State(initialValue: loan.originalPrincipal == 0 ? "" : amountInput(loan.originalPrincipal))
        _balanceText = State(initialValue: loan.openingBalance == 0 ? "" : amountInput(loan.openingBalance))
        _rateText = State(initialValue: loan.annualRateBasisPoints.map(amountInput) ?? "")
        _installmentText = State(initialValue: loan.monthlyInstallment == 0 ? "" : amountInput(loan.monthlyInstallment))
        _balanceDate = State(initialValue: LoanDates.parse(loan.balanceDate))
        _linkedExpenseID = State(initialValue: loan.linkedExpenseID ?? "")
        _freeLimitText = State(initialValue: loan.freeOverpaymentLimit.map(amountInput) ?? "")
        _feeRateText = State(initialValue: loan.overpaymentFeeBasisPoints.map(amountInput) ?? "")
        _loanYearStartMonth = State(initialValue: loan.loanYearStartMonth ?? 1)
        _loanYearStartDay = State(initialValue: loan.loanYearStartDay ?? 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Konfiguracja kredytu").font(.title2.bold())
            Form {
                TextField("Nazwa", text: $loan.name)
                TextField("Kwota początkowa (PLN)", text: $principalText)
                TextField("Znane saldo (PLN)", text: $balanceText)
                DatePicker("Saldo na dzień", selection: $balanceDate, displayedComponents: .date)
                TextField("Aktualne oprocentowanie (% rocznie)", text: $rateText)
                TextField("Rata miesięczna bez nadpłaty (PLN)", text: $installmentText)
                Picker("Powiązany wydatek", selection: $linkedExpenseID) {
                    Text("Brak").tag("")
                    ForEach(availableExpenses) { Text($0.name).tag($0.id) }
                }
                TextField("Roczny limit nadpłat bez prowizji (PLN, opcjonalnie)", text: $freeLimitText)
                if !freeLimitText.isEmpty {
                    Picker("Początek roku kredytowego — miesiąc", selection: $loanYearStartMonth) {
                        ForEach(1...12, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                    }
                    Picker("Początek roku kredytowego — dzień", selection: $loanYearStartDay) {
                        ForEach(1...28, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                    }
                    TextField("Prowizja od nadwyżki (%, opcjonalnie)", text: $feeRateText)
                }
            }
            Text("Znane saldo jest punktem odniesienia. Puste oprocentowanie lub rata wyłączają prognozę. Dopisane później spłaty aktualizują analizę tylko wtedy, gdy podasz kapitał lub saldo po spłacie.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") { save() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(24).frame(width: 520)
    }

    private func save() {
        guard !loan.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let principal = Money.parse(principalText), principal > 0,
              let balance = Money.parse(balanceText),
              (rateText.isEmpty || Money.parse(rateText) != nil),
              let rate = rateText.isEmpty ? 0 : Money.parse(rateText), rate <= 10_000,
              let installment = installmentText.isEmpty ? 0 : Money.parse(installmentText),
              freeLimitText.isEmpty || Money.parse(freeLimitText) != nil,
              feeRateText.isEmpty || Money.parse(feeRateText) != nil,
              let feeRate = feeRateText.isEmpty ? 0 : Money.parse(feeRateText), feeRate <= 10_000 else {
            error = "Podaj nazwę, dodatnią kwotę początkową i nieujemne saldo. Oprocentowanie wpisz w procentach (0–100), a ratę w PLN; oba pola mogą być puste."
            return
        }
        loan.originalPrincipal = principal
        loan.openingBalance = balance
        loan.balanceDate = LoanDates.format(balanceDate)
        loan.annualRateBasisPoints = rateText.isEmpty ? nil : rate
        loan.monthlyInstallment = installment
        loan.linkedExpenseID = linkedExpenseID.isEmpty ? nil : linkedExpenseID
        loan.freeOverpaymentLimit = freeLimitText.isEmpty ? nil : Money.parse(freeLimitText)
        loan.overpaymentFeeBasisPoints = feeRateText.isEmpty ? nil : feeRate
        loan.loanYearStartMonth = loan.freeOverpaymentLimit == nil ? nil : loanYearStartMonth
        loan.loanYearStartDay = loan.freeOverpaymentLimit == nil ? nil : loanYearStartDay
        onSave(loan)
        dismiss()
    }
}

private struct LoanPaymentEditor: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (LoanPayment) -> Void
    @State private var payment: LoanPayment
    @State private var date: Date
    @State private var installmentText: String
    @State private var overpaymentText: String
    @State private var principalText: String
    @State private var interestText: String
    @State private var balanceText: String
    @State private var error: String?

    init(payment: LoanPayment, onSave: @escaping (LoanPayment) -> Void) {
        self.onSave = onSave
        _payment = State(initialValue: payment)
        _date = State(initialValue: LoanDates.parse(payment.date))
        _installmentText = State(initialValue: payment.installment == 0 ? "" : amountInput(payment.installment))
        _overpaymentText = State(initialValue: payment.overpayment == 0 ? "" : amountInput(payment.overpayment))
        _principalText = State(initialValue: payment.principalPaid.map(amountInput) ?? "")
        _interestText = State(initialValue: payment.interestPaid.map(amountInput) ?? "")
        _balanceText = State(initialValue: payment.balanceAfter.map(amountInput) ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Spłata kredytu").font(.title2.bold())
            Form {
                DatePicker("Data", selection: $date, displayedComponents: .date)
                TextField("Rata bez nadpłaty (PLN)", text: $installmentText)
                TextField("Nadpłata kapitału (PLN)", text: $overpaymentText)
                TextField("Kapitał z raty (PLN, opcjonalnie)", text: $principalText)
                TextField("Odsetki z raty (PLN, opcjonalnie)", text: $interestText)
                TextField("Saldo po spłacie (PLN, opcjonalnie)", text: $balanceText)
            }
            Text("Kapitał z raty nie obejmuje nadpłaty. Podane saldo po spłacie ma pierwszeństwo przed wyliczeniem z kapitału.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Wpis 0 zł bez salda po spłacie nie pozwoli potwierdzić późniejszego salda kredytu.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") { save() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(24).frame(width: 540)
    }

    private func save() {
        let installment = installmentText.isEmpty ? 0 : Money.parse(installmentText)
        let overpayment = overpaymentText.isEmpty ? 0 : Money.parse(overpaymentText)
        let principal = principalText.isEmpty ? nil : Money.parse(principalText)
        let interest = interestText.isEmpty ? nil : Money.parse(interestText)
        let balance = balanceText.isEmpty ? nil : Money.parse(balanceText)
        guard let installment, let overpayment, installment <= Int.max - overpayment,
              principalText.isEmpty || principal != nil,
              interestText.isEmpty || interest != nil,
              balanceText.isEmpty || balance != nil,
              (principal ?? 0) + (interest ?? 0) <= installment else {
            error = "Podaj nieujemne kwoty. Kapitał i odsetki z raty nie mogą przekroczyć raty."
            return
        }
        payment.date = LoanDates.format(date)
        payment.installment = installment
        payment.overpayment = overpayment
        payment.principalPaid = principal
        payment.interestPaid = interest
        payment.balanceAfter = balance
        onSave(payment)
        dismiss()
    }
}
