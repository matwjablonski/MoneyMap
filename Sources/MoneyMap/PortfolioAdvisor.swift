import Foundation

enum AdviceVerdict: Int, Comparable {
    case buy, hold, underweight

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    var title: String {
        switch self {
        case .buy: return "Warto dokupić"
        case .hold: return "Wstrzymaj"
        case .underweight: return "Niedoważone"
        }
    }
}

enum PortfolioPercent {
    static func format(_ basisPoints: Int) -> String {
        String(format: "%.1f", Double(basisPoints) / 100).replacingOccurrences(of: ".", with: ",") + "%"
    }
}

/// One row of a target dimension: where the portfolio is versus where it should be.
struct AllocationRow: Identifiable, Equatable {
    let dimension: PortfolioTargetDimension
    let rawID: String
    let label: String
    let valueCents: Int
    let baseCents: Int
    let targetBasisPoints: Int?

    var id: String { "\(dimension.rawValue):\(rawID)" }
    var actualBasisPoints: Int {
        guard baseCents > 0, valueCents > 0 else { return 0 }
        return Int((Double(valueCents) * 10_000 / Double(baseCents)).rounded())
    }
    /// Positive when under target.
    var deviationBasisPoints: Int? { targetBasisPoints.map { $0 - actualBasisPoints } }
    var missingCents: Int {
        guard let target = targetBasisPoints else { return 0 }
        return max(0, Int((Double(baseCents) * Double(target) / 10_000).rounded()) - valueCents)
    }
}

struct PriceSignal: Equatable {
    let priceTicks: Int
    let averageTicks: Int?
    let thresholdTicks: Int?

    var belowAverage: Bool { averageTicks.map { priceTicks < $0 } ?? false }
    var belowThreshold: Bool { thresholdTicks.map { $0 > 0 && priceTicks < $0 } ?? false }
    var isLow: Bool { belowAverage || belowThreshold }
    var discountBasisPoints: Int? {
        guard belowAverage, let average = averageTicks, average > 0 else { return nil }
        return Int((Double(average - priceTicks) * 10_000 / Double(average)).rounded())
    }
}

struct PortfolioSuggestion: Identifiable, Equatable {
    let id: String
    let name: String
    let kind: PriceWatchKind
    let verdict: AdviceVerdict
    let reasons: [String]
    let accountNotes: [String]
    let score: Int
    var dividendNote: String? = nil
    var allocation: AllocationMark? = nil
}

struct PortfolioAdvice {
    var suggestions: [PortfolioSuggestion] = []
    var rows: [PortfolioTargetDimension: [AllocationRow]] = [:]
    var hasTargets = false
    var watchedCount = 0
    var notes: [String] = []
}

enum PortfolioAdvisor {
    /// Differences below this many basis points count as "on target".
    static let toleranceBasisPoints = 100

    static func countryLabel(_ code: String) -> String {
        code == StockAllocationSnapshot.missingClassification
            ? "Nieuzupełniony kraj" : (Locale(identifier: "pl_PL").localizedString(forRegionCode: code) ?? code)
    }

    static func sectorLabel(_ id: String) -> String {
        StockSector(rawValue: id)?.title ?? "Nieuzupełniona branża"
    }

