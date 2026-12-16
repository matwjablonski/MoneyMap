import SwiftUI

struct FamilySettingsView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var editedMember: FamilyMember?
    @State private var editedItem: FamilyBalanceItem?
    @State private var memberPendingDeletion: FamilyMember?
    @State private var error: String?

    private var snapshot: FamilyBalanceSnapshot { FamilyBalanceSnapshot(document: store.document) }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            BudgetStorageSettingsView()
            ManageContextsView()
            StockAllocationPolicyPanel()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Członkowie rodziny").font(.title2.bold())
                    Text("Udziały w każdym składniku sumują się do 100%.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { editedMember = FamilyMember(id: UUID().uuidString, name: "") } label: {
                    Label("Dodaj osobę", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            if store.document.allFamilyMembers.isEmpty {
                ContentUnavailableView("Brak osób", systemImage: "person.2",
                    description: Text("Dodaj członków rodziny, aby przypisać im aktywa i zobowiązania."))
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                VStack(spacing: 0) {
                    ForEach(store.document.allFamilyMembers) { member in
                        HStack {
                            Text(member.name)
                            Spacer()
                            Button { editedMember = member } label: { Image(systemName: "pencil") }
                                .help("Edytuj osobę")
                                .accessibilityLabel("Edytuj osobę: \(member.name)")
                            Button(role: .destructive) { memberPendingDeletion = member } label: {
                                Image(systemName: "trash")
                            }
                            .help("Usuń osobę")
                            .accessibilityLabel("Usuń osobę: \(member.name)")
                        }
                        .padding(.vertical, 8)
                        Divider()
                    }
                }
            }
            Text("Przypisania").font(.title2.bold())
            Text("Każde aktywo i zobowiązanie można podzielić między osoby. Składniki bez przypisania pozostają w sumie nieprzypisanej. Akcje z IKE, IKZE i rachunku zwykłego stanowią jedną pozycję.")
                .foregroundStyle(.secondary)
            itemSection("Aktywa", items: snapshot.items.filter { $0.kind == .asset })
            itemSection("Zobowiązania", items: snapshot.items.filter { $0.kind == .liability })
        }
        .sheet(item: $editedMember) { member in
            FamilyMemberEditor(member: member) { updated in
                if store.document.upsertFamilyMember(updated) { store.save() }
                else { error = "Podaj unikalną nazwę osoby." }
            }
        }
        .sheet(item: $editedItem) { item in
            OwnershipEditor(item: item, members: store.document.allFamilyMembers,
                            current: store.document.ownership(for: item.id)) { shares in
                if store.document.setOwnership(shares, for: item.id) { store.save() }
                else { error = "Nie udało się zapisać udziałów. Sprawdź osoby i sumę 100%." }
            }
        }
        .confirmationDialog("Usunąć osobę?", isPresented: Binding(
            get: { memberPendingDeletion != nil },
            set: { if !$0 { memberPendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Usuń osobę", role: .destructive) {
                if let memberPendingDeletion {
                    if store.document.removeFamilyMember(id: memberPendingDeletion.id) { store.save() }
                    else { error = "Najpierw usuń tę osobę z przypisań aktywów i zobowiązań." }
                }
                memberPendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { memberPendingDeletion = nil }
        } message: { Text("Osobę można usunąć tylko po wyczyszczeniu jej przypisań.") }
        .alert("Nie udało się zapisać", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) { Button("OK") { error = nil } } message: { Text(error ?? "") }
    }

    private func itemSection(_ title: String, items: [FamilyBalanceItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold())
            if items.isEmpty { Text("Brak składników.").foregroundStyle(.secondary) }
            ForEach(items) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).fontWeight(.medium)
                        let shares = store.document.ownership(for: item.id)
                        let hasLegacyStockShares = item.id == "stocks" && shares.isEmpty &&
                            (store.document.ownershipAssignments ?? []).contains { $0.id.hasPrefix("stock:") }
                        Text(hasLegacyStockShares ? "Dotychczasowe przypisania spółek · przypisz cały portfel, aby je zastąpić"
                             : shares.isEmpty ? "Nieprzypisane" : shares.map { share in
                            let name = store.document.allFamilyMembers.first(where: { $0.id == share.memberID })?.name ?? "?"
                            return "\(name) \(OwnershipEditor.format(share.basisPoints))%"
                        }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(item.valueCents.map(Money.format) ?? "Bez wyceny")
                        .foregroundStyle(item.valueCents == nil ? .secondary : .primary)
                    Button("Przypisz") { editedItem = item }
                        .disabled(store.document.allFamilyMembers.isEmpty)
                }
                .padding(12)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

private struct FamilyMemberEditor: View {
    @Environment(\.dismiss) private var dismiss
    let member: FamilyMember
    let onSave: (FamilyMember) -> Void
    @State private var name: String

    init(member: FamilyMember, onSave: @escaping (FamilyMember) -> Void) {
        self.member = member
        self.onSave = onSave
        _name = State(initialValue: member.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(member.name.isEmpty ? "Dodaj osobę" : "Edytuj osobę").font(.title2.bold())
            TextField("Imię i nazwisko", text: $name)
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    onSave(FamilyMember(id: member.id, name: name))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 420)
    }
}

private struct OwnershipEditor: View {
    @Environment(\.dismiss) private var dismiss
    let item: FamilyBalanceItem
    let members: [FamilyMember]
    let onSave: ([OwnershipShare]) -> Void
    @State private var percentages: [String: String]

    init(item: FamilyBalanceItem, members: [FamilyMember], current: [OwnershipShare],
         onSave: @escaping ([OwnershipShare]) -> Void) {
        self.item = item
        self.members = members
        self.onSave = onSave
        _percentages = State(initialValue: Dictionary(uniqueKeysWithValues: current.map {
            ($0.memberID, Self.format($0.basisPoints))
        }))
    }

    static func format(_ basisPoints: Int) -> String {
        String(format: "%d,%02d", basisPoints / 100, basisPoints % 100)
    }

    private static func parse(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        let parts = trimmed.replacingOccurrences(of: ".", with: ",").split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count <= 2, let whole = Int(parts[0]), (0...100).contains(whole) else { return nil }
        let fractional = parts.count == 2 ? String(parts[1]) : ""
        guard fractional.count <= 2, fractional.allSatisfy(\.isNumber),
              let fraction = Int(fractional.padding(toLength: 2, withPad: "0", startingAt: 0))
        else { return nil }
        let result = whole * 100 + fraction
        return result <= 10_000 ? result : nil
    }

    private var parsed: [OwnershipShare]? {
        var result: [OwnershipShare] = []
        for member in members {
            guard let amount = Self.parse(percentages[member.id] ?? "") else { return nil }
            if amount > 0 { result.append(OwnershipShare(memberID: member.id, basisPoints: amount)) }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Przypisz: \(item.name)").font(.title2.bold())
            Text("Wpisz udziały procentowe. Suma musi wynosić 100%; przycisk poniżej usuwa przypisanie.")
                .foregroundStyle(.secondary)
            ForEach(members) { member in
                HStack {
                    Text(member.name)
                    Spacer()
                    TextField("0,00", text: Binding(
                        get: { percentages[member.id] ?? "" },
                        set: { percentages[member.id] = $0 }
                    ))
                    .accessibilityLabel("Udział procentowy: \(member.name)")
                    .frame(width: 90)
                    .multilineTextAlignment(.trailing)
                    Text("%")
                }
            }
            if let parsed {
                let sum = parsed.reduce(0) { $0 + $1.basisPoints }
                Text("Suma: \(Self.format(sum))%")
                    .foregroundStyle(sum == 10_000 ? .green : .orange)
            } else {
                Text("Nieprawidłowy procent").foregroundStyle(.red)
            }
            HStack {
                Button("Usuń przypisanie") { onSave([]); dismiss() }
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let parsed else { return }
                    onSave(parsed)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(parsed?.reduce(0, { $0 + $1.basisPoints }) != 10_000)
            }
        }
        .padding(24)
        .frame(width: 500)
    }
}
