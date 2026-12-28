import SwiftUI

private func alertDateText(_ iso: String) -> String {
    guard let date = ISO8601DateFormatter().date(from: iso) else { return iso }
    return date.formatted(.dateTime.day().month().hour().minute().locale(Locale(identifier: "pl_PL")))
}

private struct PriceWatchStatus {
    let text: String
    let symbol: String
    let color: Color

    init(watch: PriceWatch, asset: WatchedAsset?) {
        guard let asset, let price = asset.priceTicks else {
            text = asset == nil ? "Aktywo nie jest już w portfelu" : "Brak ceny"
            symbol = "questionmark.circle"; color = .secondary
            return
        }
        var reasons: [String] = []
        if watch.alertBelowAverage, let average = asset.averageTicks, price < average {
            reasons.append("poniżej średniej zakupu")
        }
        if let threshold = watch.thresholdTicks, threshold > 0, price < threshold {
            reasons.append("poniżej progu")
        }
        if reasons.isEmpty {
            text = "W normie"; symbol = "checkmark.circle.fill"; color = .green
        } else {
            text = reasons.joined(separator: " i ").prefix(1).uppercased() + reasons.joined(separator: " i ").dropFirst()
            symbol = "exclamationmark.triangle.fill"; color = .orange
        }
    }
}

struct PriceWatchWorkspaceView: View {
    @EnvironmentObject private var store: BudgetStore
    let showAdvice: () -> Void
    @State private var editing: PriceWatch?
    @State private var pendingDeletion: PriceWatch?