    static func advice(for document: BudgetDocument, asOf: Date = Date()) -> PortfolioAdvice {
        var advice = PortfolioAdvice()
        let classTargets = Dictionary(document.portfolioTargets(.assetClass).map { ($0.id, $0.basisPoints) }, uniquingKeysWith: { first, _ in first })
        let sectorTargets = Dictionary(document.portfolioTargets(.sector).map { ($0.id, $0.basisPoints) }, uniquingKeysWith: { first, _ in first })
        let countryTargets = Dictionary(document.portfolioTargets(.country).map { ($0.id, $0.basisPoints) }, uniquingKeysWith: { first, _ in first })
        advice.hasTargets = !(classTargets.isEmpty && sectorTargets.isEmpty && countryTargets.isEmpty)

        // Asset classes: base = value of the classes that have a target.
        var classValues: [String: Int] = [:]
        for asset in OverviewFinanceSnapshot(document: document, asOf: asOf).assets {
            guard let assetClass = PortfolioAssetClass(overviewAssetID: asset.id) else { continue }
            classValues[assetClass.rawValue, default: 0] += asset.valueCents
        }
        let classBase = classTargets.keys.reduce(0) { $0 + (classValues[$1] ?? 0) }
        var classRows = PortfolioAssetClass.allCases.compactMap { item -> AllocationRow? in
            let value = classValues[item.rawValue] ?? 0
            guard value > 0 || classTargets[item.rawValue] != nil else { return nil }
            return AllocationRow(dimension: .assetClass, rawID: item.rawValue, label: item.title, valueCents: value,
                                 baseCents: classBase,
                                 targetBasisPoints: classTargets[item.rawValue])
        }
        classRows.sort { ($0.targetBasisPoints != nil ? 0 : 1, -$0.valueCents) < ($1.targetBasisPoints != nil ? 0 : 1, -$1.valueCents) }
        advice.rows[.assetClass] = classRows

        // Sectors and countries: all stock accounts together.
        let instruments = Dictionary(document.allStockInstruments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var sectorValues: [String: Int] = [:]
        var countryValues: [String: Int] = [:]
        var stockBase = 0
        var unclassified: Set<String> = []
        for position in document.allStockPositions where position.remainingShares > 0
            && position.pricePerShareTenThousandthPLN > 0 && position.valueCents > 0 {
            let instrument = position.instrumentID.flatMap { instruments[$0] }
            let sector = instrument?.sector?.rawValue ?? StockAllocationSnapshot.missingClassification
            let country = instrument?.countryCode?.uppercased() ?? StockAllocationSnapshot.missingClassification
            if instrument?.sector == nil || instrument?.countryCode == nil { unclassified.insert(position.symbol) }
            sectorValues[sector, default: 0] += position.valueCents
            countryValues[country, default: 0] += position.valueCents
            stockBase += position.valueCents
        }
        func rows(_ dimension: PortfolioTargetDimension, values: [String: Int], targets: [String: Int],
                  label: (String) -> String) -> [AllocationRow] {
            Set(values.keys).union(targets.keys).map {
                AllocationRow(dimension: dimension, rawID: $0, label: label($0), valueCents: values[$0] ?? 0,
                              baseCents: stockBase, targetBasisPoints: targets[$0])
            }.sorted { $0.valueCents == $1.valueCents ? $0.label < $1.label : $0.valueCents > $1.valueCents }
        }
        let sectorRows = rows(.sector, values: sectorValues, targets: sectorTargets, label: sectorLabel)
        let countryRows = rows(.country, values: countryValues, targets: countryTargets, label: countryLabel)
        advice.rows[.sector] = sectorRows
        advice.rows[.country] = countryRows
        if !unclassified.isEmpty && !(sectorTargets.isEmpty && countryTargets.isEmpty) {
            advice.notes.append("Bez branży lub kraju: \(unclassified.sorted().joined(separator: ", ")). Uzupełnij klasyfikację w Inwestycjach, aby cele były liczone dokładniej.")
        }

        // Candidates: every held asset that can be priced.
        let watches = document.allPriceWatches
        let marks = document.stockAllocationMarks()
        // Only assets on the watchlist are candidates; the rest of the portfolio only feeds the totals.
        advice.watchedCount = watches.filter { watch in
            document.watchableAssets.contains { $0.kind == watch.kind && $0.assetID == watch.assetID }
        }.count
        for asset in document.watchableAssets {
            guard watches.contains(where: { $0.kind == asset.kind && $0.assetID == asset.assetID }) else { continue }
            let assetClass: PortfolioAssetClass = {
                switch asset.kind {
                case .stock: return .stocks
                case .crypto: return .crypto
                case .gold: return .gold
                case .silver: return .silver
                }
            }()
            var relevant: [AllocationRow] = []
            if classTargets[assetClass.rawValue] != nil, (classValues[assetClass.rawValue] ?? 0) > 0,
               let row = classRows.first(where: { $0.rawID == assetClass.rawValue }) { relevant.append(row) }
            var instrument: StockInstrument?
            if asset.kind == .stock {
                instrument = instruments[asset.assetID]
                if let sector = instrument?.sector?.rawValue, sectorTargets[sector] != nil,
                   let row = sectorRows.first(where: { $0.rawID == sector }) { relevant.append(row) }
                if let country = instrument?.countryCode?.uppercased(), countryTargets[country] != nil,
                   let row = countryRows.first(where: { $0.rawID == country }) { relevant.append(row) }
            }
            let threshold = watches.first { $0.kind == asset.kind && $0.assetID == asset.assetID }?.thresholdTicks
            let signal = asset.priceTicks.map { PriceSignal(priceTicks: $0, averageTicks: asset.averageTicks,
                                                            thresholdTicks: threshold) }
            let under = relevant.filter { ($0.deviationBasisPoints ?? 0) >= toleranceBasisPoints }
            let over = relevant.filter { ($0.deviationBasisPoints ?? 0) <= -toleranceBasisPoints }
            var verdict: AdviceVerdict
            if signal?.isLow == true {
                if !over.isEmpty { verdict = .hold }
                else if !under.isEmpty { verdict = .buy }
                else { continue }
            } else if !under.isEmpty && over.isEmpty {
                verdict = .underweight
            } else { continue }
            // Targets and price may invite to buy a company the policy already holds enough of.
            let allocation = asset.kind == .stock ? marks[asset.assetID] : nil
            let limited = allocation.map { $0.level >= .limit } ?? false
            if limited { verdict = .hold }

            var reasons: [String] = []
            if let signal, signal.isLow {
                if let discount = signal.discountBasisPoints, let average = signal.averageTicks {
                    reasons.append("Cena \(PortfolioPercent.format(discount)) poniżej średniej zakupu (\(PriceTicks.format(signal.priceTicks)) wobec \(PriceTicks.format(average)))")
                }
                if signal.belowThreshold, let limit = signal.thresholdTicks {
                    reasons.append("Cena poniżej własnego progu \(PriceTicks.format(limit))")
                }
            }
            for row in relevant {
                guard let target = row.targetBasisPoints, let deviation = row.deviationBasisPoints else { continue }
                if deviation >= toleranceBasisPoints {
                    reasons.append("\(row.label): \(PortfolioPercent.format(row.actualBasisPoints)) przy celu \(PortfolioPercent.format(target)) (brakuje ok. \(Money.format(row.missingCents)))")
                } else if deviation <= -toleranceBasisPoints {
                    reasons.append("\(row.label): \(PortfolioPercent.format(row.actualBasisPoints)) przy celu \(PortfolioPercent.format(target)) (powyżej celu)")
                }
            }

            if limited, let allocation {
                reasons.append("Udział w akcjach \(allocation.shareText): \(allocation.level.title) (polityka alokacji)")
            }

            var accountNotes: [String] = []
            if asset.kind == .stock, let instrument {
                for account in StockAccount.allCases where document.allStockPositions.contains(where: {
                    $0.instrumentID == instrument.id && $0.account == account && $0.remainingShares > 0 }) {
                    let snapshot = StockAllocationSnapshot(document: document, account: account)
                    for (dimension, id, slices) in [
                        (StockAllocationDimension.sector, instrument.sector?.rawValue, snapshot.sectorSlices),
                        (StockAllocationDimension.country, instrument.countryCode, snapshot.countrySlices)] {
                        guard let id, let target = document.stockTargets(account: account, dimension: dimension)
                            .first(where: { $0.id == id }) else { continue }
                        let actual = StockTargetStatus.actualTenthsPercent(
                            valueCents: slices.first { $0.id == id }?.valueCents ?? 0, totalCents: snapshot.totalValueCents)
                        let label = dimension == .sector ? sectorLabel(id) : countryLabel(id)
                        accountNotes.append("Na \(account.title): \(label) \(PortfolioPercent.format(actual * 10)) przy celu \(PortfolioPercent.format(target.basisPoints))")
                    }
                }
            }
            let score = under.reduce(0) { $0 + ($1.deviationBasisPoints ?? 0) } + (signal?.discountBasisPoints ?? 0)
            var dividendNote: String?
            if asset.kind == .stock, let instrument {
                let held = document.allStockPositions.filter {
                    $0.instrumentID == instrument.id && $0.remainingShares > 0 && $0.pricePerShareTenThousandthPLN > 0
                }.reduce(0) { $0 + $1.valueCents }
                dividendNote = DividendFormat.detail(DividendAnalyzer.summary(for: instrument, asOf: asOf),
                                                     instrument: instrument, heldValueCents: held)
            }
            advice.suggestions.append(PortfolioSuggestion(id: "\(asset.id)", name: asset.name, kind: asset.kind,
                verdict: verdict, reasons: reasons, accountNotes: accountNotes, score: score,
                dividendNote: dividendNote, allocation: allocation))
        }
        advice.suggestions.sort {
            $0.verdict != $1.verdict ? $0.verdict < $1.verdict
                : ($0.score != $1.score ? $0.score > $1.score : $0.name < $1.name)
        }
        return advice
    }
}
