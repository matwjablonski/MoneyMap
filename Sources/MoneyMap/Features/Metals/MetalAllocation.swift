import Foundation

enum MetalAllocationMode: String, CaseIterable, Identifiable {
    case percent = "%"
    case grams = "g"
    case ounces = "oz"

    var id: String { rawValue }
}

enum MetalAllocationCalculator {
    static func amounts(for portfolio: MetalPortfolio, inputs: [String: String],
                        mode: MetalAllocationMode) -> [String: Int]? {
        var remaining = portfolio.purchasedTenThousandthGrams
        var result: [String: Int] = [:]
        var percentSum = Decimal(0)
        var lastPositiveID: String?
        for holding in portfolio.holdings {
            let text = inputs[holding.id] ?? ""
            let amount: Int
            switch mode {
            case .percent:
                guard let percent = parseDecimal(text.isEmpty ? "0" : text),
                      percent <= 100 - percentSum else { return nil }
                percentSum += percent
                if percent > 0 { lastPositiveID = holding.id }
                amount = MetalUnits.rounded(Decimal(portfolio.purchasedTenThousandthGrams)
                                            * percent / 100, mode: .down) ?? -1
            case .grams:
                guard let units = GoldQuantity.parse(text.isEmpty ? "0" : text) else { return nil }
                amount = units
            case .ounces:
                guard let ounces = parseDecimal(text.isEmpty ? "0" : text) else { return nil }
                amount = MetalUnits.rounded(ounces * MetalUnits.gramsPerOunce * 10_000) ?? -1
            }
            guard amount >= 0, amount <= remaining else { return nil }
            result[holding.id] = amount
            remaining -= amount
        }
        if mode == .percent, percentSum == 100, let lastPositiveID {
            result[lastPositiveID, default: 0] += remaining
        }
        return result
    }

    static func initialInputs(for portfolio: MetalPortfolio,
                              mode: MetalAllocationMode) -> [String: String] {
        var result: [String: String] = [:]
        var remainingPercent = Decimal(100)
        for (index, holding) in portfolio.holdings.enumerated() {
            let units: Int
            switch mode {
            case .percent:
                let calculated = portfolio.purchasedTenThousandthGrams == 0 ? Decimal(0) :
                    Decimal(holding.quantityTenThousandthGrams) * 100
                    / Decimal(portfolio.purchasedTenThousandthGrams)
                let rounded = roundedDecimal(calculated, scale: 10, mode: .up)
                let percent = index == portfolio.holdings.count - 1 && portfolio.unallocatedTenThousandthGrams == 0
                    ? remainingPercent : min(rounded, remainingPercent)
                remainingPercent -= percent
                result[holding.id] = decimalString(percent)
                continue
            case .grams:
                units = holding.quantityTenThousandthGrams
            case .ounces:
                let ounces = Decimal(holding.quantityTenThousandthGrams)
                    / (10_000 * MetalUnits.gramsPerOunce)
                result[holding.id] = decimalString(roundedDecimal(ounces, scale: 8, mode: .plain))
                continue
            }
            result[holding.id] = GoldQuantity.format(units)
        }
        return result
    }

    private static func roundedDecimal(_ value: Decimal, scale: Int,
                                       mode: NSDecimalNumber.RoundingMode) -> Decimal {
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, scale, mode)
        return rounded
    }

    private static func decimalString(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue.replacingOccurrences(of: ".", with: ",")
    }

    private static func parseDecimal(_ text: String) -> Decimal? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty,
              normalized.filter({ $0 == "." }).count <= 1,
              normalized.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              let value = Decimal(string: normalized), value >= 0 else { return nil }
        return value
    }
}
