import SwiftUI

private func insuranceNumberInput(_ cents: Int) -> String {
    String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

private struct BeneficiaryDraft: Identifiable {
    var id: String
    var fullName: String
    var percentage: String
}

struct InsuranceWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var editedPolicy: InsurancePolicy?
    @State private var policyPendingDeletion: InsurancePolicy?
    @State private var selectedPolicyID = ""

    private var selectedPolicy: InsurancePolicy? {
        policies.first { $0.id == selectedPolicyID } ?? policies.first
    }

    private var policies: [InsurancePolicy] {
        store.document.allInsurancePolicies.sorted {
            $0.insurer.localizedStandardCompare($1.insurer) == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ubezpieczenia").font(.largeTitle.bold())
                    Text("Polisy, świadczenia na wypadek śmierci i uposażeni")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    editedPolicy = InsurancePolicy(id: UUID().uuidString, insuredPerson: "", insurer: "",
                                                   policyNumber: "", kind: "",
                                                   deathBenefitCents: 0, beneficiaries: [])
                } label: {
                    Label("Dodaj polisę", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            if policies.isEmpty {
                ContentUnavailableView("Brak polis", systemImage: "checkmark.shield",
                                       description: Text("Dodaj polisę i wpisz osoby uposażone."))
                    .frame(maxWidth: .infinity, minHeight: 280)
            } else if let selectedPolicy {
                Picker("Polisa", selection: Binding(
                    get: { selectedPolicy.id },
                    set: { selectedPolicyID = $0 }
                )) {
                    ForEach(policies) { policy in
                        Text("\(policy.insurer) · \(policy.policyNumber) · \(policy.insuredPerson)\(policy.coverEndDate.map { " · do \($0)" } ?? "")")
                            .tag(policy.id)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 520, alignment: .leading)
                policyCard(selectedPolicy).id(selectedPolicy.id)
            }
        }
        .sheet(item: $editedPolicy) { policy in
            InsurancePolicyEditor(policy: policy) { updated in
                let saved = store.upsertInsurancePolicy(updated)
                if saved { selectedPolicyID = updated.id }
                return saved
            }
        }
        .confirmationDialog("Usunąć polisę?", isPresented: Binding(
            get: { policyPendingDeletion != nil },
            set: { if !$0 { policyPendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Usuń polisę", role: .destructive) {
                if let policyPendingDeletion {
                    store.removeInsurancePolicy(id: policyPendingDeletion.id)
                }
                policyPendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { policyPendingDeletion = nil }
        } message: {
            Text("Polisa \(policyPendingDeletion?.policyNumber ?? "") i jej lista uposażonych zostaną usunięte.")
        }
    }

    @ViewBuilder private func premiumSummary(_ policy: InsurancePolicy) -> some View {
        let month = InsuranceInvestment.dateString(Date()).prefix(7)
        VStack(alignment: .leading, spacing: 4) {
            Text("Składka miesięczna (zobowiązanie w planie wydatków)").font(.caption).foregroundStyle(.secondary)
            if let current = policy.premiumCents(in: String(month)) {
                Text(Money.format(current)).font(.title3.bold())
            } else if policy.effectiveType == .investment {
                Text("Brak składki w bieżącym miesiącu — poza okresem polisy lub bez miesięcznej wpłaty w tabeli lat.").foregroundStyle(.secondary)
            } else if let amount = policy.monthlyPremiumCents, amount > 0 {
                Text("\(Money.format(amount)) — poza okresem składki").foregroundStyle(.secondary)
            } else {
                Text("Nie podano — edytuj polisę, aby dopisywać składkę do wydatków.").foregroundStyle(.secondary)
            }
        }
    }

    private func policyCard(_ policy: InsurancePolicy) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(policy.insurer).font(.title2.bold())
                    Text("\(policy.effectiveType.title)\(policy.displayedKind.map { " · \($0)" } ?? "") · polisa nr \(policy.policyNumber)")
                        .foregroundStyle(.secondary)
                    Text("Ubezpieczony: \(policy.insuredPerson)")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if policy.effectiveType == .protection {
                    Button("Odnów") { editedPolicy = policy.renewed(id: UUID().uuidString) }
                        .help("Tworzy polisę na kolejny okres. Obecna i jej składki zostają bez zmian.")
                }
                Button("Edytuj") { editedPolicy = policy }
                Button(role: .destructive) { policyPendingDeletion = policy } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Usuń polisę \(policy.policyNumber)")
            }
            if policy.effectiveType == .protection {
                ProtectionPolicyDetails(policy: policy)
            } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("Kwota na wypadek śmierci").font(.caption).foregroundStyle(.secondary)
                Text(Money.format(policy.deathBenefitCents)).font(.title3.bold())
            }
            premiumSummary(policy)
            if policy.effectiveType == .investment {
                InsuranceInvestmentSection(policyID: policy.id)
            }
            Divider()
            Text("Uposażeni").font(.headline)
            if policy.beneficiaries.isEmpty {
                Text("Nie wskazano uposażonych.").foregroundStyle(.secondary)
            } else {
                ForEach(policy.beneficiaries) { beneficiary in
                    HStack {
                        Text(beneficiary.fullName)
                        Spacer()
                        Text("\(insuranceNumberInput(beneficiary.shareBasisPoints))%")
                            .monospacedDigit()
                    }
                }
            }
            }
        }
        .padding(20)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct InsurancePolicyEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var policy: InsurancePolicy
    @State private var type: InsurancePolicyType
    @State private var benefit: String
    @State private var beneficiaries: [BeneficiaryDraft]
    @State private var premium: String
    @State private var premiumStart: String
    @State private var premiumEnd: String
    @State private var error: String?
    @State private var coverStart: StoredDateInput
    @State private var coverEnd: StoredDateInput
    @State private var coverages: [CoverageDraft]
    @State private var frequency: PremiumFrequency
    @State private var editingInvestment = false
    let onSave: (InsurancePolicy) -> Bool

    init(policy: InsurancePolicy, onSave: @escaping (InsurancePolicy) -> Bool) {
        _policy = State(initialValue: policy)
        _type = State(initialValue: policy.effectiveType)
        _benefit = State(initialValue: insuranceNumberInput(policy.deathBenefitCents))
        _premium = State(initialValue: policy.monthlyPremiumCents.map(insuranceNumberInput) ?? "")
        _premiumStart = State(initialValue: policy.premiumStartMonth ?? "")
        _premiumEnd = State(initialValue: policy.premiumEndMonth ?? "")
        let start = StoredDateInput(policy.coverStartDate, suggesting: Date())
        _coverStart = State(initialValue: start)
        _coverEnd = State(initialValue: StoredDateInput(policy.coverEndDate, suggesting: start.lastDay(ofYears: 1)))
        _coverages = State(initialValue: policy.coverages?.map(CoverageDraft.init) ?? [CoverageDraft()])
        _frequency = State(initialValue: policy.premiumFrequency ?? .annual)
        _beneficiaries = State(initialValue: policy.beneficiaries.map {
            BeneficiaryDraft(id: $0.id, fullName: $0.fullName,
                             percentage: insuranceNumberInput($0.shareBasisPoints))
        })
        self.onSave = onSave
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Polisa ubezpieczeniowa").font(.title2.bold())
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Typ ubezpieczenia", selection: $type) {
                        ForEach(InsurancePolicyType.allCases) { type in
                            Text(type.title).tag(type)
                        }
                    }
                    LabeledContent("Ubezpieczony") {
                        TextField("Imię i nazwisko", text: $policy.insuredPerson)
                    }
                    LabeledContent("Ubezpieczyciel") {
                        TextField("Nazwa firmy", text: $policy.insurer)
                    }
                    LabeledContent("Nr polisy") {
                        TextField("Numer", text: $policy.policyNumber)
                    }
                    LabeledContent("Opis produktu (opcjonalnie)") {
                        TextField("Np. emerytura z oszczędzaniem", text: $policy.kind)
                    }
                    if type != .protection {
                        LabeledContent("Kwota na wypadek śmierci (PLN)") {
                            TextField("0,00", text: $benefit)
                        }
                    }
                    if type == .protection {
                        ProtectionPolicyFields(coverStart: $coverStart, coverEnd: $coverEnd, coverages: $coverages,
                                               premium: $premium, frequency: $frequency, firstPayment: $premiumStart)
                    } else if type == .life {
                        LabeledContent("Składka miesięczna (PLN)") {
                            TextField("0,00", text: $premium)
                        }
                        LabeledContent("Składka od (RRRR-MM, opcjonalnie)") {
                            TextField("np. 2026-01", text: $premiumStart)
                        }
                        LabeledContent("Składka do (RRRR-MM, opcjonalnie)") {
                            TextField("bez końca", text: $premiumEnd)
                        }
                        Text("Składka dopisuje się co miesiąc do wydatków w kategorii Ubezpieczenia.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Składka polisy inwestycyjnej pochodzi z miesięcznych wpłat w tabeli lat i dopisuje się do wydatków w okresie trwania polisy.")
                            .font(.caption).foregroundStyle(.secondary)
                        if let problem = policy.investment?.problem {
                            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                            if policy.investment?.hasScheduleErrors == false {
                                Button("Popraw warunki umowy") { editingInvestment = true }
                            }
                        }
                    }
                }
                .textFieldStyle(.roundedBorder)
                if type != .protection {
                HStack {
                    Text("Uposażeni").font(.headline)
                    Spacer()
                    Button {
                        beneficiaries.append(BeneficiaryDraft(id: UUID().uuidString,
                                                               fullName: "", percentage: ""))
                    } label: {
                        Label("Dodaj uposażonego", systemImage: "plus")
                    }
                }
                if beneficiaries.isEmpty {
                    Text("Możesz dodać dowolną liczbę osób.").foregroundStyle(.secondary)
                }
                ForEach($beneficiaries) { $beneficiary in
                    HStack {
                        TextField("Imię i nazwisko", text: $beneficiary.fullName)
                        TextField("Udział (%)", text: $beneficiary.percentage)
                            .frame(width: 105)
                        Button(role: .destructive) {
                            beneficiaries.removeAll { $0.id == beneficiary.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("Usuń uposażonego \(beneficiary.fullName)")
                    }
                    .textFieldStyle(.roundedBorder)
                }
                Text("Jeśli wskazujesz uposażonych, ich udziały muszą sumować się do 100%. Możesz podać dwa miejsca po przecinku.")
                    .font(.caption).foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Anuluj") { dismiss() }
                    Button("Zapisz") { save() }.buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
        }
        .frame(width: 620, height: 600)
        .sheet(isPresented: $editingInvestment) {
            // Kept in this form until the user saves the policy.
            InsuranceInvestmentEditor(investment: policy.investment) { updated in
                policy.investment = updated
                error = nil
                return true
            }
        }
    }

    private func save() {
        if type == .investment, let problem = policy.investment?.problem {
            error = problem
            return
        }
        guard let cents = type == .protection ? 0 : Money.parse(benefit) else {
            error = "Podaj prawidłową kwotę na wypadek śmierci. Wpisz 0, jeśli polisa jej nie przewiduje."
            return
        }
        var premiumCents: Int? = nil
        let premiumText = premium.trimmingCharacters(in: .whitespacesAndNewlines)
        if type != .investment, !premiumText.isEmpty {
            guard let value = Money.parse(premiumText), value >= 0 else {
                error = "Podaj prawidłową kwotę składki miesięcznej."
                return
            }
            premiumCents = value
        }
        let start = premiumStart.trimmingCharacters(in: .whitespacesAndNewlines)
        let end = premiumEnd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard type != .life || ((start.isEmpty || InsurancePolicy.isValidMonth(start)) &&
                                (end.isEmpty || InsurancePolicy.isValidMonth(end)) &&
                                (start.isEmpty || end.isEmpty || start <= end)) else {
            error = "Okres składki podaj jako RRRR-MM; początek nie może być po końcu."
            return
        }
        var parsedCoverages: [InsuranceCoverage] = []
        if type == .protection {
            guard let coverStartDay = coverStart.text, let coverEndDay = coverEnd.text else {
                error = StoredDateInput.missingMessage
                return
            }
            guard coverStartDay <= coverEndDay else {
                error = "Początek ochrony nie może być po jej końcu."
                return
            }
            guard !coverages.isEmpty else {
                error = "Dodaj co najmniej jeden zakres ochrony."
                return
            }
            for draft in coverages {
                guard let coverage = draft.coverage() else {
                    error = "Podaj prawidłową sumę ubezpieczenia albo zostaw pole puste."
                    return
                }
                guard coverage.isValid else {
                    error = "Podaj nazwę każdego zakresu ochrony."
                    return
                }
                parsedCoverages.append(coverage)
            }
            guard start.isEmpty ? (premiumCents ?? 0) == 0 : InsurancePolicy.isValidMonth(start) else {
                error = "Podaj miesiąc pierwszej płatności jako RRRR-MM."
                return
            }
        }
        var parsed: [InsuranceBeneficiary] = []
        for draft in type == .protection ? [] : beneficiaries {
            guard let share = Money.parse(draft.percentage), (1...10_000).contains(share) else {
                error = "Udział każdej osoby musi być większy od 0% i nie większy od 100%."
                return
            }
            parsed.append(InsuranceBeneficiary(id: draft.id,
                                               fullName: draft.fullName.trimmingCharacters(in: .whitespacesAndNewlines),
                                               shareBasisPoints: share))
        }
        policy.insuredPerson = policy.insuredPerson.trimmingCharacters(in: .whitespacesAndNewlines)
        policy.insurer = policy.insurer.trimmingCharacters(in: .whitespacesAndNewlines)
        policy.policyNumber = policy.policyNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        policy.kind = policy.kind.trimmingCharacters(in: .whitespacesAndNewlines)
        policy.type = type
        if policy.kind.isEmpty { policy.kind = type.title }
        policy.deathBenefitCents = cents
        if type == .life {
            policy.monthlyPremiumCents = premiumCents
            policy.premiumStartMonth = start.isEmpty ? nil : start
            policy.premiumEndMonth = end.isEmpty ? nil : end
        }
        let isProtection = type == .protection
        if isProtection {
            policy.monthlyPremiumCents = premiumCents
            policy.premiumStartMonth = start.isEmpty ? nil : start
            policy.premiumEndMonth = nil
        }
        policy.coverages = isProtection ? parsedCoverages : nil
        policy.coverStartDate = isProtection ? coverStart.text : nil
        policy.coverEndDate = isProtection ? coverEnd.text : nil
        policy.premiumFrequency = isProtection ? frequency : nil
        policy.beneficiaries = parsed
        guard policy.isValid else {
            error = "Uzupełnij dane polisy i nazwiska osób. Udziały uposażonych muszą sumować się do 100%."
            return
        }
        guard onSave(policy) else {
            error = "Nie udało się zapisać polisy. Spróbuj ponownie."
            return
        }
        dismiss()
    }
}
