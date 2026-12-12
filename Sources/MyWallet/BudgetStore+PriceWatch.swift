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

    /// One cycle: refresh prices of watched assets, then alert on new crossings.
    @discardableResult
    func checkPriceWatches() async -> PriceWatchCheckOutcome {
        // Never touch the document while it is loading, blocked or has an unsaved conflict:
        // a background save would raise errors or roll the alert state back.
        guard !isLoading, !isLoadBlocked, !hasPendingSave else { return .busy }
        guard !isCheckingPriceWatches else { return .busy }
        guard !document.allPriceWatches.isEmpty else { return .completed }
        isCheckingPriceWatches = true
        defer { isCheckingPriceWatches = false }
        var refreshed: Set<String> = []
        var changed = false
        for watch in document.allPriceWatches {
            guard document.watchedAsset(for: watch) != nil else {
                // Sold or removed: stop polling and re-arm, so buying it again can alert.
                priceWatchErrors[watch.id] = "Aktywo nie jest już w portfelu."
                if var current = document.allPriceWatches.first(where: { $0.id == watch.id }),
                   current.averageAlertActive != false || current.thresholdAlertActive != false {
                    current.averageAlertActive = false
                    current.thresholdAlertActive = false
                    document.replacePriceWatch(current)
                    changed = true
                }
                continue
            }
            if await refreshPrice(for: watch) { refreshed.insert(watch.id) }
        }
        var alerts: [PriceAlert] = []
        for watch in document.allPriceWatches where refreshed.contains(watch.id) {
            guard let asset = document.watchedAsset(for: watch), let price = asset.priceTicks else {
                priceWatchErrors[watch.id] = "Brak aktualnej ceny. Sprawdź kurs aktywa."
                continue
            }
            priceWatchErrors.removeValue(forKey: watch.id)
            var updated = watch
            alerts += updated.evaluate(assetName: asset.name, priceTicks: price,
                                       averageTicks: asset.averageTicks, now: priceWatchClock())
            if updated != watch {
                document.replacePriceWatch(updated)
                changed = true
            }
        }
        if changed { save() }
        if !refreshed.isEmpty { priceWatchLastChecked = priceWatchClock() }
        await refreshPriceAlertAuthorization()
        // Deliver only alerts that survived the save; a rolled-back one would repeat every cycle.
        // With an iCloud folder the write is asynchronous, so wait for it before checking.
        await waitForRemoteSaves()
        let persisted = Set(document.allPriceWatches.flatMap(\.history).map(\.id))
        for alert in alerts where persisted.contains(alert.id) {
            await priceAlertNotifier.deliver(title: PriceAlertText.title(for: alert),
                                             body: PriceAlertText.body(for: alert), id: alert.id)
        }
        return refreshed.isEmpty && !document.allPriceWatches.isEmpty ? .allFailed : .completed
    }

    /// Returns true when the price used for evaluation is current (or deliberately manual).
    private func refreshPrice(for watch: PriceWatch) async -> Bool {
        switch watch.kind {
        case .stock:
            await refreshStockPrice(id: watch.assetID)
            return report(stockPriceErrors[watch.assetID], for: watch)
        case .crypto:
            guard let asset = document.allCryptoAssets.first(where: { $0.id == watch.assetID }) else { return false }
            if asset.quoteSource == .coinbase || asset.pricePerUnitPLNUnits == 0 {
                await refreshCryptoPrice(id: watch.assetID)
                return report(cryptoPriceErrors[watch.assetID], for: watch)
            }
            return report(nil, for: watch)
        case .gold:
            if document.gold?.effectiveQuoteSource != .manual {
                await refreshGoldPrice()
                return report(goldPriceError, for: watch)
            }
            return report(nil, for: watch)
        case .silver:
            if document.silver?.effectiveQuoteSource != .manual {
                await refreshSilverPrice()
                return report(silverPriceError, for: watch)
            }
            return report(nil, for: watch)
        }
    }

    private func report(_ error: String?, for watch: PriceWatch) -> Bool {
        if let error {
            priceWatchErrors[watch.id] = error
            return false
        }
        return true
    }
}
