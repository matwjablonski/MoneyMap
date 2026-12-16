import Foundation

extension BudgetStore {
    func markPaid(entryID: String, in month: String) {
        if document.markPaid(entryID: entryID, in: month) {
            save()
        }
    }

    func unmarkInsurancePremiumPaid(entryID: String, in month: String) {
        if document.unmarkPlannedInsurancePremiumPaid(entryID: entryID, in: month) {
            save()
        }
    }

    func removeEntry(id: String, from month: String) {
        if document.removeEntry(id: id, from: month) {
            save()
        }
    }

    func upsertIncomeEntry(_ entry: IncomeEntry) {
        document.upsertIncomeEntry(entry)
        save()
    }

    func removeIncomeEntry(id: String, from month: String) {
        if document.removeIncomeEntry(id: id, from: month) {
            save()
        }
    }

    func upsertLoan(_ loan: Loan) {
        if document.upsertLoan(loan) {
            save()
        } else {
            errorMessage = "Nie można powiązać kilku kredytów z tym samym wydatkiem."
        }
    }

    func removeLoan(id: String) {
        if document.removeLoan(id: id) { save() }
    }

    func upsertLoanPayment(_ payment: LoanPayment, for loanID: String) {
        if document.upsertLoanPayment(payment, for: loanID) { save() }
    }

    func removeLoanPayment(id: String, from loanID: String) {
        if document.removeLoanPayment(id: id, from: loanID) { save() }
    }

    func syncLoanExpense(for loanID: String, in month: String) {
        if document.syncLoanExpense(for: loanID, in: month) { save() }
    }

    func upsertGoldPurchase(_ purchase: GoldPurchase) {
        if document.upsertGoldPurchase(purchase) { save() }
    }

    func removeGoldPurchase(id: String) {
        if document.removeGoldPurchase(id: id) { save() }
    }

    func upsertGoldHolding(_ holding: GoldHolding) {
        if document.upsertGoldHolding(holding) { save() }
    }

    func removeGoldHolding(id: String) {
        if document.removeGoldHolding(id: id) { save() }
    }

    func upsertSilverPurchase(_ purchase: MetalPurchase) {
        if document.upsertSilverPurchase(purchase) { save() }
    }

    func removeSilverPurchase(id: String) {
        if document.removeSilverPurchase(id: id) { save() }
    }

    func upsertSilverHolding(_ holding: MetalHolding) {
        if document.upsertSilverHolding(holding) { save() }
    }

    func removeSilverHolding(id: String) {
        if document.removeSilverHolding(id: id) { save() }
    }

    func setMetalAllocations(_ amounts: [String: Int], for metal: InvestmentMetal) {
        if document.setMetalAllocations(amounts, for: metal) { save() }
    }

    func upsertCryptoAsset(_ asset: CryptoAsset) -> Bool {
        let previousSymbol = document.allCryptoAssets.first(where: { $0.id == asset.id })?.symbol
        guard document.upsertCryptoAsset(asset) else { return false }
        if previousSymbol != nil && previousSymbol != asset.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
            let key = ContextScopedID(contextID: activeContextID, id: asset.id)
            cryptoPriceRevisions[key, default: 0] += 1
            attemptedAutomaticCryptoIDs.remove(asset.id)
            activeCryptoRequests.removeValue(forKey: key)
            refreshingCryptoIDs.remove(asset.id)
            cryptoPriceErrors.removeValue(forKey: asset.id)
        }
        save()
        return true
    }

    func removeCryptoAsset(id: String) {
        if document.removeCryptoAsset(id: id) {
            let key = ContextScopedID(contextID: activeContextID, id: id)
            cryptoPriceRevisions[key, default: 0] += 1
            attemptedAutomaticCryptoIDs.remove(id)
            activeCryptoRequests.removeValue(forKey: key)
            refreshingCryptoIDs.remove(id)
            cryptoPriceErrors.removeValue(forKey: id)
            save()
        }
    }

    func updateCryptoAsset(id: String, _ change: (inout CryptoAsset) -> Bool) -> Bool {
        guard document.updateCryptoAsset(id: id, change) else { return false }
        save()
        return true
    }

    func upsertStockInstrument(_ instrument: StockInstrument) -> Bool {
        guard document.upsertStockInstrument(instrument) else { return false }
        stockPriceRevisions[ContextScopedID(contextID: activeContextID, id: instrument.id), default: 0] += 1
        stockPriceErrors.removeValue(forKey: instrument.id)
        save()
        return true
    }

    func removeStockInstrument(id: String) {
        if document.removeStockInstrument(id: id) {
            stockPriceRevisions[ContextScopedID(contextID: activeContextID, id: id), default: 0] += 1
            stockPriceErrors.removeValue(forKey: id)
            save()
        }
    }

    func upsertStockTrade(_ trade: StockTrade, instrumentID: String, account: StockAccount) -> Bool {
        guard document.upsertStockTrade(trade, instrumentID: instrumentID, account: account) else { return false }
        save()
        return true
    }

    func removeStockTrade(id: String, instrumentID: String, account: StockAccount) -> Bool {
        guard document.removeStockTrade(id: id, instrumentID: instrumentID, account: account) else {
            return false
        }
        save()
        return true
    }
}
