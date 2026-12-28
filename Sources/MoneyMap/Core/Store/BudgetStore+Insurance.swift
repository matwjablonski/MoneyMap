import Foundation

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

    func setAcceptedRisk(area: ProtectionArea, assetID: String?, note: String?) {
        if document.setAcceptedRisk(area: area, assetID: assetID, note: note) { save() }
    }
}
