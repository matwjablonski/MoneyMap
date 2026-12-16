import Foundation

enum PremiumFrequency: String, Codable, CaseIterable, Identifiable {
    case monthly, quarterly, semiannual, annual

    var id: String { rawValue }
    var intervalMonths: Int {
        switch self {
        case .monthly: return 1
        case .quarterly: return 3
        case .semiannual: return 6
        case .annual: return 12
        }
    }
    var title: String {
        switch self {
        case .monthly: return "Co miesiąc"
        case .quarterly: return "Co kwartał"
        case .semiannual: return "Co pół roku"
        case .annual: return "Co rok"
        }
    }
}

enum ProtectionArea: String, Codable, CaseIterable, Identifiable {
    case realEstate, vehicles, lifeHealth, incomeLoss, civilLiability, legal

    var id: String { rawValue }
    var title: String {
        switch self {
        case .realEstate: return "Nieruchomości"
        case .vehicles: return "Pojazdy"
        case .lifeHealth: return "Życie i zdrowie"
        case .incomeLoss: return "Utrata dochodu"
        case .civilLiability: return "Odpowiedzialność cywilna"
        case .legal: return "Ochrona prawna"
        }
    }
    var symbol: String {
        switch self {
        case .realEstate: return "house"
        case .vehicles: return "car"
        case .lifeHealth: return "heart"
        case .incomeLoss: return "briefcase"
        case .civilLiability: return "shield"
        case .legal: return "scale.3d"
        }
    }
}

enum VehicleCoverageKind: String, Codable, CaseIterable, Identifiable {
    case liability, casco, other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .liability: return "OC"
        case .casco: return "AC"
        case .other: return "Inne"
        }
    }
}

struct InsuranceCoverage: Identifiable, Codable, Equatable {
    var id: String
    var area: ProtectionArea
    var name: String
    var sumCents: Int? = nil
    /// A real estate property or a car from movable assets, depending on `area`.
    var assetID: String? = nil
    var vehicleKind: VehicleCoverageKind? = nil

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (sumCents.map { $0 >= 0 } ?? true)
    }
}

/// A risk the user consciously carries without a policy. `assetID == nil` means the whole area.
struct AcceptedRisk: Codable, Equatable {
    var area: ProtectionArea
    var assetID: String? = nil
    var note: String
}

enum ProtectionDay {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    static func date(_ text: String) -> Date? {
        guard text.count == 10, PropertyPeriod.isValid(text) else { return nil }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func text(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func today(_ now: Date = Date()) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
}

extension InsurancePolicy {
    func providesProtection(on day: String) -> Bool {
        switch effectiveType {
        case .life:
            return true
        case .investment:
            guard let investment else { return true }
            return investment.startDate <= day && day <= investment.endDate
        case .protection:
            guard let coverStartDate, let coverEndDate else { return false }
            return coverStartDate <= day && day <= coverEndDate
        }
    }

    /// Number of payments for this term. It depends only on the term's length, so paying in
    /// advance or with a delay moves the payments without adding or dropping any.
    var protectionPaymentCount: Int? {
        let calendar = ProtectionDay.calendar
        guard let coverStartDate, let start = ProtectionDay.date(coverStartDate),
              let coverEndDate, let end = ProtectionDay.date(coverEndDate), start <= end,
              let following = calendar.date(byAdding: .day, value: 1, to: end) else { return nil }
        let length = calendar.dateComponents([.month, .day], from: start, to: following)
        // Nearest whole month: 15 March to 15 March next year is still a one-year term.
        let months = (length.month ?? 0) + ((length.day ?? 0) >= 15 ? 1 : 0)
        let interval = (premiumFrequency ?? .monthly).intervalMonths
        return max(1, (months + interval - 1) / interval)
    }

    var hasValidProtectionTerms: Bool {
        guard effectiveType == .protection else { return true }
        guard let coverStartDate, let coverEndDate,
              ProtectionDay.date(coverStartDate) != nil, ProtectionDay.date(coverEndDate) != nil,
              coverStartDate <= coverEndDate,
              let coverages, !coverages.isEmpty, coverages.allSatisfy(\.isValid),
              Set(coverages.map(\.id)).count == coverages.count else { return false }
        return (monthlyPremiumCents ?? 0) == 0 || premiumStartMonth != nil
    }

