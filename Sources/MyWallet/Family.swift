import Foundation

struct FamilyMember: Identifiable, Codable, Equatable {
    var id: String
    var name: String
}

struct OwnershipShare: Codable, Equatable {
    var memberID: String
    var basisPoints: Int
}

enum OwnershipPercentage {
    static func format(_ basisPoints: Int) -> String {
        String(format: "%d,%02d", basisPoints / 100, basisPoints % 100)
    }

    static func parse(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        let parts = trimmed.replacingOccurrences(of: ".", with: ",").split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count <= 2, let whole = Int(parts[0]), (0...100).contains(whole) else { return nil }
        let fractional = parts.count == 2 ? String(parts[1]) : ""
        guard fractional.count <= 2, fractional.allSatisfy(\.isNumber),
              let fraction = Int(fractional.padding(toLength: 2, withPad: "0", startingAt: 0))
        else { return nil }
        let result = whole * 100 + fraction
        return result <= 10_000 ? result : nil
    }
}

struct OwnershipAssignment: Identifiable, Codable, Equatable {
    var id: String // Stable asset or liability key.
    var shares: [OwnershipShare]
}

struct FamilyBalanceItem: Identifiable, Equatable {
    enum Kind: Equatable { case asset, liability }
    let id: String
    let name: String
    let kind: Kind
    let valueCents: Int?
}

struct FamilyMemberBalance: Identifiable, Equatable {
    let id: String
    let name: String
    let assetsCents: Int
    let liabilitiesCents: Int
    var netCents: Int { assetsCents - liabilitiesCents }
}

struct FamilyBalanceSnapshot {
    let items: [FamilyBalanceItem]
    let members: [FamilyMemberBalance]
    let unassignedAssetsCents: Int
    let unassignedLiabilitiesCents: Int

    var assetTotalCents: Int {
        members.reduce(unassignedAssetsCents) { $0 + $1.assetsCents }
    }
    var liabilityTotalCents: Int {
        members.reduce(unassignedLiabilitiesCents) { $0 + $1.liabilitiesCents }
    }
    var netTotalCents: Int { assetTotalCents - liabilityTotalCents }
    var unassignedNetCents: Int { unassignedAssetsCents - unassignedLiabilitiesCents }

