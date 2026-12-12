import SwiftUI

func liabilityAmountText(_ cents: Int) -> String {
    String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

private func liabilityPercent(_ fraction: Double) -> String {
    fraction.formatted(.percent.locale(Locale(identifier: "pl_PL")).precision(.fractionLength(1)))
}

enum LiabilityTab: String, CaseIterable, Identifiable {
    case progress = "Postęp"
    case plan = "Plan spłaty"

    var id: String { rawValue }
}

private struct LiabilityInstallmentDraft: Identifiable {
    let id: String
    let liabilityID: String
    let installment: LiabilityInstallment
}

private struct LiabilityRepeatDraft: Identifiable {
    let id: String
    let liability: HouseholdLiability
    let installment: LiabilityInstallment
}

struct LiabilityWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    @Binding var selectedID: String
    @Binding var tab: LiabilityTab
    @State private var editingLiability: HouseholdLiability?
    @State private var editingInstallment: LiabilityInstallmentDraft?
    @State private var generatingFor: HouseholdLiability?
    @State private var repeatingInstallment: LiabilityRepeatDraft?
    @State private var liabilityToDelete: HouseholdLiability?
    @State private var installmentToDelete: LiabilityInstallmentDraft?
    @State private var error: String?
    @State private var expandedYears: [String: Bool] = [:]

    private var selected: HouseholdLiability? {
        store.document.allHouseholdLiabilities.first(where: { $0.id == selectedID })
            ?? store.document.allHouseholdLiabilities.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                if let selected {
                    Picker("Zobowiązanie", selection: Binding(get: { selected.id }, set: { selectedID = $0 })) {
                        ForEach(store.document.allHouseholdLiabilities) { item in Text(item.name).tag(item.id) }
                    }.frame(maxWidth: 350)
                }
                Spacer()
                Button { editingLiability = HouseholdLiability(id: UUID().uuidString, name: "", openingBalanceCents: 0, installments: []) } label: {
                    Label("Dodaj zobowiązanie", systemImage: "plus")
                }.buttonStyle(.borderedProminent)
            }
            if let selected { details(selected) }
            else {
                ContentUnavailableView("Brak zobowiązań", systemImage: "creditcard",
                    description: Text("Dodaj saldo długu i opcjonalny plan spłaty."))
                    .frame(maxWidth: .infinity, minHeight: 250)
            }
        }
        .sheet(item: $editingLiability) { item in
            LiabilityEditor(liability: item, availableCategories: store.document.liabilityCategoryNames) { updated in
                guard store.document.upsertHouseholdLiability(updated) else { return false }
                store.save(); selectedID = updated.id
                return store.errorMessage == nil
            }
        }
        .sheet(item: $editingInstallment) { draft in
            LiabilityInstallmentEditor(installment: draft.installment) { updated in
                guard var liability = store.document.allHouseholdLiabilities.first(where: { $0.id == draft.liabilityID }) else { return false }
                if let index = liability.installments.firstIndex(where: { $0.id == updated.id }) {
                    liability.installments[index] = updated
                } else { liability.installments.append(updated) }
                guard store.document.upsertHouseholdLiability(liability) else { return false }
                tab = .plan
                reveal([updated], in: liability.id)
                store.save()
                return store.errorMessage == nil
            }
        }
        .sheet(item: $generatingFor) { item in
            LiabilityScheduleGenerator(liability: item) { generated in
                guard var liability = store.document.allHouseholdLiabilities.first(where: { $0.id == item.id }) else { return false }
                liability.installments.append(contentsOf: generated)
                guard store.document.upsertHouseholdLiability(liability) else { return false }
                tab = .plan
                reveal(generated, in: liability.id)
                store.save()
                return store.errorMessage == nil
            }
        }
        .sheet(item: $repeatingInstallment) { draft in
            LiabilityRepeatEditor(liability: draft.liability, installment: draft.installment) { copies in
                guard var current = store.document.allHouseholdLiabilities.first(where: { $0.id == draft.liability.id }) else { return false }
                current.installments.append(contentsOf: copies)
                guard store.document.upsertHouseholdLiability(current) else { return false }
                reveal(copies, in: current.id)
                store.save()
                return store.errorMessage == nil
            }
        }
        .confirmationDialog("Usunąć zobowiązanie?", isPresented: Binding(
            get: { liabilityToDelete != nil }, set: { if !$0 { liabilityToDelete = nil } }
        )) {
            Button("Usuń zobowiązanie", role: .destructive) {
                if let liabilityToDelete, store.document.removeHouseholdLiability(id: liabilityToDelete.id) {
                    store.save(); selectedID = ""
                }
                liabilityToDelete = nil
            }
            Button("Anuluj", role: .cancel) { liabilityToDelete = nil }
        } message: { Text("Plan i powiązane z nim wydatki znikną ze wszystkich miesięcy.") }
        .confirmationDialog("Usunąć ratę?", isPresented: Binding(
            get: { installmentToDelete != nil }, set: { if !$0 { installmentToDelete = nil } }
        )) {
            Button("Usuń ratę", role: .destructive) {
                if let draft = installmentToDelete,
                   var liability = store.document.allHouseholdLiabilities.first(where: { $0.id == draft.liabilityID }) {
                    liability.installments.removeAll { $0.id == draft.id }
                    if store.document.upsertHouseholdLiability(liability) {
                        reveal([draft.installment], in: liability.id)
                        store.save()
                    }
                }
                installmentToDelete = nil
            }
            Button("Anuluj", role: .cancel) { installmentToDelete = nil }
        } message: { Text("Części tej raty znikną z miesięcznych wydatków.") }
        .alert("Nie udało się zapisać", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) { Button("OK") { error = nil } } message: { Text(error ?? "") }
    }

    private func yearKey(_ year: String, in liabilityID: String) -> String {
        "\(liabilityID)/\(year)"
    }

    // Keeps the result of a user's change visible, even if its year would be collapsed.
    private func reveal(_ installments: [LiabilityInstallment], in liabilityID: String) {
        for installment in installments {
            expandedYears[yearKey(installment.year, in: liabilityID)] = true
        }
    }

    private func details(_ liability: HouseholdLiability) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(liability.name).font(.title2.bold())
                    Text("Saldo początkowe: \(Money.format(liability.openingBalanceCents))")
                        .foregroundStyle(.secondary)
                    Text(liability.effectiveCategoryName.map { "Kategoria: \($0)" } ?? "Bez kategorii")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Edytuj") { editingLiability = liability }
                Button(role: .destructive) { liabilityToDelete = liability } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Usuń zobowiązanie \(liability.name)")
            }
            HStack(spacing: 20) {
                summary("Pozostały dług", liability.balanceCents)
                summary("Spłacono kapitału", liability.paidReductionCents)
                summary("Pozostałe wydatki w planie", liability.remainingPaymentsCents)
            }
            if liability.installments.isEmpty {
                planPanel(liability)
            } else {
                Picker("Widok zobowiązania", selection: $tab) {
                    ForEach(LiabilityTab.allCases) { item in Text(item.rawValue).tag(item) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                switch tab {
                case .progress: progressPanel(liability)
                case .plan: planPanel(liability)
                }
            }
            categoryPanel
        }
    }

    @ViewBuilder private var categoryPanel: some View {
        let categories = store.document.liabilityCategoryProgress
        if !categories.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Kategorie zobowiązań").font(.title3.bold())
                Text("Postęp liczy zmniejszenie długu po opłaceniu rat. Kredyty są uwzględnione w sumie na Przeglądzie, ale nie w tych kategoriach.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(categories) { category in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(category.title).font(.subheadline.bold())
                                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                .help(category.title)
                            Text(liabilityPercent(category.debtProgress)).monospacedDigit().fixedSize()
                            Text("Pozostało \(Money.format(category.balanceCents))")
                                .monospacedDigit().fixedSize()
                        }
                        Text("Spłacono \(Money.format(category.paidReductionCents)) z \(Money.format(category.openingBalanceCents)) długu")
                            .font(.caption).foregroundStyle(.secondary)
                        ProgressView(value: category.debtProgress)
                            .tint(.green)
                            .accessibilityLabel("\(category.title): spłacono \(liabilityPercent(category.debtProgress)) długu; pozostało \(Money.format(category.balanceCents))")
                        if !category.outstandingLiabilities.isEmpty {
                            DisclosureGroup("Zobowiązania w kategorii (\(category.outstandingLiabilities.count))") {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(category.outstandingLiabilities) { liability in
                                        HStack {
                                            Text(liability.name)
                                                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                                .help(liability.name)
                                            Text(liabilityPercent(liability.debtProgress)).monospacedDigit().fixedSize()
                                            Text("Pozostało \(Money.format(liability.balanceCents))")
                                                .monospacedDigit().fixedSize()
                                        }
                                        .font(.caption)
                                    }
                                }
                                .padding(.top, 8)
                            }
                            .font(.caption)
                        }
                    }
                    .padding(14)
                    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func planPanel(_ liability: HouseholdLiability) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Saldo maleje o pole „Zmniejsza dług” dopiero po oznaczeniu części raty jako opłaconej. Wydatek może być wyższy, np. o odsetki. Nie dodawaj tego samego długu także w Kredytach ani zwykłej raty w Wydatkach, bo kwoty będą policzone podwójnie.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Plan spłaty").font(.title3.bold())
                Spacer()
                Button("Dodaj ratę") { editingInstallment = LiabilityInstallmentDraft(
                    id: UUID().uuidString, liabilityID: liability.id,
                    installment: LiabilityInstallment(id: UUID().uuidString,
                        name: "Rata \(liability.installments.count + 1)", plannedAmountCents: 0, parts: [
                            LiabilityPaymentPart(id: UUID().uuidString, name: "Całość",
                                dueDate: LoanDates.format(Date()), amountCents: 0,
                                balanceReductionCents: 0, isPaid: false)
                        ])) }
                Button("Utwórz raty miesięczne") { generatingFor = liability }
            }
            if liability.installments.isEmpty {
                Text("Brak planu. Saldo wpływa na wartość netto, lecz nie pojawia się w miesięcznych wydatkach.")
                    .foregroundStyle(.secondary)
            }
            ForEach(liability.installmentsByYear) { year in
                yearSection(year, of: liability)
            }
        }
    }

    private func yearSection(_ year: LiabilityInstallmentYear, of liability: HouseholdLiability) -> some View {
        let key = yearKey(year.year, in: liability.id)
        let isExpanded = expandedYears[key] ?? !year.isPaid
        return VStack(alignment: .leading, spacing: 10) {
            Button { expandedYears[key] = !isExpanded } label: {
                HStack {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right").frame(width: 14)
                        .accessibilityHidden(true)
                    Text(year.year).font(.headline)
                    Text("Opłacone raty: \(year.paidCount)/\(year.installments.count)")
                        .foregroundStyle(.secondary)
                    if year.isPaid {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            .accessibilityHidden(true)
                    }
                    Spacer()
                    Text(Money.format(year.plannedCents)).monospacedDigit()
                }
                .contentShape(Rectangle())
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "rozwinięty" : "zwinięty")
            if isExpanded {
                ForEach(year.installments) { installment in
                    installmentCard(installment, of: liability)
                }
            }
        }
    }

    private func installmentCard(_ installment: LiabilityInstallment,
                                 of liability: HouseholdLiability) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(installment.name).font(.headline)
                Text(Money.format(installment.plannedAmountCents)).foregroundStyle(.secondary)
                Spacer()
                Button("Powiel ratę") { repeatingInstallment = LiabilityRepeatDraft(
                    id: installment.id, liability: liability, installment: installment) }
                    .accessibilityLabel("Powiel ratę \(installment.name)")
                Button("Edytuj ratę") { editingInstallment = LiabilityInstallmentDraft(
                    id: installment.id, liabilityID: liability.id, installment: installment) }
                Button(role: .destructive) { installmentToDelete = LiabilityInstallmentDraft(
                    id: installment.id, liabilityID: liability.id, installment: installment) } label: {
                    Image(systemName: "trash")
                }.accessibilityLabel("Usuń ratę \(installment.name)")
            }
            ForEach(installment.partsByDueDate) { part in
                HStack {
                    Text(part.dueDate).monospacedDigit().frame(width: 100, alignment: .leading)
                    Text(part.name).frame(maxWidth: .infinity, alignment: .leading)
                    Text(Money.format(part.amountCents)).monospacedDigit().frame(width: 110, alignment: .trailing)
                    Text("Dług −\(Money.format(part.balanceReductionCents))")
                        .foregroundStyle(.secondary).frame(width: 150, alignment: .trailing)
                    Toggle("Opłacona", isOn: Binding(get: { part.isPaid }, set: { paid in
                        reveal([installment], in: liability.id)
                        if store.document.setLiabilityPartPaid(liabilityID: liability.id,
                            partID: part.id, isPaid: paid) { store.save() }
                    })).labelsHidden().accessibilityLabel("\(part.name) opłacona")
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
    }

    private func summary(_ label: String, _ amount: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(Money.format(amount)).font(.title3.bold()).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(15).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
    }

    private func progressPanel(_ liability: HouseholdLiability) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Postęp spłaty").font(.title3.bold())
            HStack(spacing: 20) {
                progressMetric("Spłacono długu", liabilityPercent(liability.debtProgress))
                progressMetric("Wykonano wpłat", liability.paymentProgress.map(liabilityPercent) ?? "Brak planu")
            }
            HStack(spacing: 20) {
                progressMetric("Do ostatniej zaplanowanej raty · dni", daysLabel(liability))
                progressMetric("Do ostatniej zaplanowanej raty · miesiące", liability.monthsToFinalPlannedPayment().map(String.init) ?? "—")
                progressMetric("Do ostatniej zaplanowanej raty · lata orientacyjnie", liability.yearsToFinalPlannedPayment().map {
                    $0.formatted(.number.locale(Locale(identifier: "pl_PL")).precision(.fractionLength(2)))
                } ?? "—")
            }
            Text("Dług: \(Money.format(liability.paidReductionCents)) spłacono z \(Money.format(liability.openingBalanceCents))")
                .font(.subheadline)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.25))
                    RoundedRectangle(cornerRadius: 8).fill(Color.green)
                        .frame(width: max(0, proxy.size.width * CGFloat(min(1, max(0, liability.debtProgress)))))
                }
            }
            .frame(height: 18)
            .accessibilityLabel("Spłacono \(liabilityPercent(liability.debtProgress)) długu; pozostało \(Money.format(liability.balanceCents))")
            HStack {
                Label("Spłacony kapitał", systemImage: "circle.fill").foregroundStyle(.green)
                Spacer()
                Text("Pozostało \(Money.format(liability.balanceCents))").foregroundStyle(.secondary)
            }.font(.caption)
            if liability.unplannedReductionCents > 0 {
                Label("Plan nie obejmuje jeszcze \(Money.format(liability.unplannedReductionCents)) długu.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if let timeProgress = liability.timeProgress() {
                Text("Czas od początku planu: \(liabilityPercent(timeProgress)) do ostatniej zaplanowanej raty")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Aby pokazać postęp czasu, wpisz datę początku planu w edycji zobowiązania.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Text("Część raty / odbiorca").frame(maxWidth: .infinity, alignment: .leading)
                Text("Zapłacono").frame(width: 115, alignment: .trailing)
                Text("Zaplanowano").frame(width: 115, alignment: .trailing)
                Text("Pozostało").frame(width: 115, alignment: .trailing)
                Text("Postęp").frame(width: 70, alignment: .trailing)
            }.font(.caption.bold()).foregroundStyle(.secondary)
            ForEach(liability.recipientProgress) { recipient in
                VStack(spacing: 5) {
                    HStack {
                        Text(recipient.name).frame(maxWidth: .infinity, alignment: .leading)
                        Text(Money.format(recipient.paidCents)).frame(width: 115, alignment: .trailing)
                        Text(Money.format(recipient.plannedCents)).frame(width: 115, alignment: .trailing)
                        Text(Money.format(recipient.remainingCents)).frame(width: 115, alignment: .trailing)
                        Text(liabilityPercent(recipient.fraction)).frame(width: 70, alignment: .trailing)
                    }.font(.subheadline).monospacedDigit()
                    ProgressView(value: recipient.fraction).tint(.green)
                        .accessibilityLabel("\(recipient.name): spłacono \(liabilityPercent(recipient.fraction))")
                }
            }
            Text("Wpłaty obejmują całą kwotę rat, a postęp długu liczy tylko pole „Zmniejsza dług”.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
    }

    private func progressMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func daysLabel(_ liability: HouseholdLiability) -> String {
        guard let days = liability.daysToFinalPlannedPayment() else { return "Brak daty" }
        if days < 0 { return "Po terminie (\(-days) dni)" }
        return days == 1 ? "1 dzień" : "\(days) dni"
    }
}