    /// The next term of the same policy. The current one stays untouched, so the premiums
    /// it already put into past months keep their amounts.
    func renewed(id newID: String) -> InsurancePolicy? {
        let calendar = ProtectionDay.calendar
        guard effectiveType == .protection,
              let coverStartDate, let start = ProtectionDay.date(coverStartDate),
              let coverEndDate, let end = ProtectionDay.date(coverEndDate),
              let newStart = calendar.date(byAdding: .day, value: 1, to: end),
              let length = Optional(calendar.dateComponents([.month, .day], from: start, to: newStart)),
              let days = calendar.dateComponents([.day], from: start, to: end).day else { return nil }
        let months = length.month ?? 0
        let wholeMonths = months > 0 && calendar.date(byAdding: .month, value: months, to: start) == newStart
        // A term one day over whole months (15 March to 15 March) keeps its months too.
        let oneDayOver = months > 0 && calendar.date(byAdding: .month, value: months, to: start) == end
        let newEnd = wholeMonths || oneDayOver
            ? calendar.date(byAdding: DateComponents(month: months, day: wholeMonths ? -1 : 0), to: newStart)
            : calendar.date(byAdding: .day, value: days, to: newStart)
        guard let newEnd else { return nil }
        var result = self
        result.id = newID
        result.coverStartDate = ProtectionDay.text(newStart)
        result.coverEndDate = ProtectionDay.text(newEnd)
        if let premiumStartMonth, let payment = ProtectionDay.date("\(premiumStartMonth)-01") {
            let from = calendar.dateComponents([.year, .month], from: start)
            let to = calendar.dateComponents([.year, .month], from: newStart)
            let shift = (to.year! - from.year!) * 12 + to.month! - from.month!
            if let moved = calendar.date(byAdding: .month, value: shift, to: payment) {
                result.premiumStartMonth = String(ProtectionDay.text(moved).prefix(7))
            }
        }
        result.premiumEndMonth = nil
        result.paidPremiumMonths = nil
        result.coverages = coverages?.map {
            var copy = $0
            copy.id = UUID().uuidString
            return copy
        }
        return result
    }
}

enum ProtectionStatus: Equatable {
    case active, partial, accepted, none

    var title: String {
        switch self {
        case .active: return "Aktywna"
        case .partial: return "Częściowa"
        case .accepted: return "Ryzyko akceptowane"
        case .none: return "Brak"
        }
    }
}

struct ProtectionAssetRow: Identifiable, Equatable {
    var id: String
    var name: String
    var isInsured: Bool
    var acceptedNote: String?
}

struct ProtectionAreaRow: Identifiable, Equatable {
    var area: ProtectionArea
    var status: ProtectionStatus
    var amountCents: Int?
    var amountIsCasco: Bool
    var subtitle: String
    var assets: [ProtectionAssetRow]
    /// Note of the acceptance of the whole area; nil when the area is not accepted.
    var acceptedNote: String?

    var id: String { area.rawValue }
}

enum ProtectionMap {
    static func rows(in document: BudgetDocument, on day: String) -> [ProtectionAreaRow] {
        let active = document.allInsurancePolicies.filter { $0.providesProtection(on: day) }
        return ProtectionArea.allCases.map { row(for: $0, policies: active, in: document) }
    }

    private static func assets(in area: ProtectionArea, of document: BudgetDocument) -> [(id: String, name: String)] {
        switch area {
        case .realEstate:
            return document.allRealEstateProperties.map { ($0.id, $0.address) }
        case .vehicles:
            return document.allMovableAssets.filter { $0.category == .car }.map { ($0.id, $0.name) }
        default:
            return []
        }
    }

