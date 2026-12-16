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
    static let currentFormatVersion = 2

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

    mutating func addContext(name: String, kind: FinanceContextKind, month: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard kind != .personal, !trimmed.isEmpty else { return nil }
        let id = UUID().uuidString
        var document = Self.emptyDocument(month: month)
        document.initializeBusinessMetalsIfNeeded()
        contexts.append(FinanceContext(id: id, name: trimmed, kind: kind, document: document))
        return id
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
        self.init(formatVersion: Self.currentFormatVersion, contexts: [
            FinanceContext(id: FinanceContext.personalID, name: FinanceContextKind.personal.title,
                           kind: .personal, document: personal)
        ])
    }
}
