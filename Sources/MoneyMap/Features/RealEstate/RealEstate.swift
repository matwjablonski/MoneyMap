import Foundation

enum PropertyPeriod {
    static func isValid(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard let year = Int(parts[0]), parts[0].count == 4, (1900...9999).contains(year) else { return false }
        if parts.count == 1 { return true }
        guard parts.count == 3, parts[1].count == 2, parts[2].count == 2,
              let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return false }
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return components.year == year && components.month == month && components.day == day
    }

    static func sortKey(_ value: String) -> String {
        value.count == 4 ? "\(value)-12-31" : value
    }

    static func isCurrent(_ value: String, on date: Date) -> Bool {
        guard isValid(value) else { return false }
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return false }
        let today = String(format: "%04d-%02d-%02d", year, month, day)
        return value.count == 4 ? value <= String(format: "%04d", year) : value <= today
    }
}

struct PropertyValuation: Identifiable, Codable, Equatable {
    var id: String
    var period: String // YYYY or YYYY-MM-DD. A year-only valuation is sorted at year end.
    var amountCents: Int
}

struct RealEstateProperty: Identifiable, Codable, Equatable {
    var id: String
    var address: String
    var areaHundredthsSquareMeters: Int
    var purchasePriceCents: Int
    var purchaseDate: String? = nil
    var valuations: [PropertyValuation]

    var isValid: Bool {
        !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        areaHundredthsSquareMeters > 0 && purchasePriceCents >= 0 &&
        (purchaseDate == nil || PropertyPeriod.isValid(purchaseDate!)) &&
        Set(valuations.map(\.id)).count == valuations.count &&
        Set(valuations.map(\.period)).count == valuations.count &&
        valuations.allSatisfy { PropertyPeriod.isValid($0.period) && $0.amountCents > 0 }
    }

    var purchasePricePerSquareMeterCents: Int {
        Self.pricePerSquareMeterCents(amountCents: purchasePriceCents,
                                      areaHundredthsSquareMeters: areaHundredthsSquareMeters)
    }

    func latestValuation(on date: Date = Date()) -> PropertyValuation? {
        valuations.filter { PropertyPeriod.isCurrent($0.period, on: date) }
            .max { PropertyPeriod.sortKey($0.period) < PropertyPeriod.sortKey($1.period) }
    }

    func pricePerSquareMeterCents(for valuation: PropertyValuation) -> Int {
        Self.pricePerSquareMeterCents(amountCents: valuation.amountCents,
                                      areaHundredthsSquareMeters: areaHundredthsSquareMeters)
    }

    private static func pricePerSquareMeterCents(amountCents: Int, areaHundredthsSquareMeters: Int) -> Int {
        guard areaHundredthsSquareMeters > 0 else { return 0 }
        var amount = Decimal(amountCents) * 100 / Decimal(areaHundredthsSquareMeters)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &amount, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

extension BudgetDocument {
    var allRealEstateProperties: [RealEstateProperty] { realEstateProperties ?? [] }

    @discardableResult
    mutating func upsertRealEstateProperty(_ property: RealEstateProperty) -> Bool {
        guard property.isValid else { return false }
        if realEstateProperties == nil { realEstateProperties = [] }
        if let index = realEstateProperties?.firstIndex(where: { $0.id == property.id }) {
            realEstateProperties?[index] = property
        } else {
            realEstateProperties?.append(property)
        }
        return true
    }

    @discardableResult
    mutating func removeRealEstateProperty(id: String) -> Bool {
        guard let index = realEstateProperties?.firstIndex(where: { $0.id == id }) else { return false }
        realEstateProperties?.remove(at: index)
        return true
    }

    @discardableResult
    mutating func upsertPropertyValuation(_ valuation: PropertyValuation, propertyID: String) -> Bool {
        guard PropertyPeriod.isValid(valuation.period), valuation.amountCents > 0,
              let propertyIndex = realEstateProperties?.firstIndex(where: { $0.id == propertyID }),
              !(realEstateProperties?[propertyIndex].valuations.contains(where: {
                  $0.id != valuation.id && $0.period == valuation.period
              }) ?? false) else { return false }
        if let index = realEstateProperties?[propertyIndex].valuations.firstIndex(where: { $0.id == valuation.id }) {
            realEstateProperties?[propertyIndex].valuations[index] = valuation
        } else {
            realEstateProperties?[propertyIndex].valuations.append(valuation)
        }
        return true
    }

    @discardableResult
    mutating func removePropertyValuation(id: String, propertyID: String) -> Bool {
        guard let propertyIndex = realEstateProperties?.firstIndex(where: { $0.id == propertyID }),
              let index = realEstateProperties?[propertyIndex].valuations.firstIndex(where: { $0.id == id })
        else { return false }
        realEstateProperties?[propertyIndex].valuations.remove(at: index)
        return true
    }
}