    init(document: BudgetDocument, asOf: Date = Date(), companyHoldings: [FamilyCompanyHolding] = []) {
        var items: [FamilyBalanceItem] = []
        for (key, name, portfolio) in [("gold", "Złoto", document.gold),
                                        ("silver", "Srebro", document.silver)] {
            guard let portfolio else { continue }
            items.append(FamilyBalanceItem(id: key, name: name, kind: .asset,
                valueCents: portfolio.purchasedTenThousandthGrams > 0 && portfolio.pricePerOunceCents > 0
                    ? portfolio.valueCents : nil))
        }
        for asset in document.allCryptoAssets {
            items.append(FamilyBalanceItem(id: "crypto:\(asset.id)", name: "\(asset.symbol) · kryptowaluty",
                kind: .asset, valueCents: asset.remainingUnits > 0 && asset.pricePerUnitPLNUnits > 0
                    ? asset.valueCents : nil))
        }
        if !document.allStockPositions.isEmpty {
            let pricedStocks = document.allStockPositions.filter {
                $0.remainingShares > 0 && $0.pricePerShareTenThousandthPLN > 0
            }
            items.append(FamilyBalanceItem(id: "stocks", name: "Akcje · wszystkie rachunki",
                kind: .asset,
                valueCents: pricedStocks.isEmpty ? nil : pricedStocks.reduce(0) { $0 + $1.valueCents }))
        }
        for property in document.allRealEstateProperties {
            items.append(FamilyBalanceItem(id: "property:\(property.id)", name: property.address,
                kind: .asset, valueCents: property.latestValuation(on: asOf)?.amountCents))
        }
        for asset in document.allMovableAssets {
            items.append(FamilyBalanceItem(id: "movable:\(asset.id)", name: asset.name,
                kind: .asset, valueCents: asset.latestValuation(on: asOf)?.amountCents))
        }
        for position in document.allCashPositions {
            items.append(FamilyBalanceItem(id: "cash:\(position.id)",
                name: "\(position.currency.rawValue) · \(position.location)", kind: .asset,
                valueCents: position.valueCents(quote: document.cashQuote(for: position.currency))))
        }
        if let register = document.cashRegisterBalance(asOf: LoanDates.format(asOf)) {
            items.append(FamilyBalanceItem(id: "cash-register", name: "PLN · Kasa (raport kasowy)",
                kind: .asset, valueCents: max(0, register)))
        }
        for account in document.allBrokerCashAccounts {
            items.append(FamilyBalanceItem(id: "broker-cash:\(account.id)",
                name: "\(account.account.title) · \(account.platform) · \(account.currency.rawValue)",
                kind: .asset, valueCents: account.valuePLNCents(in: document, asOf: asOf)))
        }
        for policy in document.allInsurancePolicies where policy.effectiveType == .investment {
            items.append(FamilyBalanceItem(id: "insurance:\(policy.id)",
                name: "Polisa \(policy.policyNumber)", kind: .asset,
                valueCents: policy.investment?.snapshot(on: asOf)?.guaranteedSurrenderCents))
        }
        for account in document.allSavingsAccounts {
            items.append(FamilyBalanceItem(id: "savings:\(account.id)",
                name: "Konto oszczędnościowe · \(account.name)", kind: .asset, valueCents: account.valuePLNCents(in: document)))
        }
        for deposit in document.allTermDeposits where deposit.isClosed != true {
            items.append(FamilyBalanceItem(id: "deposit:\(deposit.id)",
                name: "Lokata · \(deposit.name)", kind: .asset, valueCents: deposit.valueCents(on: asOf)))
        }
        for bond in document.allBondPositions {
            items.append(FamilyBalanceItem(id: "bond:\(bond.id)",
                name: "Obligacja · \(bond.name)", kind: .asset, valueCents: bond.valuePLNCents(in: document)))
        }
        for loan in document.allLoans {
            items.append(FamilyBalanceItem(id: "loan:\(loan.id)", name: loan.name, kind: .liability,
                valueCents: loan.balanceAnalysis().lastKnownBalance))
        }
        for liability in document.allHouseholdLiabilities {
            items.append(FamilyBalanceItem(id: "liability:\(liability.id)", name: liability.name,
                kind: .liability, valueCents: liability.balanceCents))
        }
        var assignments: [String: [OwnershipShare]] = [:]
        let validMemberIDs = Set((document.familyMembers ?? []).map(\.id))
        for assignment in document.ownershipAssignments ?? [] {
            guard !assignment.shares.isEmpty,
                  assignment.shares.reduce(0, { $0 + $1.basisPoints }) == 10_000,
                  Set(assignment.shares.map(\.memberID)).count == assignment.shares.count,
                  assignment.shares.allSatisfy({ $0.basisPoints > 0 && validMemberIDs.contains($0.memberID) })
            else { continue }
            assignments[assignment.id] = assignment.shares
        }
        var memberAmounts: [String: (assets: Int, liabilities: Int)] = [:]
        var unassignedAssets = 0
        var unassignedLiabilities = 0
        for item in items {
            guard let value = item.valueCents, value > 0 else { continue }
            if item.id == "stocks", assignments[item.id] == nil,
               document.allStockPositions.contains(where: { assignments["stock:\($0.id)"] != nil }) {
                for position in document.allStockPositions where position.remainingShares > 0 &&
                    position.pricePerShareTenThousandthPLN > 0 && position.valueCents > 0 {
                    Self.distribute(position.valueCents, kind: .asset,
                        shares: assignments["stock:\(position.id)"] ?? [],
                        memberAmounts: &memberAmounts, unassignedAssets: &unassignedAssets,
                        unassignedLiabilities: &unassignedLiabilities)
                }
                continue
            }
            let shares = assignments[item.id] ?? []
            Self.distribute(value, kind: item.kind, shares: shares,
                memberAmounts: &memberAmounts, unassignedAssets: &unassignedAssets,
                unassignedLiabilities: &unassignedLiabilities)
        }
        for holding in companyHoldings {
            items.append(FamilyBalanceItem(id: "company-shares:\(holding.id)", name: holding.name,
                                           kind: .asset, valueCents: holding.familyValueCents))
            for (memberID, amount) in holding.amountsByMember {
                memberAmounts[memberID, default: (0, 0)].assets += amount
            }
        }
        self.items = items
        members = (document.familyMembers ?? []).map { member in
            let totals = memberAmounts[member.id] ?? (0, 0)
            return FamilyMemberBalance(id: member.id, name: member.name,
                                       assetsCents: totals.assets, liabilitiesCents: totals.liabilities)
        }
        unassignedAssetsCents = unassignedAssets
        unassignedLiabilitiesCents = unassignedLiabilities
    }

