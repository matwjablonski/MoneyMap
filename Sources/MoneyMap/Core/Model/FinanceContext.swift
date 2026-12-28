import Foundation

enum FinanceContextKind: String, Codable, CaseIterable {
    case personal, soleProprietorship, limitedCompany

    var title: String {
        switch self {
        case .personal: "Prywatny / rodzinny"
        case .soleProprietorship: "JDG"
        case .limitedCompany: "Spółka z o.o."
        }
    }

    var symbol: String {
        switch self {
        case .personal: "house"
        case .soleProprietorship: "briefcase"
        case .limitedCompany: "building.2"
        }
    }
}

struct FinanceContext: Identifiable, Codable {
    static let personalID = "personal"

    var id: String
    var name: String
    var kind: FinanceContextKind
    var document: BudgetDocument
    var companyShares: [OwnershipShare]? = nil
    var companyValuation: CompanyValuation? = nil
    var companyDetails: CompanyDetails? = nil
}

enum MoneyMapFileError: LocalizedError, Equatable {
    case unsupportedFormat(Int)
    case invalidContexts

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let version):
            "Plik budżetu ma nowszy format (\(version)) niż obsługuje ta wersja aplikacji. Zaktualizuj aplikację; plik nie został zmieniony."
        case .invalidContexts:
            "Plik budżetu ma niepoprawną listę kontekstów."
        }
    }
}

struct MoneyMapFile: Codable {
    static let companySharesFormatVersion = 3
    static let companyValuationFormatVersion = 4
    static let taxesFormatVersion = 5
    static let cashReportFormatVersion = 6
    static let currentFormatVersion = cashReportFormatVersion

    var formatVersion: Int
    var contexts: [FinanceContext]

    static func emptyDocument(month: String) -> BudgetDocument {
        BudgetDocument(months: [month], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    }

    static func decode(from data: Data) throws -> (file: MoneyMapFile, wasLegacy: Bool) {
        struct Probe: Decodable { var formatVersion: Int? }
        let decoder = JSONDecoder()
        guard let version = try decoder.decode(Probe.self, from: data).formatVersion else {
            let legacy = try decoder.decode(BudgetDocument.self, from: data)
            return (MoneyMapFile(personal: legacy), true)
        }
        guard version <= currentFormatVersion else {
            throw MoneyMapFileError.unsupportedFormat(version)
        }
        let file = try decoder.decode(MoneyMapFile.self, from: data)
        let ids = file.contexts.map(\.id)
        guard Set(ids).count == ids.count,
              file.contexts.filter({ $0.id == FinanceContext.personalID }).count == 1,
              file.contexts.filter({ $0.kind == .personal }).count == 1,
              file.contexts.first(where: { $0.id == FinanceContext.personalID })?.kind == .personal
        else { throw MoneyMapFileError.invalidContexts }
        guard file.contexts.allSatisfy({ context in
            if context.document.taxes != nil || context.document.taxPayments != nil {
                guard version >= Self.taxesFormatVersion, context.document.hasValidTaxes else { return false }
            }
            if context.document.cashReports != nil || context.companyDetails != nil {
                guard version >= Self.cashReportFormatVersion, context.kind == .limitedCompany,
                      context.document.hasValidCashReports, context.companyDetails?.isValid ?? true else { return false }
            }
            if let valuation = context.companyValuation {
                guard version >= Self.companyValuationFormatVersion,
                      context.kind == .limitedCompany, valuation.isValid else { return false }
            }
            guard let shares = context.companyShares else { return true }
            return version >= Self.companySharesFormatVersion &&
                context.kind == .limitedCompany && file.areValidCompanyShares(shares)
        }) else { throw MoneyMapFileError.invalidContexts }
        return (file, false)
    }

    func context(id: String) -> FinanceContext? {
        contexts.first { $0.id == id }
    }

    subscript(document id: String) -> BudgetDocument? {
        get { context(id: id)?.document }
        set {
            guard let newValue, let index = contexts.firstIndex(where: { $0.id == id }) else { return }
            contexts[index].document = newValue
        }
    }

    var personal: BudgetDocument {
        get { context(id: FinanceContext.personalID)?.document ?? Self.emptyDocument(month: "") }
        set { self[document: FinanceContext.personalID] = newValue }
    }

    mutating func addContext(name: String, kind: FinanceContextKind, month: String,
                             companyShares: [OwnershipShare] = []) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard kind != .personal, !trimmed.isEmpty,
              companyShares.isEmpty || (kind == .limitedCompany && areValidCompanyShares(companyShares))
        else { return nil }
        let id = UUID().uuidString
        var document = Self.emptyDocument(month: month)
        document.initializeBusinessMetalsIfNeeded()
        contexts.append(FinanceContext(id: id, name: trimmed, kind: kind, document: document,
                                       companyShares: companyShares.isEmpty ? nil : companyShares))
        if !companyShares.isEmpty { formatVersion = max(formatVersion, Self.companySharesFormatVersion) }
        return id
    }

