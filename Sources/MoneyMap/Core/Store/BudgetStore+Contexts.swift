import Foundation

/// An id (of an asset, an instrument or an entry) inside one context; ids are unique only within a context.
struct ContextScopedID: Hashable {
    let contextID: String
    let id: String
}

extension BudgetStore {
    /// The document of any context, for work that must stay in the context it started in.
    func document(in contextID: String) -> BudgetDocument? {
        file[document: contextID]
    }

    /// Shows the refreshes in flight for the active context only.
    func syncQuoteRefreshState() {
        let id = activeContextID
        isRefreshingGoldPrice = goldRefreshContextIDs.contains(id)
        isRefreshingSilverPrice = silverRefreshContextIDs.contains(id)
        isRefreshingStockPrices = stockRefreshContextIDs.contains(id)
        isRefreshingCashQuotes = cashRefreshContextIDs.contains(id)
        refreshingCryptoIDs = Set(activeCryptoRequests.keys.filter { $0.contextID == id }.map(\.id))
        refreshingInvestmentIncomeRateIDs = Set(investmentIncomeRateRequests.filter { $0.contextID == id }.map(\.id))
    }

    var contexts: [FinanceContext] { file.contexts }
    var personalFamilyMembers: [FamilyMember] { file.personal.allFamilyMembers }

    var familyCompanyHoldings: [FamilyCompanyHolding] {
        FamilyCompanyHolding.fittingInAssetTotals(file.familyCompanyHoldings(contextID: activeContextID),
                                                  for: file.personal)
    }

    func hasCompanyShares(for memberID: String) -> Bool {
        activeContextID == FinanceContext.personalID && file.hasCompanyShares(for: memberID)
    }

    @discardableResult
    func removeFamilyMember(id: String) -> Bool {
        guard canChangeContexts, !hasCompanyShares(for: id), document.removeFamilyMember(id: id)
        else { return false }
        save()
        return !hasPendingSave
    }

    var activeContext: FinanceContext {
        file.context(id: activeContextID) ?? file.context(id: FinanceContext.personalID)
            ?? FinanceContext(id: FinanceContext.personalID, name: FinanceContextKind.personal.title,
                              kind: .personal, document: file.personal)
    }

    /// Contexts are switched and changed only when the data can be edited and nothing waits to be saved.
    var canChangeContexts: Bool { !isLoading && !isLoadBlocked && !hasPendingSave }

    /// Why contexts cannot be switched or changed right now; nil when they can.
    var contextChangeBlockedReason: String? {
        if isLoading { return "Trwa wczytywanie budżetu. Kontekst można zmienić po jego zakończeniu." }
        if isLoadBlocked {
            return "Budżet nie został wczytany. Kontekst można zmienić po ponownym wczytaniu danych."
        }
        if hasPendingSave {
            return "Ostatnia zmiana czeka na zapis. Kontekst można zmienić po jej zapisaniu."
        }
        return nil
    }

    /// Shows another context. Not a data change: nothing is saved, only the choice is remembered on this Mac.
    @discardableResult
    func switchContext(to id: String) -> Bool {
        guard canChangeContexts, file.context(id: id) != nil else { return false }
        activate(id)
        return true
    }

    /// Adds an empty context for the current month, saves it and makes it active.
    @discardableResult
    func addContext(name: String, kind: FinanceContextKind, companyShares: [OwnershipShare] = []) -> String? {
        guard canChangeContexts else { return nil }
        let month = monthProvider()
        var added: String?
        guard changeContexts({ file in
            added = file.addContext(name: name, kind: kind, month: month, companyShares: companyShares)
            return added != nil
        }), let id = added else { return nil }
        save()
        // A failed save rolls the whole file back, so the new context may be gone again.
        guard file.context(id: id) != nil else { return nil }
        activate(id)
        return id
    }

    func setCompanyShares(_ shares: [OwnershipShare], contextID: String) -> Bool {
        guard canChangeContexts, changeContexts({ $0.setCompanyShares(shares, contextID: contextID) })
        else { return false }
        save()
        return !hasPendingSave
    }

    func setCompanyOwnership(_ shares: [OwnershipShare], valuation: CompanyValuation?, contextID: String) -> Bool {
        guard canChangeContexts, changeContexts({ updated in
            guard updated.setCompanyShares(shares, contextID: contextID),
                  updated.setCompanyValuation(valuation, contextID: contextID) else { return false }
            if valuation != nil && !shares.isEmpty {
                let holdings = updated.familyCompanyHoldings(contextID: FinanceContext.personalID)
                if FamilyCompanyHolding.fittingInAssetTotals(holdings, for: updated.personal)
                    .contains(where: \.exceedsAssetTotalLimit) {
                    errorMessage = "Łączna wartość aktywów przekracza obsługiwany zakres. Sprawdź wpisaną kwotę."
                    return false
                }
            }
            return true
        }) else { return false }
        save()
        return !hasPendingSave
    }

    @discardableResult
    func renameContext(id: String, to name: String) -> Bool {
        guard canChangeContexts else { return false }
        guard changeContexts({ $0.renameContext(id: id, to: name) }) else { return false }
        save()
        return !hasPendingSave
    }

    /// Removes a context other than the personal one; once saved, removing the active one switches to personal.
    @discardableResult
    func removeContext(id: String) -> Bool {
        guard canChangeContexts, id != FinanceContext.personalID, file.context(id: id) != nil else { return false }
        let wasActive = id == activeContextID
        guard changeContexts({ $0.removeContext(id: id) }) else { return false }
        save()
        guard !hasPendingSave, file.context(id: id) == nil else {
            // The failed save rolled the whole file back; the user stays in the restored context.
            if wasActive { applyActiveContext(id) }
            return false
        }
        // Removing the file's active context already fell back to personal; finish the switch.
        if wasActive { activate(FinanceContext.personalID) }
        return true
    }

    private func activate(_ id: String) {
        applyActiveContext(id)
        resetContextTransientState()
    }

    /// Clears what belonged to the previously shown context; also used when a rollback or reload
    /// falls back to the personal context.
    func resetContextTransientState() {
        goldPriceError = nil
        silverPriceError = nil
        cashQuoteError = nil
        cryptoPriceErrors = [:]
        stockPriceErrors = [:]
        stockPriceProgress = nil
        investmentIncomeRateErrors = [:]
        attemptedAutomaticGoldPrice = false
        attemptedAutomaticSilverPrice = false
        attemptedAutomaticCryptoIDs = []
        syncQuoteRefreshState()
    }
}
