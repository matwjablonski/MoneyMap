import SwiftUI

/// The shared base of companies: the only place where they are added, edited and removed.
struct StockCatalogView: View {
    @EnvironmentObject private var store: BudgetStore
    @Binding var filter: StockFilter
    @State private var expandedID: String?
    @State private var editedInstrument: StockInstrument?
    @State private var pricedInstrument: StockInstrument?
    @State private var instrumentPendingDeletion: StockInstrument?

    var body: some View {
        let instruments = store.document.allStockInstruments.sorted { $0.symbol < $1.symbol }
        let visible = instruments.filter(filter.matches)
        let marks = store.document.stockAllocationMarks()

        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(visible.count == instruments.count ? "Spółki w bazie: \(instruments.count)"
                     : "Spółki: \(visible.count) z \(instruments.count)")
                    .foregroundStyle(.secondary)
                Spacer()
                Button { editedInstrument = StockInstrument(id: UUID().uuidString, symbol: "",
                                                            name: "", pricePerShareTenThousandthPLN: 0) } label: {
                    Label("Dodaj do bazy", systemImage: "plus")
                }
            }
            if instruments.isEmpty {
                ContentUnavailableView("Baza akcji jest pusta", systemImage: "chart.line.uptrend.xyaxis",
                                       description: Text("Dodaj spółkę lub fundusz raz i korzystaj z niego na IKE, IKZE i rachunku zwykłym."))
            } else {
                StockFilterBar(instruments: instruments, filter: $filter)
                if visible.isEmpty {
                    Text("Żadna spółka nie pasuje do filtrów.").foregroundStyle(.secondary)
                }
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(visible) { row($0, mark: marks[$0.id]) }
                }
            }
        }
        .sheet(item: $editedInstrument) { instrument in
            StockInstrumentEditor(instrument: instrument) { updated in
                guard store.upsertStockInstrument(updated) else { return false }
                expandedID = updated.id
                if !filter.matches(updated) { filter = StockFilter() }
                return true
            }
        }
        .sheet(item: $pricedInstrument) { instrument in
            StockPriceEditor(instrument: instrument) { store.setManualStockPrice($0, for: instrument) }
        }
        .confirmationDialog("Usunąć akcję ze wspólnej bazy?", isPresented: Binding(
            get: { instrumentPendingDeletion != nil },
            set: { if !$0 { instrumentPendingDeletion = nil } }
        )) {
            Button("Usuń akcję i historię wszystkich rachunków", role: .destructive) {
                if let instrument = instrumentPendingDeletion { store.removeStockInstrument(id: instrument.id) }
                instrumentPendingDeletion = nil
            }
        } message: {
            Text("Zostaną usunięte transakcje \(instrumentPendingDeletion?.symbol ?? "tej akcji") na IKE, IKZE i rachunku zwykłym.")
        }
    }

    private func row(_ instrument: StockInstrument, mark: AllocationMark?) -> some View {
        let expanded = expandedID == instrument.id
        let price = instrument.pricePerShareTenThousandthPLN > 0
            ? StockDecimal.format(instrument.pricePerShareTenThousandthPLN) + " zł" : "Brak kursu"
        let dividend = DividendAnalyzer.summary(for: instrument)

        return VStack(alignment: .leading, spacing: 0) {
            Button { expandedID = expanded ? nil : instrument.id } label: {
                HStack {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .foregroundStyle(.secondary).frame(width: 14)
                    Text(instrument.symbol).fontWeight(.semibold).frame(width: 90, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(instrument.name)
                        Text(stockClassification(instrument))
                            .font(.caption).foregroundStyle(.secondary)
                        // Under the name, so that a narrow window does not squeeze the other columns.
                        if let mark { AllocationBadge(mark: mark) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if let dividend {
                        HStack(spacing: 4) {
                            Image(systemName: dividend.status == .none ? "minus.circle" : "banknote")
                                .foregroundStyle(DividendFormat.color(for: dividend.status))
                            Text(dividend.badgeText).foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                    Text(price).monospacedDigit().frame(width: 140, alignment: .trailing)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(["\(instrument.name), \(instrument.symbol), \(stockClassification(instrument)), \(price)",
                                 mark.map(AllocationBadge.accessibilityText)].compactMap { $0 }.joined(separator: ", "))
            .accessibilityValue(expanded ? "Rozwinięte" : "Zwinięte")
            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Button("Wpisz kurs") { pricedInstrument = instrument }
                        Button("Edytuj akcję") { editedInstrument = instrument }
                        Spacer()
                        Button(role: .destructive) { instrumentPendingDeletion = instrument } label: {
                            Label("Usuń z bazy", systemImage: "trash")
                        }
                    }
                    StockQuoteLine(instrument: instrument)
                    Label(DividendFormat.detail(dividend, instrument: instrument, heldValueCents: 0),
                          systemImage: "banknote")
                        .font(.callout).foregroundStyle(.secondary)
                    DividendYearsPanel(report: store.document.dividendReport(for: instrument),
                                       instrument: instrument, account: nil,
                                       pays: dividend?.status == .pays)
                }
                .padding([.horizontal, .bottom], 12)
            }
        }
        .background(expanded ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 10))
    }
}