    private var watches: [PriceWatch] { store.document.allPriceWatches }
    private var history: [PriceAlert] {
        watches.flatMap(\.history).sorted { $0.date > $1.date }.prefix(20).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Alert, gdy cena spadnie poniżej średniej ceny zakupu lub własnego progu.")
                        .foregroundStyle(.secondary)
                    statusLine
                }
                Spacer()
                Button { Task { await store.checkPriceWatches() } } label: {
                    if store.isCheckingPriceWatches { ProgressView().controlSize(.small) }
                    else { Label("Sprawdź teraz", systemImage: "arrow.clockwise") }
                }
                .accessibilityLabel(store.isCheckingPriceWatches ? "Trwa sprawdzanie cen" : "Sprawdź teraz")
                .disabled(watches.isEmpty || store.isCheckingPriceWatches)
                Button("Podpowiedzi", action: showAdvice)
                Button { Task { await store.sendTestPriceAlert() } } label: {
                    Label("Powiadomienie testowe", systemImage: "bell")
                }
                Button { editing = newWatch() } label: {
                    Label("Dodaj obserwację", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(availableAssets(for: nil).isEmpty)
            }
            authorizationNotice
            testResultNotice
            if watches.isEmpty {
                ContentUnavailableView("Brak obserwowanych aktywów", systemImage: "bell.badge",
                    description: Text(store.document.watchableAssets.isEmpty
                        ? "Dodaj akcje, kryptowaluty, złoto lub srebro w Inwestycjach, aby je obserwować."
                        : "Wybierz aktywo i ustaw alert poniżej średniej ceny zakupu lub własnego progu."))
                    .frame(maxWidth: .infinity, minHeight: 240)
            } else {
                VStack(spacing: 12) {
                    ForEach(watches) { watch in row(watch) }
                }
                historyPanel
            }
        }
        .task { await store.refreshPriceAlertAuthorization() }
        .sheet(item: $editing) { draft in
            PriceWatchEditor(watch: draft, assets: availableAssets(for: draft)) { saved in
                guard store.savePriceWatch(saved) else { return false }
                Task {
                    if store.priceAlertAuthorization != .authorized { await store.requestPriceAlertAuthorization() }
                    await store.checkPriceWatches()
                }
                return true
            }
        }
        .confirmationDialog("Usunąć obserwację?", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion) { watch in
            Button("Usuń", role: .destructive) { store.removePriceWatch(id: watch.id) }
        } message: { watch in
            Text("Historia alertów dla tej obserwacji też zostanie usunięta.")
        }
    }

    private var statusLine: some View {
        Group {
            if let last = store.priceWatchLastChecked {
                Text("Ostatnie sprawdzenie: \(last.formatted(date: .omitted, time: .shortened)) · następne co 30 minut, dopóki aplikacja jest uruchomiona")
            } else {
                Text("Sprawdzanie co 30 minut, dopóki aplikacja jest uruchomiona.")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var testResultNotice: some View {
        if let result = store.priceAlertTestResult {
            HStack(spacing: 10) {
                Label(result, systemImage: store.priceAlertAuthorization == .authorized ? "checkmark.circle" : "bell.slash")
                    .font(.callout)
                    .foregroundStyle(store.priceAlertAuthorization == .authorized ? Color.secondary : Color.orange)
                if store.priceAlertAuthorization != .authorized && store.priceAlertAuthorization != .unavailable {
                    Button("Otwórz Ustawienia systemowe") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var authorizationNotice: some View {
        switch store.priceAlertAuthorization {
        case .denied:
            Label("Powiadomienia systemowe są wyłączone. Włącz je dla Money Map w Ustawieniach systemowych → Powiadomienia; do tego czasu alerty trafiają tylko do historii poniżej.",
                  systemImage: "bell.slash")
                .foregroundStyle(.orange).font(.callout)
        case .unavailable:
            Label("Powiadomienia systemowe działają tylko w zbudowanej aplikacji Money Map.app. Alerty trafiają do historii.",
                  systemImage: "info.circle")
                .foregroundStyle(.secondary).font(.callout)
        case .notDetermined:
            Label("macOS zapyta o zgodę na powiadomienia przy dodaniu pierwszej obserwacji lub po kliknięciu „Powiadomienie testowe”.",
                  systemImage: "info.circle")
                .foregroundStyle(.secondary).font(.callout)
        case .unknown, .authorized:
            EmptyView()
        }
    }

    private func row(_ watch: PriceWatch) -> some View {
        let asset = store.document.watchedAsset(for: watch)
        let status = PriceWatchStatus(watch: watch, asset: asset)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(asset?.name ?? "Nieznane aktywo").font(.headline)
                    Text(watch.kind.title).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Label(status.text, systemImage: status.symbol).foregroundStyle(status.color)
                Button { editing = watch } label: { Image(systemName: "pencil") }
                    .buttonStyle(.plain).accessibilityLabel("Edytuj obserwację \(asset?.name ?? "")")
                Button(role: .destructive) { pendingDeletion = watch } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundStyle(.red)
                    .accessibilityLabel("Usuń obserwację \(asset?.name ?? "")")
            }
            HStack(spacing: 14) {
                metric("Aktualna cena", asset?.priceTicks.map(PriceTicks.format) ?? "—")
                metric("Średnia cena zakupu", asset?.averageTicks.map(PriceTicks.format) ?? "—",
                       dimmed: !watch.alertBelowAverage)
                metric("Własny próg", watch.thresholdTicks.map(PriceTicks.format) ?? "—")
            }
            if let error = store.priceWatchErrors[watch.id] {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
    }

    private func metric(_ title: String, _ value: String, dimmed: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.title3.bold()).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
            Text(dimmed ? "\(title) · alert wyłączony" : title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(dimmed ? 0.6 : 1)
    }

    private var historyPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Historia alertów").font(.title3.bold())
            if history.isEmpty {
                Text("Jeszcze nie było żadnego alertu.").foregroundStyle(.secondary)
            } else {
                ForEach(history) { alert in
                    HStack {
                        Text(alertDateText(alert.date)).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                        Text("\(alert.assetName): \(alert.reason.title)")
                        Spacer()
                        Text("\(PriceTicks.format(alert.priceTicks)) < \(PriceTicks.format(alert.referenceTicks))")
                            .monospacedDigit()
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
    }

    private func availableAssets(for draft: PriceWatch?) -> [WatchedAsset] {
        let taken = Set(watches.filter { $0.id != draft?.id }.map { "\($0.kind.rawValue):\($0.assetID)" })
        return store.document.watchableAssets.filter { !taken.contains($0.id) }
    }

    private func newWatch() -> PriceWatch {
        let first = availableAssets(for: nil).first
        return PriceWatch(id: UUID().uuidString, kind: first?.kind ?? .stock, assetID: first?.assetID ?? "",
                          alertBelowAverage: true, thresholdTicks: nil)
    }
}

private struct PriceWatchEditor: View {
    @Environment(\.dismiss) private var dismiss
    let watch: PriceWatch
    let assets: [WatchedAsset]
    let onSave: (PriceWatch) -> Bool
    @State private var assetKey: String
    @State private var belowAverage: Bool
    @State private var thresholdText: String
    @State private var error: String?

    init(watch: PriceWatch, assets: [WatchedAsset], onSave: @escaping (PriceWatch) -> Bool) {
        self.watch = watch
        self.assets = assets
        self.onSave = onSave
        _assetKey = State(initialValue: "\(watch.kind.rawValue):\(watch.assetID)")
        _belowAverage = State(initialValue: watch.alertBelowAverage)
        _thresholdText = State(initialValue: watch.thresholdTicks.map {
            (Decimal($0) / 10_000).formatted(.number.precision(.fractionLength(0...4)).grouping(.never)
                .locale(Locale(identifier: "pl_PL")))
        } ?? "")
    }

    private var selected: WatchedAsset? { assets.first { $0.id == assetKey } }
    private var unit: String {
        switch selected?.kind {
        case .stock: return "za akcję"
        case .crypto: return "za jednostkę"
        case .gold, .silver: return "za gram"
        case nil: return ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(assets.contains { $0.id == "\(watch.kind.rawValue):\(watch.assetID)" } ? "Obserwacja aktywa" : "Nowa obserwacja")
                .font(.title2.bold())
            Picker("Aktywo", selection: $assetKey) {
                ForEach(assets) { Text("\($0.name) · \($0.kind.title)").tag($0.id) }
            }
            if let selected {
                Text("Aktualna cena: \(selected.priceTicks.map(PriceTicks.format) ?? "brak") · średnia zakupu: \(selected.averageTicks.map(PriceTicks.format) ?? "brak") \(unit)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Alert, gdy cena spadnie poniżej średniej ceny zakupu", isOn: $belowAverage)
            TextField("Własny próg (zł \(unit))", text: $thresholdText)
                .textFieldStyle(.roundedBorder)
            Text("Alert pojawia się raz, gdy cena spadnie poniżej wartości. Kolejny dopiero po powrocie ceny powyżej niej. Jeśli cena jest już poniżej, pierwszy alert przyjdzie przy najbliższym sprawdzeniu.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                Button("Zapisz") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(selected == nil)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private func save() {
        guard let selected else { return }
        var threshold: Int?
        if !thresholdText.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let parsed = PriceTicks.parse(thresholdText) else {
                error = "Wpisz próg jako dodatnią kwotę w złotych, np. 125,50."
                return
            }
            threshold = parsed
        }
        guard belowAverage || threshold != nil else {
            error = "Włącz alert względem średniej ceny albo wpisz własny próg."
            return
        }
        var updated = watch
        updated.kind = selected.kind
        updated.assetID = selected.assetID
        updated.alertBelowAverage = belowAverage
        updated.thresholdTicks = threshold
        if onSave(updated) { dismiss() }
        else { error = "Nie udało się zapisać obserwacji. Sprawdź, czy aktywo nie jest już obserwowane." }
    }
}
