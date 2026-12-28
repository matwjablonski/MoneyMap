import AppKit
import Foundation

enum PriceWatchCheckOutcome { case completed, busy, allFailed }

extension BudgetStore {
    nonisolated static let priceWatchInterval: TimeInterval = 30 * 60
    nonisolated static let priceWatchBusyRetry: TimeInterval = 60
    nonisolated static let priceWatchFailureRetry: TimeInterval = 5 * 60

    /// Starts the periodic check (immediately, then every 30 minutes and after the Mac wakes up).
    /// Busy or fully failed cycles are retried sooner than the regular interval.
    func startPriceWatchMonitoring(interval: TimeInterval = BudgetStore.priceWatchInterval) {
        guard priceWatchTask == nil else { return }
        priceWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let step = await self?.runPriceWatchStep(interval: interval) else { return }
                await step.sleep(step.delay)
            }
        }
        priceWatchWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if await self.checkPriceWatches() == .busy {
                    await self.priceWatchSleep(Self.priceWatchBusyRetry)
                    await self.checkPriceWatches()
                }
            }
        }
        Task { await refreshPriceAlertAuthorization() }
    }

    private func runPriceWatchStep(interval: TimeInterval) async
        -> (sleep: (TimeInterval) async -> Void, delay: TimeInterval) {
        let outcome = await checkPriceWatches()
        let delay: TimeInterval
        switch outcome {
        case .completed: delay = interval
        case .busy: delay = min(interval, Self.priceWatchBusyRetry)
        case .allFailed: delay = min(interval, Self.priceWatchFailureRetry)
        }
        return (priceWatchSleep, delay)
    }

    func stopPriceWatchMonitoring() {
        priceWatchTask?.cancel()
        priceWatchTask = nil
        if let observer = priceWatchWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            priceWatchWakeObserver = nil
        }
    }

    func refreshPriceAlertAuthorization() async {
        priceAlertAuthorization = await priceAlertNotifier.authorization()
    }

    func requestPriceAlertAuthorization() async {
        priceAlertAuthorization = await priceAlertNotifier.requestAuthorization()
    }

    func sendTestPriceAlert() async {
        priceAlertAuthorization = await priceAlertNotifier.authorization()
        if priceAlertAuthorization == .notDetermined { await requestPriceAlertAuthorization() }
        priceAlertTestResult = nil
        let delivered = await priceAlertNotifier.deliver(title: "Money Map: powiadomienie testowe",
                                                         body: "Tak będą wyglądać alerty o spadku ceny.",
                                                         id: "price-alert-test")
        priceAlertAuthorization = await priceAlertNotifier.authorization()
        switch priceAlertAuthorization {
        case .authorized:
            priceAlertTestResult = delivered
                ? "Wysłano powiadomienie testowe. Jeśli go nie widać, sprawdź tryb Skupienia / Nie przeszkadzać i styl powiadomień (Banery lub Alerty) dla Money Map w Ustawieniach systemowych."
                : "macOS nie przyjął powiadomienia. Spróbuj ponownie lub sprawdź ustawienia powiadomień."
        case .denied:
            priceAlertTestResult = "Brak zgody na powiadomienia. Włącz je dla Money Map w Ustawieniach systemowych → Powiadomienia."
        case .notDetermined, .unknown:
            priceAlertTestResult = "macOS nie zapytał jeszcze o zgodę lub ją odrzucił. Kliknij ponownie albo włącz powiadomienia w Ustawieniach systemowych."
        case .unavailable:
            priceAlertTestResult = "Powiadomienia systemowe działają tylko w zbudowanej aplikacji Money Map.app."
        }
    }

    @discardableResult
    func savePriceWatch(_ watch: PriceWatch) -> Bool {
        guard document.upsertPriceWatch(watch) else { return false }
        save()
        return true
    }

    func removePriceWatch(id: String) {
        document.removePriceWatch(id: id)
        priceWatchErrors.removeValue(forKey: id)
        save()
    }

    /// One cycle over the watches of every context, not only the active one: refresh prices of watched
    /// assets, then alert on new crossings. Prices and alert state are written only into the watch's own context.
    @discardableResult
    func checkPriceWatches() async -> PriceWatchCheckOutcome {
        // Never touch the file while it is loading, blocked or has an unsaved conflict:
        // a background save would raise errors or roll the alert state back.
        guard !isLoading, !isLoadBlocked, !hasPendingSave else { return .busy }
        guard !isCheckingPriceWatches else { return .busy }
        guard file.contexts.contains(where: { !$0.document.allPriceWatches.isEmpty }) else { return .completed }
        isCheckingPriceWatches = true
        defer { isCheckingPriceWatches = false }
        let contextIDs = file.contexts.map(\.id)
        var refreshed: Set<ContextScopedID> = []
        var failed = false
        var changed = false
        for contextID in contextIDs {
            for watch in document(in: contextID)?.allPriceWatches ?? [] {
                // The context may have been removed while an earlier refresh was running.
                guard let document = document(in: contextID) else { break }
                guard document.watchedAsset(for: watch) != nil else {
                    // Sold or removed: stop polling and re-arm, so buying it again can alert.
                    priceWatchErrors[watch.id] = "Aktywo nie jest już w portfelu."
                    failed = true
                    if updateDocument(in: contextID, { document in
                        guard var current = document.allPriceWatches.first(where: { $0.id == watch.id }),
                              current.averageAlertActive != false || current.thresholdAlertActive != false
                        else { return false }
                        current.averageAlertActive = false
                        current.thresholdAlertActive = false
                        document.replacePriceWatch(current)
                        return true
                    }) { changed = true }
                    continue
                }
                switch await refreshPrice(for: watch, in: contextID) {
                case .current: refreshed.insert(ContextScopedID(contextID: contextID, id: watch.id))
                case .failed: failed = true
                case .skipped: break
                }
            }
        }
        let namesContexts = file.contexts.count > 1
        var alerts: [(alert: PriceAlert, contextName: String?)] = []
        for contextID in contextIDs {
            guard let document = document(in: contextID) else { continue }
            let contextName = namesContexts ? file.context(id: contextID)?.name : nil
            for watch in document.allPriceWatches
            where refreshed.contains(ContextScopedID(contextID: contextID, id: watch.id)) {
                guard let asset = document.watchedAsset(for: watch), let price = asset.priceTicks else {
                    priceWatchErrors[watch.id] = "Brak aktualnej ceny. Sprawdź kurs aktywa."
                    continue
                }
                priceWatchErrors.removeValue(forKey: watch.id)
                var updated = watch
                alerts += updated.evaluate(assetName: asset.name, priceTicks: price,
                                           averageTicks: asset.averageTicks, now: priceWatchClock())
                    .map { ($0, contextName) }
                if updated != watch, updateDocument(in: contextID, { document in
                    document.replacePriceWatch(updated)
                    return true
                }) { changed = true }
            }
        }
        if changed { save(rotatesBackup: false) }
        if !refreshed.isEmpty { priceWatchLastChecked = priceWatchClock() }
        await refreshPriceAlertAuthorization()
        // Deliver only alerts that survived the save; a rolled-back one would repeat every cycle.
        // With an iCloud folder the write is asynchronous, so wait for it before checking.
        await waitForRemoteSaves()
        let persisted = Set(file.contexts.flatMap(\.document.allPriceWatches).flatMap(\.history).map(\.id))
        for (alert, contextName) in alerts where persisted.contains(alert.id) {
            await priceAlertNotifier.deliver(title: PriceAlertText.title(for: alert, contextName: contextName),
                                             body: PriceAlertText.body(for: alert), id: alert.id)
        }
        // A refresh discarded this cycle (already running, data changed) is neither a success nor a failure.
        return refreshed.isEmpty && failed ? .allFailed : .completed
    }

    private enum WatchPriceRefresh { case current, skipped, failed }

    /// `.current` when the price used for evaluation is fresh (or deliberately manual); the refresh
    /// runs in the watch's own context and its returned message decides the result.
    private func refreshPrice(for watch: PriceWatch, in contextID: String) async -> WatchPriceRefresh {
        guard let document = document(in: contextID) else { return .skipped }
        let error: String?
        switch watch.kind {
        case .stock:
            error = await refreshStockPrice(id: watch.assetID, in: contextID)
        case .crypto:
            guard let asset = document.allCryptoAssets.first(where: { $0.id == watch.assetID }) else { return .skipped }
            guard asset.quoteSource == .coinbase || asset.pricePerUnitPLNUnits == 0 else { return .current }
            error = await refreshCryptoPrice(id: watch.assetID, in: contextID)
        case .gold:
            guard document.gold?.effectiveQuoteSource != .manual else { return .current }
            error = await refreshGoldPrice(in: contextID)
        case .silver:
            guard document.silver?.effectiveQuoteSource != .manual else { return .current }
            error = await refreshSilverPrice(in: contextID)
        }
        guard let error else { return .current }
        guard error != Self.discardedQuoteMessage else { return .skipped }
        priceWatchErrors[watch.id] = error
        return .failed
    }
}
