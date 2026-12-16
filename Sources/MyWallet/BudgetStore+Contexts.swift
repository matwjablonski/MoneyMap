import Foundation

extension BudgetStore {
    var contexts: [FinanceContext] { file.contexts }

    var activeContext: FinanceContext {
        file.context(id: activeContextID) ?? file.context(id: FinanceContext.personalID)
            ?? FinanceContext(id: FinanceContext.personalID, name: FinanceContextKind.personal.title,
                              kind: .personal, document: file.personal)
    }

    /// Contexts are switched and changed only when the data can be edited and nothing waits to be saved.
    var canChangeContexts: Bool { !isLoading && !isLoadBlocked && !hasPendingSave }

    /// Shows another context. Not a data change: nothing is saved, only the choice is remembered on this Mac.
    @discardableResult
    func switchContext(to id: String) -> Bool {
        guard canChangeContexts, file.context(id: id) != nil else { return false }
        activate(id)
        return true
    }

    /// Adds an empty context for the current month, saves it and makes it active.
    @discardableResult
    func addContext(name: String, kind: FinanceContextKind) -> String? {
        guard canChangeContexts else { return nil }
        let month = monthProvider()
        var added: String?
        guard changeContexts({ file in
            added = file.addContext(name: name, kind: kind, month: month)
            return added != nil
        }), let id = added else { return nil }
        save()
        // A failed save rolls the whole file back, so the new context may be gone again.
        guard file.context(id: id) != nil else { return nil }
        activate(id)
        return id
    }

    @discardableResult
    func renameContext(id: String, to name: String) -> Bool {
        guard canChangeContexts else { return false }
        guard changeContexts({ $0.renameContext(id: id, to: name) }) else { return false }
        save()
        return !hasPendingSave
    }

    /// Removes a context other than the personal one; removing the active one switches to personal.
    @discardableResult
    func removeContext(id: String) -> Bool {
        guard canChangeContexts, id != FinanceContext.personalID, file.context(id: id) != nil else { return false }
        if id == activeContextID { activate(FinanceContext.personalID) }
        guard changeContexts({ $0.removeContext(id: id) }) else { return false }
        save()
        return !hasPendingSave
    }

    private func activate(_ id: String) {
        applyActiveContext(id)
        goldPriceError = nil
        silverPriceError = nil
        cryptoPriceErrors = [:]
        stockPriceErrors = [:]
        stockPriceProgress = nil
        investmentIncomeRateErrors = [:]
        attemptedAutomaticGoldPrice = false
        attemptedAutomaticSilverPrice = false
        attemptedAutomaticCryptoIDs = []
    }
}
