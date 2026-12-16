import Foundation

enum InsurancePolicyType: String, Codable, CaseIterable, Identifiable {
    case life
    case investment
    case protection

    var id: String { rawValue }
    var title: String {
        switch self {
        case .life: return "Na życie"
        case .investment: return "Inwestycyjne"
        case .protection: return "Majątkowe i inne"
        }
    }
}

struct InsuranceBeneficiary: Identifiable, Codable, Equatable {
    var id: String
    var fullName: String
    var shareBasisPoints: Int
}

struct InsurancePolicy: Identifiable, Codable, Equatable {
    var id: String
    var insuredPerson: String
    var insurer: String
    var policyNumber: String
    var kind: String
    var deathBenefitCents: Int
    var beneficiaries: [InsuranceBeneficiary]
    var type: InsurancePolicyType? = nil
    var investment: InsuranceInvestment? = nil
    /// Amount of a single payment. Monthly for life policies; protection policies pay it
    /// every `premiumFrequency`. The name is kept for compatibility with saved budgets.
    var monthlyPremiumCents: Int? = nil
    var premiumStartMonth: String? = nil
    var premiumEndMonth: String? = nil
    var paidPremiumMonths: Set<String>? = nil
    var coverages: [InsuranceCoverage]? = nil
    var coverStartDate: String? = nil // yyyy-MM-dd, protection policies only
    var coverEndDate: String? = nil
    var premiumFrequency: PremiumFrequency? = nil

    var effectiveType: InsurancePolicyType {
        if let type { return type }
        if investment != nil { return .investment }
        let normalized = kind.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return normalized.contains("emerytur") || normalized.contains("oszczed") ||
            normalized.contains("inwest") ? .investment : .life
    }

    var displayedKind: String? {
        let value = kind.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              !InsurancePolicyType.allCases.contains(where: { $0.title.caseInsensitiveCompare(value) == .orderedSame })
        else { return nil }
        let normalized = value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if effectiveType == .life && (normalized.contains("emerytur") ||
                                      normalized.contains("oszczed") ||
                                      normalized.contains("inwest")) {
            return nil
        }
        return value
    }

    var isValid: Bool {
        !insuredPerson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !insurer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !policyNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        deathBenefitCents >= 0 &&
        Set(beneficiaries.map(\.id)).count == beneficiaries.count &&
        beneficiaries.allSatisfy {
            !$0.fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (1...10_000).contains($0.shareBasisPoints)
        } &&
        (beneficiaries.isEmpty || beneficiaries.reduce(0) { $0 + $1.shareBasisPoints } == 10_000) &&
        (investment?.isValid ?? true) &&
        hasValidProtectionTerms &&
        (monthlyPremiumCents.map { $0 >= 0 } ?? true) &&
        (premiumStartMonth.map(Self.isValidMonth) ?? true) &&
        (premiumEndMonth.map(Self.isValidMonth) ?? true) &&
        ((premiumStartMonth ?? "") <= (premiumEndMonth ?? "9999-12"))
    }

    static func isValidMonth(_ text: String) -> Bool {
        guard text.count == 7, text.dropFirst(4).first == "-",
              Int(text.prefix(4)) != nil, let month = Int(text.suffix(2)) else { return false }
        return (1...12).contains(month)
    }
}

extension BudgetDocument {
    var allInsurancePolicies: [InsurancePolicy] { insurancePolicies ?? [] }

    @discardableResult
    mutating func upsertInsurancePolicy(_ policy: InsurancePolicy) -> Bool {
        guard policy.isValid else { return false }
        if insurancePolicies == nil { insurancePolicies = [] }
        if let index = insurancePolicies?.firstIndex(where: { $0.id == policy.id }) {
            insurancePolicies?[index] = policy
        } else {
            insurancePolicies?.append(policy)
        }
        return true
    }

    @discardableResult
    mutating func removeInsurancePolicy(id: String) -> Bool {
        guard let index = insurancePolicies?.firstIndex(where: { $0.id == id }) else { return false }
        insurancePolicies?.remove(at: index)
        return true
    }
}

extension BudgetStore {
    func upsertInsurancePolicy(_ policy: InsurancePolicy) -> Bool {
        guard document.upsertInsurancePolicy(policy) else { return false }
        save()
        return errorMessage == nil
    }

    func removeInsurancePolicy(id: String) {
        guard document.removeInsurancePolicy(id: id) else { return }
        save()
    }
}
