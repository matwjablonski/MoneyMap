import Charts
import SwiftUI

private func insuranceAmountInput(_ cents: Int?) -> String {
    guard let cents else { return "" }
    return String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

private struct InsuranceYearDraft: Identifiable {
    let id = UUID()
    let isNew: Bool
    let terms: InsuranceYearTerms
}

struct InsuranceInvestmentSection: View {
    @EnvironmentObject private var store: BudgetStore
    let policyID: String
    @State private var editingInvestment = false
    @State private var editingYear: InsuranceYearDraft?
    @State private var yearPendingDeletion: InsuranceYearTerms?
    @State private var scheduleError: String?
    /// Rows the user opened or closed by hand; past years are closed and the rest open by default.
    @State private var expandedYears: [Int: Bool] = [:]

    private var policy: InsurancePolicy? {
        store.document.allInsurancePolicies.first(where: { $0.id == policyID })
    }

    var body: some View {
        Group {
            if let policy, policy.effectiveType == .investment {
                if let investment = policy.investment {
                    investmentDetails(investment)
                } else {
                    Button("Dodaj warunki wykupu i harmonogram") { editingInvestment = true }
                }
            }
        }
        .sheet(isPresented: $editingInvestment) {
            if let policy {
                InsuranceInvestmentEditor(investment: policy.investment) { updated in
                    var current = store.document.allInsurancePolicies.first(where: { $0.id == policyID }) ?? policy
                    current.investment = updated
                    return store.upsertInsurancePolicy(current)
                }
            }
        }
    }

    private func investmentDetails(_ investment: InsuranceInvestment) -> some View {
        let snapshot = investment.snapshot()
        return VStack(alignment: .leading, spacing: 16) {
            Divider()
            HStack {
                Text("Umowa inwestycyjna").font(.headline)
                Spacer()
                Button("Edytuj warunki") { editingInvestment = true }
            }
            Text("\(investment.startDate) – \(investment.endDate)\(investment.termYears.map { " · \($0) lat" } ?? "")")
                .foregroundStyle(.secondary)
            if let snapshot {
                ProgressView(value: snapshot.progress)
                Text("Postęp umowy: \(snapshot.progress.formatted(.percent.precision(.fractionLength(2)))) · rok \(snapshot.currentYear) z \(investment.termYears ?? 0) · pozostało \(snapshot.remainingDays) dni")
                    .font(.subheadline)
                HStack(spacing: 20) {
                    metric("Gwarantowany wykup", snapshot.guaranteedSurrenderCents.map(Money.format) ?? "Brak potwierdzenia")
                    metric("Wartość polisy", snapshot.policyValueCents.map(Money.format) ?? "Brak danych")
                    metric("Miesięczna wpłata", snapshot.terms?.monthlyContributionCents.map(Money.format) ?? "Brak danych")
                }
                HStack(spacing: 20) {
                    metric("Wpłacony kapitał wg wpisów", snapshot.paidCapitalCents.map(Money.format) ?? "Brak danych")
                    metric("Wartość na koniec umowy", investment.maturityValueCents.map(Money.format) ?? "Brak danych")
                    metric("Świadczenie / wpisany kapitał", snapshot.benefitToPaidBasisPoints.map {
                        insuranceAmountInput($0) + "%"
                    } ?? "Brak danych")
                }
                if snapshot.paidCapitalIsIncomplete {
                    Label("Brakuje miesięcznej wpłaty w części lat. Kapitał i jego relacja do świadczenia są niepełne; puste komórki arkusza liczą się jako 0 zł.",
                          systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.orange)
                }
                if let termination = snapshot.terminationBenefitCents {
                    Text("Świadczenie przy rozwiązaniu z niegwarantowanym zyskiem: \(Money.format(termination))")
                        .foregroundStyle(.secondary)
                }
                if investment.guaranteeBasis == .manual, let date = investment.confirmedValueDate {
                    Text("Gwarantowaną kwotę potwierdzono na \(date).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if snapshot.terms == nil {
                    Text("Brakuje warunków dla bieżącego roku umowy. Dodaj rok do harmonogramu.")
                        .foregroundStyle(.orange)
                }
                chart(investment: investment, currentYear: snapshot.currentYear,
                      currentMonths: snapshot.completedMonthsInYear)
            } else if let problem = investment.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                Text("Umowa jeszcze się nie rozpoczęła lub już się zakończyła.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("Harmonogram roczny").font(.headline)
                Spacer()
                Button {
                    if let year = firstMissingYear(investment) {
                        editingYear = InsuranceYearDraft(isNew: true,
                        terms: InsuranceYearTerms(year: year,
                                                  baseSurrenderCents: 0, monthlyIncreaseCents: 0,
                                                  bonusShareBasisPoints: 0))
                    }
                } label: {
                    Label("Dodaj rok", systemImage: "plus")
                }
                .disabled(!investment.hasUsableDates || firstMissingYear(investment) == nil)
            }
            if investment.years.isEmpty {
                Text("Dodaj wartości z warunków polisy dla kolejnych lat.")
                    .foregroundStyle(.secondary)
            }
            if let scheduleError { Text(scheduleError).foregroundStyle(.red) }
            // By position: a damaged file can repeat a year.
            ForEach(Array(investment.years.sorted { $0.year < $1.year }.enumerated()), id: \.offset) { _, year in
                yearRow(year, investment: investment, currentYear: snapshot?.currentYear)
            }
            Text("Wartość polisy = bazowa wartość wykupu + powiększenie miesięczne × minione miesiące roku + skumulowana premia roczna × udział. Niegwarantowany zysk jest pokazywany osobno. Przyszłe premie i wpłaty wymagają danych z umowy.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: investment) { scheduleError = nil }
        .sheet(item: $editingYear) { draft in
            InsuranceYearEditor(draft: draft, allowedYears: investment.scheduleYears) { updated in
                guard var current = store.document.allInsurancePolicies.first(where: { $0.id == policyID }),
                      var terms = current.investment else { return false }
                guard terms.saveYear(updated, replacing: draft.isNew ? nil : draft.terms) else { return false }
                current.investment = terms
                let saved = store.upsertInsurancePolicy(current)
                // A year the user just changed stays visible even if it is a past one.
                if saved { expandedYears[updated.year] = true }
                return saved
            }
        }
        .confirmationDialog("Usunąć rok z harmonogramu?", isPresented: Binding(
            get: { yearPendingDeletion != nil },
            set: { if !$0 { yearPendingDeletion = nil } }
        )) {
            Button("Usuń rok", role: .destructive) {
                if let year = yearPendingDeletion,
                   var current = store.document.allInsurancePolicies.first(where: { $0.id == policyID }),
                   var terms = current.investment {
                    terms.removeYear(year)
                    current.investment = terms
                    let saved = store.upsertInsurancePolicy(current)
                    // The store reports a failed write itself.
                    scheduleError = saved || terms.isValid
                        ? nil : "Nie udało się usunąć roku \(year.year). Sprawdź pozostałe lata i warunki umowy."
                }
                yearPendingDeletion = nil
            }
        }
    }

    private func yearRow(_ year: InsuranceYearTerms, investment: InsuranceInvestment,
                         currentYear: Int?) -> some View {
        let isCurrent = year.year == currentYear
        let isExpanded = expandedYears[year.year] ?? !investment.isPastYear(year.year)
        let period = investment.yearPeriod(year.year)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Button { expandedYears[year.year] = !isExpanded } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right").frame(width: 14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Zwiń rok \(year.year)" : "Rozwiń rok \(year.year)")
                Text("Rok \(year.year)").fontWeight(isCurrent ? .bold : .semibold)
                if isCurrent {
                    Text("Bieżący rok").font(.caption2.bold())
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.accentColor, in: Capsule()).foregroundStyle(.white)
                }
                if let period {
                    Text("\(period.start) – \(period.end)").foregroundStyle(.secondary)
                }
                Spacer()
                if !isExpanded {
                    Text("Wykup bazowy \(Money.format(year.baseSurrenderCents))").foregroundStyle(.secondary)
                }
                Button { editingYear = InsuranceYearDraft(isNew: false, terms: year) } label: {
                    Image(systemName: "pencil")
                }
                .accessibilityLabel("Edytuj rok \(year.year)")
                .disabled(!investment.hasUsableDates || investment.scheduleYears == nil)
                Button(role: .destructive) { yearPendingDeletion = year } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Usuń rok \(year.year)")
                .disabled(!investment.hasUsableDates)
            }
            if isExpanded {
                HStack {
                    Text("Wykup bazowy \(Money.format(year.baseSurrenderCents))")
                    Spacer(minLength: 8)
                    Text("+ \(Money.format(year.monthlyIncreaseCents))/mies.")
                    Spacer(minLength: 8)
                    Text("Wpłata \(year.monthlyContributionCents.map(Money.format) ?? "brak danych")/mies.")
                }
            }
        }
        .font(.caption)
        .padding(.vertical, 6).padding(.horizontal, isCurrent ? 10 : 0)
        .background(isCurrent ? Color.accentColor.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(isCurrent ? Color.accentColor.opacity(0.6) : Color.clear))
        .accessibilityElement(children: .contain)
    }

    private func metric(_ title: String, _ amount: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(amount).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func firstMissingYear(_ investment: InsuranceInvestment) -> Int? {
        let existing = Set(investment.years.map(\.year))
        return investment.scheduleYears?.first { !existing.contains($0) }
    }

    @ViewBuilder private func chart(investment: InsuranceInvestment, currentYear: Int,
                                    currentMonths: Int) -> some View {
        let knownYears = investment.years.filter { $0.year <= currentYear }
            .sorted { $0.year < $1.year }
        if knownYears.count >= 2 {
            Chart {
                ForEach(knownYears) { year in
                    let months = year.year == currentYear ? currentMonths : 12
                    if let value = investment.policyValueCents(for: year, monthsElapsed: months) {
                        LineMark(x: .value("Rok", year.year), y: .value("PLN", Double(value) / 100))
                            .foregroundStyle(by: .value("Seria", "Wartość polisy"))
                    }
                    if let paid = investment.paidCapitalCents(through: year.year, monthsInYear: months) {
                        LineMark(x: .value("Rok", year.year), y: .value("PLN", Double(paid) / 100))
                            .foregroundStyle(by: .value("Seria", "Wpłacony kapitał"))
                    }
                    if let termination = investment.terminationBenefitCents(for: year, monthsElapsed: months) {
                        LineMark(x: .value("Rok", year.year), y: .value("PLN", Double(termination) / 100))
                            .foregroundStyle(by: .value("Seria", "Rozwiązanie umowy"))
                    }
                }
            }
            .frame(height: 220)
            .accessibilityLabel("Wartość polisy, wpłacony kapitał i świadczenie przy rozwiązaniu według lat umowy")
        }
    }
}

struct InsuranceInvestmentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var startDate: StoredDateInput
    @State private var endDate: StoredDateInput
    @State private var basis: InsuranceGuaranteeBasis
    @State private var confirmedAmount: String
    @State private var confirmedDate: StoredDateInput
    @State private var openingThroughYear: String
    @State private var openingBonus: String
    @State private var openingPaid: String
    @State private var maturityBase: String
    @State private var error: String?
    let previousYears: [InsuranceYearTerms]
    /// Problem of the stored contract; this form cannot correct its schedule.
    let storedProblem: String?
    let onSave: (InsuranceInvestment) -> Bool

    init(investment: InsuranceInvestment?, onSave: @escaping (InsuranceInvestment) -> Bool) {
        let start = StoredDateInput(investment?.startDate, suggesting: Date())
        _startDate = State(initialValue: start)
        _endDate = State(initialValue: StoredDateInput(investment?.endDate, suggesting: start.lastDay(ofYears: 30)))
        _basis = State(initialValue: investment?.guaranteeBasis ?? .manual)
        _confirmedAmount = State(initialValue: insuranceAmountInput(investment?.confirmedGuaranteedSurrenderCents))
        _confirmedDate = State(initialValue: StoredDateInput(investment?.confirmedValueDate, suggesting: Date()))
        _openingThroughYear = State(initialValue: String(investment?.openingBalanceThroughYear ?? 0))
        _openingBonus = State(initialValue: insuranceAmountInput(investment?.openingDeclaredBonusCents ?? 0))
        _openingPaid = State(initialValue: insuranceAmountInput(investment?.openingPaidCapitalCents ?? 0))
        _maturityBase = State(initialValue: insuranceAmountInput(investment?.maturityBaseCents))
        previousYears = investment?.years ?? []
        storedProblem = investment?.problem
        self.onSave = onSave
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Warunki umowy inwestycyjnej").font(.title2.bold())
                StoredDatePicker("Początek umowy", input: $startDate)
                StoredDatePicker("Koniec umowy", input: $endDate)
                TextField("Salda początkowe obejmują lata do nr", text: $openingThroughYear)
                TextField("Skumulowana premia przed pierwszym wpisanym rokiem (PLN)", text: $openingBonus)
                TextField("Kapitał wpłacony przed pierwszym wpisanym rokiem (PLN)", text: $openingPaid)
                TextField("Bazowa wartość na koniec umowy (PLN, opcjonalnie)", text: $maturityBase)
                Picker("Gwarantowany wykup", selection: $basis) {
                    ForEach(InsuranceGuaranteeBasis.allCases) { basis in
                        Text(basis.title).tag(basis)
                    }
                }
                if basis == .manual {
                    TextField("Potwierdzona kwota gwarantowana (PLN)", text: $confirmedAmount)
                    StoredDatePicker("Stan na dzień", input: $confirmedDate)
                }
                Text("Wybierz podstawę gwarancji zgodnie z warunkami umowy. Do Przeglądu trafi tylko kwota wyliczona na tej podstawie albo ręcznie potwierdzona; zysk niegwarantowany i świadczenie na wypadek śmierci są poza aktywami.")
                    .font(.caption).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Anuluj") { dismiss() }
                    Button("Zapisz") { save() }.buttonStyle(.borderedProminent)
                }
            }
            .textFieldStyle(.roundedBorder)
            .padding(24)
        }
        .frame(width: 580, height: 600)
    }

    private func save() {
        guard let cutoffYear = Int(openingThroughYear), cutoffYear >= 0,
              let openingBonusCents = Money.parse(openingBonus),
              let openingPaidCents = Money.parse(openingPaid) else {
            error = "Podaj prawidłowe kwoty początkowej premii i wpłaconego kapitału. Wpisz 0, jeśli ich nie było."
            return
        }
        let maturityBaseCents: Int?
        if maturityBase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            maturityBaseCents = nil
        } else {
            guard let amount = Money.parse(maturityBase) else {
                error = "Podaj prawidłową bazową wartość na koniec umowy."
                return
            }
            maturityBaseCents = amount
        }
        let manualAmount: Int?
        if basis == .manual {
            if confirmedAmount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                manualAmount = nil
            } else {
                guard let amount = Money.parse(confirmedAmount) else {
                    error = "Podaj prawidłową kwotę gwarantowaną."
                    return
                }
                manualAmount = amount
            }
        } else {
            manualAmount = nil
        }
        guard let startDay = startDate.text, let endDay = endDate.text,
              manualAmount == nil || confirmedDate.text != nil else {
            error = StoredDateInput.missingMessage
            return
        }
        let investment = InsuranceInvestment(startDate: startDay,
            endDate: endDay, guaranteeBasis: basis,
            confirmedGuaranteedSurrenderCents: manualAmount,
            confirmedValueDate: manualAmount == nil ? nil : confirmedDate.text,
            openingBalanceThroughYear: cutoffYear,
            openingDeclaredBonusCents: openingBonusCents,
            openingPaidCapitalCents: openingPaidCents,
            maturityBaseCents: maturityBaseCents,
            years: previousYears)
        guard investment.isValid else {
            error = investment.hasScheduleErrors ? storedProblem : "Daty muszą wyznaczać pełne lata umowy, a zapisane lata harmonogramu muszą się w nich mieścić."
            return
        }
        guard onSave(investment) else {
            error = "Nie udało się zapisać warunków umowy."
            return
        }
        dismiss()
    }
}

