import Foundation

/// Prices on the watchlist are compared in 1/10 000 PLN per unit
/// (share, coin or gram) so that every asset class uses the same scale.
enum PriceWatchKind: String, Codable, CaseIterable, Identifiable {
    case stock, crypto, gold, silver
    var id: String { rawValue }
    var title: String {
        switch self {
        case .stock: return "Akcje"
        case .crypto: return "Kryptowaluty"
        case .gold: return "Złoto"
        case .silver: return "Srebro"
        }
    }
}

enum PriceAlertReason: String, Codable {
    case belowAverage, belowThreshold
    var title: String {
        switch self {
        case .belowAverage: return "poniżej średniej ceny zakupu"
        case .belowThreshold: return "poniżej ustawionego progu"
        }
    }
}

struct PriceAlert: Identifiable, Codable, Equatable {
    var id: String
    var date: String
    var assetName: String
    var reason: PriceAlertReason
    var priceTicks: Int
    var referenceTicks: Int
}

struct PriceWatch: Identifiable, Codable, Equatable {
    static let maxHistory = 50

    var id: String
    var kind: PriceWatchKind
    /// Stock instrument id, crypto asset id, or "gold" / "silver".
    var assetID: String
    var alertBelowAverage: Bool
    var thresholdTicks: Int?
    var averageAlertActive: Bool? = nil
    var thresholdAlertActive: Bool? = nil
    var alerts: [PriceAlert]? = nil

    var history: [PriceAlert] { alerts ?? [] }
    var hasCondition: Bool { alertBelowAverage || (thresholdTicks ?? 0) > 0 }

    /// Updates the armed/triggered state and returns only alerts that are new:
    /// one alert when the price crosses below a reference, none while it stays
    /// below, and a re-armed state once the price is back at or above it.
    mutating func evaluate(assetName: String, priceTicks: Int, averageTicks: Int?, now: Date) -> [PriceAlert] {
        guard priceTicks > 0 else { return [] }
        var fresh: [PriceAlert] = []
        let stamp = ISO8601DateFormatter().string(from: now)
        func check(_ reason: PriceAlertReason, enabled: Bool, reference: Int?, active: inout Bool?) {
            guard enabled, let reference, reference > 0, priceTicks < reference else {
                active = false
                return
            }
            if active != true {
                fresh.append(PriceAlert(id: UUID().uuidString, date: stamp, assetName: assetName,
                                        reason: reason, priceTicks: priceTicks, referenceTicks: reference))
            }
            active = true
        }
        check(.belowAverage, enabled: alertBelowAverage, reference: averageTicks, active: &averageAlertActive)
        check(.belowThreshold, enabled: (thresholdTicks ?? 0) > 0, reference: thresholdTicks,
              active: &thresholdAlertActive)
        if !fresh.isEmpty {
            alerts = Array((fresh + history).prefix(Self.maxHistory))
        }
        return fresh
    }
}

struct WatchedAsset: Identifiable, Equatable {
    var kind: PriceWatchKind
    var assetID: String
    var name: String
    var priceTicks: Int?
    var averageTicks: Int?
    var id: String { "\(kind.rawValue):\(assetID)" }
}

enum PriceTicks {
    static func format(_ ticks: Int) -> String {
        (Decimal(ticks) / 10_000).formatted(.number.precision(.fractionLength(2...4)).locale(Locale(identifier: "pl_PL")))
            + " zł"
    }

    /// Parses a PLN amount typed by the user ("12,50") into ticks.
    static func parse(_ text: String) -> Int? {
        let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Decimal(string: normalized), value > 0 else { return nil }
        var scaled = value * 10_000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        guard rounded >= 1, rounded <= Decimal(Int.max / 1_000) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }

    static func ticks(fromCents cents: Int) -> Int { cents.multipliedReportingOverflow(by: 100).partialValue }

    static func rounded(_ value: Decimal) -> Int? {
        var source = value
        var result = Decimal()
        NSDecimalRound(&result, &source, 0, .plain)
        guard result >= 0, result <= Decimal(Int.max / 1_000) else { return nil }
        return NSDecimalNumber(decimal: result).intValue
    }
}

extension BudgetDocument {
    var allPriceWatches: [PriceWatch] { priceWatches ?? [] }

