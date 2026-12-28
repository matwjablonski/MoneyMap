import Foundation

extension BudgetStore {
    @discardableResult
    func savePortfolioTargets(_ targets: [StockAllocationTarget], dimension: PortfolioTargetDimension) -> Bool {
        guard document.setPortfolioTargets(targets, dimension: dimension) else { return false }
        save()
        return true
    }
}
