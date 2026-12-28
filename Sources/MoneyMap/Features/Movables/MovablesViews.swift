import SwiftUI

private enum MovableDay {
    private static func formatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }
    static func string(_ date: Date) -> String { formatter().string(from: date) }
    static func date(_ text: String) -> Date { formatter().date(from: text) ?? Date() }
}

private func movableAmountInput(_ cents: Int) -> String {
    cents == 0 ? "" : String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

private struct MovableValuationEdit: Identifiable {
    let assetID: String
    let valuation: MovableValuation
    var id: String { valuation.id }
}

struct MovablesWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var editedAsset: MovableAsset?
    @State private var editedValuation: MovableValuationEdit?
    @State private var assetPendingDeletion: MovableAsset?
    @State private var valuationPendingDeletion: MovableValuationEdit?

    private var assets: [MovableAsset] {
        store.document.allMovableAssets.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Majątek ruchomy").font(.largeTitle.bold())
                    Text("Samochody, komputery i droższy sprzęt · wartość zakupu i historia wycen")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    editedAsset = MovableAsset(id: UUID().uuidString, name: "", category: .car,
                        purchaseDate: MovableDay.string(Date()), purchaseValueCents: 0, valuations: [])
                } label: { Label("Dodaj składnik majątku", systemImage: "plus") }
                .buttonStyle(.borderedProminent)
            }
            if assets.isEmpty {
                ContentUnavailableView("Brak majątku ruchomego", systemImage: "car",
                    description: Text("Dodaj auto lub sprzęt oraz jego pierwszą wycenę, aby uwzględnić go w majątku."))
                    .frame(maxWidth: .infinity, minHeight: 230)
            } else {
                let valued = assets.compactMap { $0.latestValuation()?.amountCents }
                HStack {
                    Text("\(assets.count) pozycji")
                    Spacer()
                    Text(valued.isEmpty ? "Brak aktualnych wycen" : "Ostatnie wyceny: \(Money.format(valued.reduce(0, +)))")
                        .fontWeight(.semibold)
                }
                .foregroundStyle(.secondary)
                ForEach(assets) { asset in assetCard(asset) }
            }
        }
        .sheet(item: $editedAsset) { asset in
            MovableAssetEditor(asset: asset) { updated in
                guard store.document.upsertMovableAsset(updated) else { return false }
                store.save()
                return true
            }
        }
        .sheet(item: $editedValuation) { edit in
            MovableValuationEditor(valuation: edit.valuation) { updated in
                guard store.document.upsertMovableValuation(updated, assetID: edit.assetID) else { return false }
                store.save()
                return true
            }
        }
        .confirmationDialog("Usunąć składnik majątku?", isPresented: Binding(
            get: { assetPendingDeletion != nil },
            set: { if !$0 { assetPendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Usuń pozycję i historię wycen", role: .destructive) {
                if let assetPendingDeletion,
                   store.document.removeMovableAsset(id: assetPendingDeletion.id) { store.save() }
                assetPendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { assetPendingDeletion = nil }
        } message: { Text("Pozycja oraz jej wyceny zostaną usunięte z budżetu.") }
        .confirmationDialog("Usunąć wycenę?", isPresented: Binding(
            get: { valuationPendingDeletion != nil },
            set: { if !$0 { valuationPendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Usuń wycenę", role: .destructive) {
                if let valuationPendingDeletion,
                   store.document.removeMovableValuation(id: valuationPendingDeletion.valuation.id,
                       assetID: valuationPendingDeletion.assetID) { store.save() }
                valuationPendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { valuationPendingDeletion = nil }
        } message: { Text("Pozostałe wyceny tej pozycji pozostaną bez zmian.") }
    }

    private func assetCard(_ asset: MovableAsset) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                Image(systemName: asset.category.symbol).font(.title2).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(asset.name).font(.title3.bold())
                    Text(asset.category.title).foregroundStyle(.secondary)
                    if !identifiers(asset).isEmpty {
                        Text(identifiers(asset)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { editedAsset = asset } label: { Image(systemName: "pencil") }
                    .help("Edytuj pozycję")
                    .accessibilityLabel("Edytuj pozycję: \(asset.name)")
                Button(role: .destructive) { assetPendingDeletion = asset } label: { Image(systemName: "trash") }
                    .help("Usuń pozycję")
                    .accessibilityLabel("Usuń pozycję: \(asset.name)")
            }
            HStack(spacing: 20) {
                metric("Data zakupu", asset.purchaseDate)
                metric("Wartość w dniu zakupu", Money.format(asset.purchaseValueCents))
                metric("Aktualna wartość", asset.latestValuation().map {
                    "\(Money.format($0.amountCents)) · wpis z \($0.date)"
                } ?? "Brak wyceny")
                metric("Zmiana od zakupu", changeText(asset))
            }
            HStack {
                Text("Historia wycen").font(.headline)
                Spacer()
                Button {
                    editedValuation = MovableValuationEdit(assetID: asset.id,
                        valuation: MovableValuation(id: UUID().uuidString,
                            date: MovableDay.string(Date()), amountCents: 0))
                } label: { Label("Dodaj wycenę", systemImage: "plus") }
                .accessibilityLabel("Dodaj wycenę: \(asset.name)")
            }
            if asset.valuations.isEmpty {
                Text("Brak zapisanych wycen. Wartość zakupu nie jest używana jako bieżąca wycena.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(asset.valuations.sorted { $0.date > $1.date }) { valuation in
                    HStack {
                        Text(valuation.date).frame(width: 110, alignment: .leading)
                        Text(Money.format(valuation.amountCents)).monospacedDigit()
                        Spacer()
                        Button { editedValuation = MovableValuationEdit(assetID: asset.id, valuation: valuation) }
                            label: { Image(systemName: "pencil") }
                            .accessibilityLabel("Edytuj wycenę \(valuation.date): \(asset.name)")
                        Button(role: .destructive) {
                            valuationPendingDeletion = MovableValuationEdit(assetID: asset.id, valuation: valuation)
                        } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Usuń wycenę \(valuation.date): \(asset.name)")
                    }
                    .padding(.vertical, 4)
                    Divider()
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    private func identifiers(_ asset: MovableAsset) -> String {
        var parts: [String] = []
        if let value = asset.serialNumber, !value.isEmpty { parts.append("Nr seryjny: \(value)") }
        if let value = asset.vin, !value.isEmpty { parts.append("VIN: \(value)") }
        if let value = asset.registrationNumber, !value.isEmpty { parts.append("Rejestracja: \(value)") }
        if let km = asset.mileageKm {
            parts.append("Przebieg: \(km.formatted(.number.locale(Locale(identifier: "pl_PL")))) km")
        }
        return parts.joined(separator: " · ")
    }

    private func changeText(_ asset: MovableAsset) -> String {
        guard let cents = asset.changeSincePurchaseCents(),
              let fraction = asset.changeSincePurchaseFraction() else { return "—" }
        let sign = cents > 0 ? "+" : ""
        let percent = fraction.formatted(.percent.precision(.fractionLength(1)).locale(Locale(identifier: "pl_PL")))
        return "\(sign)\(Money.format(cents)) (\(sign)\(percent))"
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MovableAssetEditor: View {
    @Environment(\.dismiss) private var dismiss
    let asset: MovableAsset
    let onSave: (MovableAsset) -> Bool
    @State private var name: String
    @State private var category: MovableCategory
    @State private var purchaseDate: Date
    @State private var purchaseValue: String
    @State private var serialNumber: String
    @State private var vin: String
    @State private var registrationNumber: String
    @State private var mileage: String
    @State private var errorMessage: String?

    init(asset: MovableAsset, onSave: @escaping (MovableAsset) -> Bool) {
        self.asset = asset
        self.onSave = onSave
        _name = State(initialValue: asset.name)
        _category = State(initialValue: asset.category)
        _purchaseDate = State(initialValue: MovableDay.date(asset.purchaseDate))
        _purchaseValue = State(initialValue: movableAmountInput(asset.purchaseValueCents))
        _serialNumber = State(initialValue: asset.serialNumber ?? "")
        _vin = State(initialValue: asset.vin ?? "")
        _registrationNumber = State(initialValue: asset.registrationNumber ?? "")
        _mileage = State(initialValue: asset.mileageKm.map(String.init) ?? "")
    }

    private static func message(for asset: MovableAsset) -> String {
        if asset.name.isEmpty { return "Podaj nazwę." }
        switch asset.category {
        case .car:
            if asset.vin == nil { return "Podaj VIN samochodu." }
            if asset.registrationNumber == nil { return "Podaj numer rejestracyjny samochodu." }
        case .computer:
            if asset.serialNumber == nil { return "Podaj numer seryjny komputera." }
        case .other: break
        }
        return "Sprawdź nazwę, datę i wartość zakupu."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(asset.name.isEmpty ? "Dodaj składnik majątku" : "Edytuj pozycję").font(.title2.bold())
            Form {
                TextField("Nazwa (np. Skoda Octavia, MacBook Pro)", text: $name)
                Picker("Kategoria", selection: $category) {
                    ForEach(MovableCategory.allCases) { Text($0.title).tag($0) }
                }
                DatePicker("Data zakupu", selection: $purchaseDate, in: ...Date(), displayedComponents: .date)
                TextField("Wartość w dniu zakupu (zł)", text: $purchaseValue)
                switch category {
                case .car:
                    TextField("VIN", text: $vin)
                    TextField("Numer rejestracyjny", text: $registrationNumber)
                    TextField("Aktualny przebieg (km, opcjonalnie)", text: $mileage)
                case .computer:
                    TextField("Numer seryjny", text: $serialNumber)
                case .other:
                    TextField("Numer seryjny (opcjonalnie)", text: $serialNumber)
                }
            }
            .frame(height: category == .car ? 280 : 220)
            Text("Wyceny dodasz po zapisaniu pozycji. Kwoty wpisuj bez separatorów tysięcy.")
                .font(.caption).foregroundStyle(.secondary)
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let value = Money.parse(purchaseValue), value > 0 else {
                        errorMessage = "Podaj dodatnią wartość zakupu."
                        return
                    }
                    var updated = asset
                    updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.category = category
                    updated.purchaseDate = MovableDay.string(purchaseDate)
                    updated.purchaseValueCents = value
                    updated.serialNumber = serialNumber
                    updated.vin = vin
                    updated.registrationNumber = registrationNumber
                    let mileageText = mileage.trimmingCharacters(in: .whitespacesAndNewlines)
                    if category == .car, !mileageText.isEmpty {
                        guard let km = MovableAsset.parseMileage(mileageText) else {
                            errorMessage = "Przebieg wpisz jako liczbę kilometrów, np. 85000."
                            return
                        }
                        updated.mileageKm = km
                    } else {
                        updated.mileageKm = nil
                    }
                    updated = updated.normalized()
                    guard updated.isValid else { errorMessage = Self.message(for: updated); return }
                    if onSave(updated) { dismiss() } else { errorMessage = "Nie udało się zapisać pozycji." }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 540)
    }
}

private struct MovableValuationEditor: View {
    @Environment(\.dismiss) private var dismiss
    let valuation: MovableValuation
    let onSave: (MovableValuation) -> Bool
    @State private var date: Date
    @State private var amount: String
    @State private var error = false

    init(valuation: MovableValuation, onSave: @escaping (MovableValuation) -> Bool) {
        self.valuation = valuation
        self.onSave = onSave
        _date = State(initialValue: MovableDay.date(valuation.date))
        _amount = State(initialValue: movableAmountInput(valuation.amountCents))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(valuation.amountCents == 0 ? "Dodaj wycenę" : "Edytuj wycenę").font(.title2.bold())
            Form {
                DatePicker("Data wyceny", selection: $date, displayedComponents: .date)
                TextField("Aktualna wartość (zł)", text: $amount)
            }
            .frame(height: 90)
            Text("Przyszłe wyceny nie zwiększają dzisiejszej wartości majątku.")
                .font(.caption).foregroundStyle(.secondary)
            if error { Text("Podaj dodatnią kwotę; w danym dniu może być jedna wycena.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let cents = Money.parse(amount), cents > 0 else { error = true; return }
                    let updated = MovableValuation(id: valuation.id, date: MovableDay.string(date), amountCents: cents)
                    if onSave(updated) { dismiss() } else { error = true }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}