    mutating func setCompanyShares(_ shares: [OwnershipShare], contextID: String) -> Bool {
        guard let index = contexts.firstIndex(where: { $0.id == contextID && $0.kind == .limitedCompany }),
              areValidCompanyShares(shares) else { return false }
        contexts[index].companyShares = shares.isEmpty ? nil : shares
        if !shares.isEmpty { formatVersion = max(formatVersion, Self.companySharesFormatVersion) }
        return true
    }

    mutating func setCompanyValuation(_ valuation: CompanyValuation?, contextID: String) -> Bool {
        guard let index = contexts.firstIndex(where: { $0.id == contextID && $0.kind == .limitedCompany })
        else { return false }
        if let valuation {
            guard valuation.isValid, PropertyPeriod.isCurrent(valuation.day, on: Date()) else { return false }
            formatVersion = max(formatVersion, Self.companyValuationFormatVersion)
        }
        contexts[index].companyValuation = valuation
        return true
    }

    /// Changes the tax data of one context; refuses (and changes nothing) when the result is invalid.
    /// Saving any tax raises the file to format 5.
    mutating func updateTaxes(contextID: String, _ change: (inout BudgetDocument) -> Bool) -> Bool {
        guard var document = self[document: contextID], change(&document), document.hasValidTaxes else { return false }
        self[document: contextID] = document
        if document.hasTaxData { formatVersion = max(formatVersion, Self.taxesFormatVersion) }
        return true
    }

    /// Changes the cash reports of a limited company; refuses (and changes nothing) for other contexts
    /// or an invalid result. Saving any report raises the file to format 6.
    mutating func updateCashReports(contextID: String, _ change: (inout BudgetDocument) -> Bool) -> Bool {
        guard context(id: contextID)?.kind == .limitedCompany, var document = self[document: contextID],
              change(&document), document.hasValidCashReports else { return false }
        self[document: contextID] = document
        if document.cashReports != nil { formatVersion = max(formatVersion, Self.cashReportFormatVersion) }
        return true
    }

    /// Sets the header data of a limited company used in its cash report.
    mutating func setCompanyDetails(_ details: CompanyDetails, contextID: String) -> Bool {
        guard details.isValid, let index = contexts.firstIndex(where: { $0.id == contextID }),
              contexts[index].kind == .limitedCompany else { return false }
        contexts[index].companyDetails = details
        formatVersion = max(formatVersion, Self.cashReportFormatVersion)
        return true
    }

    func familyCompanyHoldings(contextID: String, asOf: Date = Date()) -> [FamilyCompanyHolding] {
        guard contextID == FinanceContext.personalID else { return [] }
        return contexts.compactMap { FamilyCompanyHolding(company: $0, asOf: asOf) }
    }

    func hasCompanyShares(for memberID: String) -> Bool {
        contexts.contains { context in
            context.companyShares?.contains { $0.memberID == memberID } == true
        }
    }

    private func areValidCompanyShares(_ shares: [OwnershipShare]) -> Bool {
        let memberIDs = Set(personal.allFamilyMembers.map(\.id))
        return Set(shares.map(\.memberID)).count == shares.count &&
            shares.allSatisfy { memberIDs.contains($0.memberID) && (1...10_000).contains($0.basisPoints) } &&
            shares.reduce(0) { $0 + $1.basisPoints } <= 10_000
    }

    /// Gives every context other than the personal one usable gold and silver portfolios
    /// (contexts added before they started with them). Returns whether anything changed.
    @discardableResult
    mutating func initializeBusinessMetalsIfNeeded() -> Bool {
        var changed = false
        for index in contexts.indices where contexts[index].id != FinanceContext.personalID {
            if contexts[index].document.initializeBusinessMetalsIfNeeded() { changed = true }
        }
        return changed
    }

    mutating func renameContext(id: String, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = contexts.firstIndex(where: { $0.id == id }) else { return false }
        contexts[index].name = trimmed
        return true
    }

    mutating func removeContext(id: String) -> Bool {
        guard id != FinanceContext.personalID,
              let index = contexts.firstIndex(where: { $0.id == id }) else { return false }
        contexts.remove(at: index)
        return true
    }
}

extension MoneyMapFile {
    init(personal: BudgetDocument) {
        // Upgrade the file only when ownership data requires it.
        self.init(formatVersion: 2, contexts: [
            FinanceContext(id: FinanceContext.personalID, name: FinanceContextKind.personal.title,
                           kind: .personal, document: personal)
        ])
    }
}