    private static func distribute(_ value: Int, kind: FamilyBalanceItem.Kind,
                                   shares: [OwnershipShare],
                                   memberAmounts: inout [String: (assets: Int, liabilities: Int)],
                                   unassignedAssets: inout Int, unassignedLiabilities: inout Int) {
        guard !shares.isEmpty else {
            if kind == .asset { unassignedAssets += value } else { unassignedLiabilities += value }
            return
        }
        var remaining = value
        for (index, share) in shares.enumerated() {
            let part = index == shares.count - 1 ? remaining
                : value / 10_000 * share.basisPoints + value % 10_000 * share.basisPoints / 10_000
            remaining -= part
            var totals = memberAmounts[share.memberID] ?? (0, 0)
            if kind == .asset { totals.assets += part } else { totals.liabilities += part }
            memberAmounts[share.memberID] = totals
        }
    }
}

extension BudgetDocument {
    var allFamilyMembers: [FamilyMember] { familyMembers ?? [] }

    @discardableResult
    mutating func upsertFamilyMember(_ member: FamilyMember) -> Bool {
        let name = member.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !allFamilyMembers.contains(where: {
            $0.id != member.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }) else { return false }
        if familyMembers == nil { familyMembers = [] }
        let normalized = FamilyMember(id: member.id, name: name)
        if let index = familyMembers?.firstIndex(where: { $0.id == member.id }) {
            familyMembers?[index] = normalized
        } else {
            familyMembers?.append(normalized)
        }
        return true
    }

    @discardableResult
    mutating func removeFamilyMember(id: String) -> Bool {
        guard let index = familyMembers?.firstIndex(where: { $0.id == id }),
              !(ownershipAssignments ?? []).contains(where: { $0.shares.contains(where: { $0.memberID == id }) })
        else { return false }
        familyMembers?.remove(at: index)
        return true
    }

    func ownership(for itemID: String) -> [OwnershipShare] {
        ownershipAssignments?.first(where: { $0.id == itemID })?.shares ?? []
    }

    @discardableResult
    mutating func setOwnership(_ shares: [OwnershipShare], for itemID: String) -> Bool {
        guard FamilyBalanceSnapshot(document: self).items.contains(where: { $0.id == itemID }),
              (shares.isEmpty || shares.reduce(0) { $0 + $1.basisPoints } == 10_000),
              Set(shares.map(\.memberID)).count == shares.count,
              shares.allSatisfy({ share in
                  share.basisPoints > 0 && allFamilyMembers.contains(where: { $0.id == share.memberID })
              })
        else { return false }
        if ownershipAssignments == nil { ownershipAssignments = [] }
        ownershipAssignments?.removeAll(where: { $0.id == itemID ||
            (itemID == "stocks" && $0.id.hasPrefix("stock:")) })
        if !shares.isEmpty { ownershipAssignments?.append(OwnershipAssignment(id: itemID, shares: shares)) }
        return true
    }

    mutating func pruneOwnershipAssignments() {
        let itemIDs = Set(FamilyBalanceSnapshot(document: self).items.map(\.id))
            .union(allStockPositions.map { "stock:\($0.id)" })
        let memberIDs = Set(allFamilyMembers.map(\.id))
        ownershipAssignments?.removeAll(where: { assignment in
            !itemIDs.contains(assignment.id) ||
            assignment.shares.contains(where: { !memberIDs.contains($0.memberID) })
        })
    }
}
