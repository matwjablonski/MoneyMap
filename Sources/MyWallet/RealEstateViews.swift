import SwiftUI

private enum PropertyArea {
    static func parse(_ text: String) -> Int? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !value.isEmpty, value.filter({ $0 == "." }).count <= 1,
              value.allSatisfy({ $0.isNumber || $0 == "." }),
              let decimal = Decimal(string: value), decimal > 0 else { return nil }
        let units = decimal * 100
        guard units <= Decimal(Int.max),
              units == Decimal(Int(truncating: NSDecimalNumber(decimal: units))) else { return nil }
        return NSDecimalNumber(decimal: units).intValue
    }

    static func format(_ units: Int) -> String {
        (Double(units) / 100).formatted(.number.locale(Locale(identifier: "pl_PL"))
            .precision(.fractionLength(0...2)))
    }
}

private func propertyAmountInput(_ cents: Int) -> String {
    String(format: "%.2f", Double(cents) / 100).replacingOccurrences(of: ".", with: ",")
}

private struct ValuationEdit: Identifiable {
    let propertyID: String
    let valuation: PropertyValuation
    var id: String { valuation.id }
}

struct RealEstateWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var editedProperty: RealEstateProperty?
    @State private var editedValuation: ValuationEdit?
    @State private var propertyPendingDeletion: RealEstateProperty?
    @State private var valuationPendingDeletion: ValuationEdit?

    private var properties: [RealEstateProperty] {
        store.document.allRealEstateProperties.sorted {
            $0.address.localizedStandardCompare($1.address) == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nieruchomości").font(.largeTitle.bold())
                    Text("Cena zakupu i historia szacowanych wartości")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    editedProperty = RealEstateProperty(id: UUID().uuidString, address: "",
                        areaHundredthsSquareMeters: 0, purchasePriceCents: 0, valuations: [])
                } label: { Label("Dodaj nieruchomość", systemImage: "plus") }
                .buttonStyle(.borderedProminent)
            }
            if properties.isEmpty {
                ContentUnavailableView("Brak nieruchomości", systemImage: "house",
                    description: Text("Dodaj nieruchomość i pierwszą wycenę, aby uwzględnić ją w majątku."))
                    .frame(maxWidth: .infinity, minHeight: 230)
            } else {
                let valued = properties.compactMap { $0.latestValuation()?.amountCents }
                HStack {
                    Text("\(properties.count) nieruchomości")
                    Spacer()
                    Text(valued.isEmpty ? "Brak aktualnych wycen" : "Ostatnie wyceny: \(Money.format(valued.reduce(0, +)))")
                        .fontWeight(.semibold)
                }
                .foregroundStyle(.secondary)
                ForEach(properties) { property in propertyCard(property) }
            }
        }
        .sheet(item: $editedProperty) { property in
            RealEstatePropertyEditor(property: property) { updated in
                guard store.document.upsertRealEstateProperty(updated) else { return false }
                store.save()
                return true
            }
        }
        .sheet(item: $editedValuation) { edit in
            PropertyValuationEditor(valuation: edit.valuation) { updated in
                guard store.document.upsertPropertyValuation(updated, propertyID: edit.propertyID) else { return false }
                store.save()
                return true
            }
        }
        .confirmationDialog("Usunąć nieruchomość?", isPresented: Binding(
            get: { propertyPendingDeletion != nil },
            set: { if !$0 { propertyPendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Usuń nieruchomość i historię wycen", role: .destructive) {
                if let propertyPendingDeletion,
                   store.document.removeRealEstateProperty(id: propertyPendingDeletion.id) { store.save() }
                propertyPendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { propertyPendingDeletion = nil }
        } message: { Text("Nieruchomość oraz jej wyceny zostaną usunięte z budżetu.") }
        .confirmationDialog("Usunąć wycenę?", isPresented: Binding(
            get: { valuationPendingDeletion != nil },
            set: { if !$0 { valuationPendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Usuń wycenę", role: .destructive) {
                if let valuationPendingDeletion,
                   store.document.removePropertyValuation(id: valuationPendingDeletion.valuation.id,
                       propertyID: valuationPendingDeletion.propertyID) { store.save() }
                valuationPendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { valuationPendingDeletion = nil }
        } message: { Text("Pozostałe wyceny tej nieruchomości pozostaną bez zmian.") }
    }

    private func propertyCard(_ property: RealEstateProperty) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(property.address).font(.title3.bold())
                    Text("\(PropertyArea.format(property.areaHundredthsSquareMeters)) m²")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { editedProperty = property } label: { Image(systemName: "pencil") }
                    .help("Edytuj nieruchomość")
                    .accessibilityLabel("Edytuj nieruchomość: \(property.address)")
                Button(role: .destructive) { propertyPendingDeletion = property } label: {
                    Image(systemName: "trash")
                }
                .help("Usuń nieruchomość")
                .accessibilityLabel("Usuń nieruchomość: \(property.address)")
            }
            HStack(spacing: 20) {
                metric("Cena zakupu", Money.format(property.purchasePriceCents))
                metric("Cena zakupu za m²", Money.format(property.purchasePricePerSquareMeterCents))
                metric("Ostatnia wycena", property.latestValuation().map {
                    "\(Money.format($0.amountCents)) · \($0.period)"
                } ?? "Brak wyceny")
            }
            HStack {
                Text("Historia wycen").font(.headline)
                Spacer()
                Button {
                    let formatter = DateFormatter()
                    formatter.dateFormat = "yyyy-MM-dd"
                    editedValuation = ValuationEdit(propertyID: property.id,
                        valuation: PropertyValuation(id: UUID().uuidString,
                            period: formatter.string(from: Date()), amountCents: 0))
                } label: { Label("Dodaj wycenę", systemImage: "plus") }
            }
            if property.valuations.isEmpty {
                Text("Brak zapisanych wycen. Cena zakupu nie jest używana jako bieżąca wycena.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(property.valuations.sorted {
                    PropertyPeriod.sortKey($0.period) > PropertyPeriod.sortKey($1.period)
                }) { valuation in
                    HStack {
                        Text(valuation.period).frame(width: 110, alignment: .leading)
                        Text(Money.format(valuation.amountCents)).monospacedDigit()
                        Spacer()
                        Text("\(Money.format(property.pricePerSquareMeterCents(for: valuation)))/m²")
                            .foregroundStyle(.secondary)
                        Button { editedValuation = ValuationEdit(propertyID: property.id, valuation: valuation) }
                            label: { Image(systemName: "pencil") }
                            .accessibilityLabel("Edytuj wycenę \(valuation.period): \(property.address)")
                        Button(role: .destructive) {
                            valuationPendingDeletion = ValuationEdit(propertyID: property.id, valuation: valuation)
                        } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Usuń wycenę \(valuation.period): \(property.address)")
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

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RealEstatePropertyEditor: View {
    @Environment(\.dismiss) private var dismiss
    let property: RealEstateProperty
    let onSave: (RealEstateProperty) -> Bool
    @State private var address: String
    @State private var area: String
    @State private var purchasePrice: String
    @State private var purchaseDate: String
    @State private var error = false

    init(property: RealEstateProperty, onSave: @escaping (RealEstateProperty) -> Bool) {
        self.property = property
        self.onSave = onSave
        _address = State(initialValue: property.address)
        _area = State(initialValue: property.areaHundredthsSquareMeters == 0 ? ""
                      : PropertyArea.format(property.areaHundredthsSquareMeters))
        _purchasePrice = State(initialValue: propertyAmountInput(property.purchasePriceCents))
        _purchaseDate = State(initialValue: property.purchaseDate ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(property.address.isEmpty ? "Dodaj nieruchomość" : "Edytuj nieruchomość")
                .font(.title2.bold())
            Form {
                TextField("Adres", text: $address)
                TextField("Metraż (m²)", text: $area)
                TextField("Cena zakupu (zł)", text: $purchasePrice)
                TextField("Data zakupu (RRRR lub RRRR-MM-DD, opcjonalnie)", text: $purchaseDate)
            }
            .frame(height: 220)
            Text("Wyceny dodasz do nieruchomości po jej zapisaniu. Kwoty wpisuj bez separatorów tysięcy.")
                .font(.caption).foregroundStyle(.secondary)
            if error { Text("Sprawdź adres, metraż, cenę i datę zakupu.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let areaUnits = PropertyArea.parse(area),
                          let price = Money.parse(purchasePrice) else { error = true; return }
                    var updated = property
                    updated.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.areaHundredthsSquareMeters = areaUnits
                    updated.purchasePriceCents = price
                    updated.purchaseDate = purchaseDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? nil : purchaseDate.trimmingCharacters(in: .whitespacesAndNewlines)
                    if onSave(updated) { dismiss() } else { error = true }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 540)
    }
}

private struct PropertyValuationEditor: View {
    @Environment(\.dismiss) private var dismiss
    let valuation: PropertyValuation
    let onSave: (PropertyValuation) -> Bool
    @State private var period: String
    @State private var amount: String
    @State private var error = false

    init(valuation: PropertyValuation, onSave: @escaping (PropertyValuation) -> Bool) {
        self.valuation = valuation
        self.onSave = onSave
        _period = State(initialValue: valuation.period)
        _amount = State(initialValue: valuation.amountCents == 0 ? "" : propertyAmountInput(valuation.amountCents))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(valuation.amountCents == 0 ? "Dodaj wycenę" : "Edytuj wycenę")
                .font(.title2.bold())
            Form {
                TextField("Rok lub data (RRRR / RRRR-MM-DD)", text: $period)
                TextField("Szacowana wartość (zł)", text: $amount)
            }
            .frame(height: 110)
            Text("Wycena z samym rokiem jest porządkowana na koniec tego roku. Przyszłe wyceny nie zwiększają dzisiejszej wartości majątku.")
                .font(.caption).foregroundStyle(.secondary)
            if error { Text("Podaj prawidłowy okres i dodatnią kwotę; w danym okresie może być jedna wycena.")
                .foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") {
                    guard let cents = Money.parse(amount), cents > 0 else { error = true; return }
                    let updated = PropertyValuation(id: valuation.id,
                        period: period.trimmingCharacters(in: .whitespacesAndNewlines),
                        amountCents: cents)
                    if onSave(updated) { dismiss() } else { error = true }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 520)
    }
}