    private static func row(for area: ProtectionArea, policies: [InsurancePolicy],
                            in document: BudgetDocument) -> ProtectionAreaRow {
        var coverages: [InsuranceCoverage] = []
        var policyIDs: Set<String> = []
        var amounts: [Int] = []
        for policy in policies {
            if policy.effectiveType == .protection {
                let matching = (policy.coverages ?? []).filter { $0.area == area }
                guard !matching.isEmpty else { continue }
                coverages += matching
                policyIDs.insert(policy.id)
                amounts += matching
                    .filter { area != .vehicles || $0.vehicleKind == .casco }
                    .compactMap(\.sumCents)
            } else if area == .lifeHealth {
                policyIDs.insert(policy.id)
                if policy.deathBenefitCents > 0 { amounts.append(policy.deathBenefitCents) }
            }
        }

        let risks = document.acceptedRisks?.filter { $0.area == area } ?? []
        let areaNote = risks.first { $0.assetID == nil }?.note
        let insuredIDs = Set(coverages.compactMap(\.assetID))
        let assetRows = assets(in: area, of: document).map { asset in
            ProtectionAssetRow(id: asset.id, name: asset.name, isInsured: insuredIDs.contains(asset.id),
                               acceptedNote: risks.first { $0.assetID == asset.id }?.note)
        }
        let uninsured = assetRows.filter { !$0.isInsured }
        let unresolved = areaNote == nil ? uninsured.filter { $0.acceptedNote == nil } : []
        let acceptedNames = uninsured.filter { areaNote != nil || $0.acceptedNote != nil }.map(\.name)

        let status: ProtectionStatus
        let subtitle: String
        if !policyIDs.isEmpty {
            status = unresolved.isEmpty ? .active : .partial
            if !unresolved.isEmpty {
                subtitle = "Bez polisy: \(unresolved.map(\.name).joined(separator: ", "))"
            } else {
                let base = summary(of: coverages, policyCount: policyIDs.count, in: area)
                subtitle = acceptedNames.isEmpty ? base
                    : "\(base) · ryzyko akceptowane: \(acceptedNames.joined(separator: ", "))"
            }
        } else if areaNote != nil || (!assetRows.isEmpty && unresolved.isEmpty) {
            status = .accepted
            let note = areaNote ?? assetRows.compactMap(\.acceptedNote).first { !$0.isEmpty } ?? ""
            subtitle = note.isEmpty ? "Bez polisy, świadomie" : note
        } else {
            status = .none
            subtitle = "Brak przypisanej polisy"
        }

        return ProtectionAreaRow(area: area, status: status,
                                 amountCents: amounts.isEmpty ? nil : amounts.reduce(0, +),
                                 amountIsCasco: area == .vehicles && !amounts.isEmpty,
                                 subtitle: subtitle, assets: assetRows, acceptedNote: areaNote)
    }

    private static func summary(of coverages: [InsuranceCoverage], policyCount: Int,
                                in area: ProtectionArea) -> String {
        var names: [String] = []
        for coverage in coverages where !names.contains(coverage.name) { names.append(coverage.name) }
        if area == .vehicles, (1...3).contains(names.count) { return names.joined(separator: " + ") }
        if policyCount == 1, names.count == 1 { return names[0] }
        return policyCountLabel(policyCount)
    }

    static func policyCountLabel(_ count: Int) -> String {
        if count == 1 { return "1 aktywna polisa" }
        let few = (2...4).contains(count % 10) && !(12...14).contains(count % 100)
        return "\(count) \(few ? "aktywne polisy" : "aktywnych polis")"
    }
}

extension BudgetDocument {
    /// Stores or, with a nil note, withdraws the acceptance of a risk.
    @discardableResult
    mutating func setAcceptedRisk(area: ProtectionArea, assetID: String?, note: String?) -> Bool {
        var risks = acceptedRisks ?? []
        let before = risks
        risks.removeAll { $0.area == area && $0.assetID == assetID }
        if let note {
            risks.append(AcceptedRisk(area: area, assetID: assetID,
                                      note: note.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        guard risks != before else { return false }
        acceptedRisks = risks.isEmpty ? nil : risks
        return true
    }
}

extension BudgetStore {
    func setAcceptedRisk(area: ProtectionArea, assetID: String?, note: String?) {
        if document.setAcceptedRisk(area: area, assetID: assetID, note: note) { save() }
    }
}