    /// Held assets that can be watched, with current price and average purchase price.
    var watchableAssets: [WatchedAsset] {
        var result: [WatchedAsset] = []
        for instrument in allStockInstruments {
            let positions = allStockPositions.filter {
                $0.instrumentID == instrument.id && $0.remainingShares > 0
            }
            guard !positions.isEmpty else { continue }
            let shares = positions.reduce(0) { $0 + $1.remainingShares }
            let costs = positions.compactMap { $0.financialResult?.remainingCostCents }
            let average: Int? = costs.count == positions.count && shares > 0
                ? PriceTicks.rounded(Decimal(costs.reduce(0, +)) * 100_000_000 * 100 / Decimal(shares))
                : nil
            result.append(WatchedAsset(kind: .stock, assetID: instrument.id, name: instrument.symbol,
                priceTicks: instrument.pricePerShareTenThousandthPLN > 0
                    ? instrument.pricePerShareTenThousandthPLN : nil,
                averageTicks: average))
        }
        for asset in allCryptoAssets where asset.remainingUnits > 0 {
            let buys = asset.trades.filter { $0.kind == .buy }
            let bought = buys.reduce(0) { $0 + $1.quantityUnits }
            let spent = buys.reduce(0) { $0 + $1.amountCents }
            let average: Int? = bought > 0
                ? PriceTicks.rounded(Decimal(spent) * 100_000_000 * 100 / Decimal(bought)) : nil
            result.append(WatchedAsset(kind: .crypto, assetID: asset.id, name: asset.symbol,
                priceTicks: asset.pricePerUnitPLNUnits > 0
                    ? PriceTicks.rounded(Decimal(asset.pricePerUnitPLNUnits) / 10_000) : nil,
                averageTicks: average))
        }
        for (kind, portfolio, name) in [(PriceWatchKind.gold, gold, "Złoto (g)"),
                                        (PriceWatchKind.silver, silver, "Srebro (g)")] {
            guard let portfolio, portfolio.purchasedTenThousandthGrams > 0 else { continue }
            result.append(WatchedAsset(kind: kind, assetID: kind.rawValue, name: name,
                priceTicks: portfolio.pricePerOunceCents > 0 || portfolio.quotedPricePerGramCents != nil
                    ? PriceTicks.ticks(fromCents: portfolio.pricePerGramCents) : nil,
                averageTicks: portfolio.weightedPricePerGramCents.map(PriceTicks.ticks(fromCents:))))
        }
        return result
    }

    func watchedAsset(for watch: PriceWatch) -> WatchedAsset? {
        watchableAssets.first { $0.kind == watch.kind && $0.assetID == watch.assetID }
    }

    @discardableResult
    mutating func upsertPriceWatch(_ watch: PriceWatch) -> Bool {
        guard watch.hasCondition,
              watch.thresholdTicks.map({ $0 > 0 }) ?? true,
              watchableAssets.contains(where: { $0.kind == watch.kind && $0.assetID == watch.assetID }),
              !allPriceWatches.contains(where: {
                  $0.id != watch.id && $0.kind == watch.kind && $0.assetID == watch.assetID
              }) else { return false }
        var watches = allPriceWatches
        if let index = watches.firstIndex(where: { $0.id == watch.id }) {
            let stored = watches[index]
            var updated = watch
            if stored.kind == watch.kind && stored.assetID == watch.assetID {
                // Armed state and history belong to the stored watch, not to the editor's copy.
                updated.alerts = stored.alerts
                updated.averageAlertActive = stored.averageAlertActive
                updated.thresholdAlertActive = stored.thresholdAlertActive
            } else {
                updated.alerts = nil
                updated.averageAlertActive = nil
                updated.thresholdAlertActive = nil
            }
            // Changing a condition re-arms it, so the new setting can alert right away.
            if stored.alertBelowAverage != watch.alertBelowAverage { updated.averageAlertActive = false }
            if stored.thresholdTicks != watch.thresholdTicks { updated.thresholdAlertActive = false }
            watches[index] = updated
        } else {
            watches.append(watch)
        }
        priceWatches = watches
        return true
    }

    mutating func removePriceWatch(id: String) {
        priceWatches = allPriceWatches.filter { $0.id != id }
    }

    mutating func replacePriceWatch(_ watch: PriceWatch) {
        guard var watches = priceWatches, let index = watches.firstIndex(where: { $0.id == watch.id }) else { return }
        watches[index] = watch
        priceWatches = watches
    }
}
