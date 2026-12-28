import Foundation

extension BudgetStore {
    /// Changes the cash reports of `contextID` (the active context by default) and saves.
    /// False when nothing changed, the context is not a limited company, the result was invalid
    /// or the save did not go through.
    @discardableResult
    func changeCashReports(contextID: String? = nil, _ change: (inout BudgetDocument) -> Bool) -> Bool {
        guard canChangeContexts else { return false }
        let id = contextID ?? activeContextID
        guard changeContexts({ $0.updateCashReports(contextID: id, change) }) else { return false }
        save()
        return !hasPendingSave
    }

    @discardableResult
    func setCompanyDetails(_ details: CompanyDetails, contextID: String) -> Bool {
        guard canChangeContexts, changeContexts({ $0.setCompanyDetails(details, contextID: contextID) }) else { return false }
        save()
        return !hasPendingSave
    }
}
