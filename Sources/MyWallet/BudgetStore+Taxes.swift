import Foundation

extension BudgetStore {
    /// Changes the tax data of `contextID` (the active context by default) and saves.
    /// False when nothing changed, the result was invalid or the save did not go through.
    @discardableResult
    func changeTaxes(contextID: String? = nil, _ change: (inout BudgetDocument) -> Bool) -> Bool {
        guard canChangeContexts else { return false }
        let id = contextID ?? activeContextID
        guard changeContexts({ $0.updateTaxes(contextID: id, change) }) else { return false }
        save()
        return !hasPendingSave
    }

    func unmarkTaxPaymentPaid(entryID: String, in month: String) {
        if document.unmarkPlannedTaxPaymentPaid(entryID: entryID, in: month) {
            save()
        }
    }
}