private struct InsuranceYearEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var year: String
    @State private var base: String
    @State private var monthlyIncrease: String
    @State private var bonusShare: String
    @State private var declaredBonus: String
    @State private var monthlyContribution: String
    @State private var nonGuaranteedProfit: String
    @State private var error: String?
    let allowedYears: ClosedRange<Int>?
    let onSave: (InsuranceYearTerms) -> Bool

    init(draft: InsuranceYearDraft, allowedYears: ClosedRange<Int>?,
         onSave: @escaping (InsuranceYearTerms) -> Bool) {
        _year = State(initialValue: String(draft.terms.year))
        _base = State(initialValue: insuranceAmountInput(draft.terms.baseSurrenderCents))
        _monthlyIncrease = State(initialValue: insuranceAmountInput(draft.terms.monthlyIncreaseCents))
        _bonusShare = State(initialValue: insuranceAmountInput(draft.terms.bonusShareBasisPoints))
        _declaredBonus = State(initialValue: insuranceAmountInput(draft.terms.declaredAnnualBonusCents))
        _monthlyContribution = State(initialValue: insuranceAmountInput(draft.terms.monthlyContributionCents))
        _nonGuaranteedProfit = State(initialValue: insuranceAmountInput(draft.terms.nonGuaranteedProfitCents))
        self.allowedYears = allowedYears
        self.onSave = onSave
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Rok harmonogramu").font(.title2.bold())
                TextField("Rok umowy\(allowedYears.map { " (\($0.lowerBound)–\($0.upperBound))" } ?? "")", text: $year)
                TextField("Bazowa wartość wykupu (PLN)", text: $base)
                TextField("Powiększenie za miesiąc (PLN)", text: $monthlyIncrease)
                TextField("Udział w premiach rocznych (%)", text: $bonusShare)
                TextField("Zadeklarowana premia roczna (PLN, opcjonalnie)", text: $declaredBonus)
                TextField("Wpłata miesięczna w roku (PLN, opcjonalnie)", text: $monthlyContribution)
                TextField("Niegwarantowany udział w zysku (PLN, opcjonalnie)", text: $nonGuaranteedProfit)
                Text("Puste pola opcjonalne oznaczają brak danych. Nie zastępuj ich zerem, jeśli wartość nie jest znana.")
                    .font(.caption).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Anuluj") { dismiss() }
                    Button("Zapisz") { save() }.buttonStyle(.borderedProminent)
                }
            }
            .textFieldStyle(.roundedBorder)
            .padding(24)
        }
        .frame(width: 560, height: 520)
    }

    private func save() {
        guard let yearNumber = Int(year), allowedYears?.contains(yearNumber) == true,
              let baseCents = Money.parse(base),
              let increaseCents = Money.parse(monthlyIncrease),
              let share = Money.parse(bonusShare), (0...10_000).contains(share) else {
            error = "Uzupełnij rok, wykup bazowy, miesięczne powiększenie i udział w premiach."
            return
        }
        func optionalAmount(_ text: String) -> Int? {
            text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : Money.parse(text)
        }
        let contribution = optionalAmount(monthlyContribution)
        let profit = optionalAmount(nonGuaranteedProfit)
        let bonus = optionalAmount(declaredBonus)
        guard (monthlyContribution.isEmpty || contribution != nil),
              (nonGuaranteedProfit.isEmpty || profit != nil),
              (declaredBonus.isEmpty || bonus != nil) else {
            error = "Sprawdź kwoty w polach opcjonalnych."
            return
        }
        let terms = InsuranceYearTerms(year: yearNumber, baseSurrenderCents: baseCents,
            monthlyIncreaseCents: increaseCents, bonusShareBasisPoints: share,
            declaredAnnualBonusCents: bonus, monthlyContributionCents: contribution,
            nonGuaranteedProfitCents: profit)
        guard onSave(terms) else {
            error = "Nie udało się zapisać roku. Sprawdź, czy nie ma już takiego numeru i czy pozostałe lata są poprawne."
            return
        }
        dismiss()
    }
}
