import SwiftUI

private struct LiabilityPartDraft: Identifiable {
    let id: String
    var name: String
    var dueDate: String
    var amount: String
    var reduction: String
    var reductionManuallyEdited: Bool
    var isPaid: Bool

    init(_ part: LiabilityPaymentPart) {
        id = part.id; name = part.name; dueDate = part.dueDate
        amount = liabilityAmountText(part.amountCents)
        reduction = liabilityAmountText(part.balanceReductionCents)
        reductionManuallyEdited = part.amountCents > 0
        isPaid = part.isPaid
    }

    var value: LiabilityPaymentPart? {
        guard let amountCents = Money.parse(amount), let reductionCents = Money.parse(reduction) else { return nil }
        return LiabilityPaymentPart(id: id, name: name, dueDate: dueDate,
            amountCents: amountCents, balanceReductionCents: reductionCents, isPaid: isPaid)
    }
}

struct LiabilityInstallmentEditor: View {
    @Environment(\.dismiss) private var dismiss
    let installment: LiabilityInstallment
    let onSave: (LiabilityInstallment) -> Bool
    @State private var name: String
    @State private var amount: String
    @State private var parts: [LiabilityPartDraft]
    @State private var saveError = false

    init(installment: LiabilityInstallment, onSave: @escaping (LiabilityInstallment) -> Bool) {
        self.installment = installment; self.onSave = onSave
        _name = State(initialValue: installment.name)
        _amount = State(initialValue: liabilityAmountText(installment.plannedAmountCents))
        _parts = State(initialValue: installment.parts.map(LiabilityPartDraft.init))
    }

    private var candidate: LiabilityInstallment? {
        guard let planned = Money.parse(amount), parts.count > 0 else { return nil }
        let values = parts.compactMap(\.value)
        guard values.count == parts.count else { return nil }
        return LiabilityInstallment(id: installment.id, name: name,
            plannedAmountCents: planned, parts: values)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rata i jej części").font(.title2.bold())
            TextField("Nazwa raty", text: $name)
            TextField("Kwota całej raty (PLN)", text: $amount)
            Text("Suma kwot części musi równać się kwocie całej raty. Daty wpisz w formacie RRRR-MM-DD.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Części raty (\(parts.count))").font(.headline)
                Spacer()
                if parts.count > 5 {
                    Label("Przewiń listę, aby zobaczyć pozostałe części", systemImage: "arrow.up.arrow.down")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ScrollViewReader { scrollProxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach($parts) { $part in
                            HStack {
                                TextField("Część", text: $part.name).frame(width: 130)
                                TextField("RRRR-MM-DD", text: $part.dueDate).frame(width: 110)
                                TextField("Wydatek", text: Binding(get: { part.amount }, set: { newValue in
                                    part.amount = newValue
                                    if !part.reductionManuallyEdited { part.reduction = newValue }
                                })).frame(width: 100)
                                TextField("Zmniejsza dług", text: Binding(get: { part.reduction }, set: { newValue in
                                    part.reduction = newValue
                                    part.reductionManuallyEdited = true
                                })).frame(width: 125)
                                Toggle("Opłacona", isOn: $part.isPaid).labelsHidden()
                                Button(role: .destructive) { parts.removeAll { $0.id == part.id } } label: {
                                    Image(systemName: "trash")
                                }.accessibilityLabel("Usuń część \(part.name)")
                            }
                            .padding(.vertical, 4)
                            .id(part.id)
                        }
                    }
                    .padding(10)
                }
                .frame(height: CGFloat(min(max(parts.count, 1), 5)) * 54 + 20)
                .scrollIndicators(.visible)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
                .onAppear {
                    if let firstID = parts.first?.id { scrollProxy.scrollTo(firstID, anchor: .top) }
                }
                .onChange(of: parts.count) { oldCount, newCount in
                    if newCount > oldCount, let lastID = parts.last?.id {
                        scrollProxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
            Button("Dodaj część") {
                let part = LiabilityPaymentPart(id: UUID().uuidString, name: "Część \(parts.count + 1)",
                    dueDate: parts.last?.dueDate ?? LoanDates.format(Date()),
                    amountCents: 0, balanceReductionCents: 0, isPaid: false)
                parts.append(LiabilityPartDraft(part))
            }
            if let candidate {
                let sum = candidate.parts.reduce(0) { $0 + $1.amountCents }
                Text("Suma części: \(Money.format(sum)) / \(Money.format(candidate.plannedAmountCents))")
                    .foregroundStyle(sum == candidate.plannedAmountCents ? Color.secondary : Color.red)
            }
            if saveError { Text("Nie można zapisać raty. Łączna spłata długu z całego planu nie może przekraczać salda początkowego.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") { if let candidate { if onSave(candidate) { dismiss() } else { saveError = true } } }
                    .buttonStyle(.borderedProminent)
                    .disabled(candidate == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        candidate?.plannedAmountCents != candidate?.parts.reduce(0, { $0 + $1.amountCents }) ||
                        candidate?.parts.contains(where: { $0.amountCents == 0 || $0.balanceReductionCents > $0.amountCents ||
                            !PropertyPeriod.isValid($0.dueDate) || $0.dueDate.count != 10 }) == true)
            }
        }.padding(24).frame(width: 780)
    }
}
