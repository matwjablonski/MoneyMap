import Foundation
import Testing
@testable import MyWallet

private func contextSample(reserve: Int, withEntry: Bool = false) -> BudgetDocument {
    let entries = withEntry
        ? [BudgetEntry(id: "e1", name: "Czynsz", category: "Dom",
                       amounts: ["2026-12": 120_000], paid: ["2026-12": true])]
        : []
    return BudgetDocument(months: ["2026-12"], entries: entries, income: [:],
                          reserve: ["2026-12": reserve], sourceTotals: [:])
}

private func sortedEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return encoder
}

@Test func legacyDocumentIsWrappedAsPersonalWithoutChange() throws {
    let original = contextSample(reserve: 100, withEntry: true)
    let data = try JSONEncoder().encode(original)
    let result = try MoneyMapFile.decode(from: data)
    #expect(result.wasLegacy)
    #expect(result.file.contexts.count == 1)
    let context = try #require(result.file.contexts.first)
    #expect(context.id == "personal")
    #expect(context.kind == .personal)
    #expect(context.name == "Prywatny / rodzinny")
    #expect(try sortedEncoder().encode(result.file.personal) == sortedEncoder().encode(original))
}

@Test func formatTwoRoundTripsAllContexts() throws {
    var file = MoneyMapFile(personal: contextSample(reserve: 1))
    let jdgID = file.addContext(name: "Moja JDG", kind: .soleProprietorship, month: "2026-12")
    let jdg = try #require(jdgID)
    let companyID = file.addContext(name: "Firma sp. z o.o.", kind: .limitedCompany, month: "2026-12")
    let company = try #require(companyID)
    file[document: jdg]?.reserve["2026-12"] = 2
    file[document: company]?.reserve["2026-12"] = 3
    let result = try MoneyMapFile.decode(from: JSONEncoder().encode(file))
    #expect(!result.wasLegacy)
    #expect(result.file.contexts.map(\.id) == file.contexts.map(\.id))
    #expect(result.file.contexts.map(\.name) == ["Prywatny / rodzinny", "Moja JDG", "Firma sp. z o.o."])
    #expect(result.file.contexts.map(\.kind) == [.personal, .soleProprietorship, .limitedCompany])
    #expect(result.file.contexts.map { $0.document.reserve["2026-12"] } == [1, 2, 3])
}

@Test func newerFormatIsRejected() {
    let data = Data(#"{"formatVersion":3,"contexts":[]}"#.utf8)
    #expect(throws: MoneyMapFileError.unsupportedFormat(3)) {
        try MoneyMapFile.decode(from: data)
    }
}

@Test func fileWithoutPersonalOrWithDuplicateIdsIsRejected() throws {
    let doc = contextSample(reserve: 1)
    let noPersonal = MoneyMapFile(formatVersion: 2, contexts: [
        FinanceContext(id: "a", name: "A", kind: .soleProprietorship, document: doc)])
    #expect(throws: MoneyMapFileError.invalidContexts) {
        try MoneyMapFile.decode(from: JSONEncoder().encode(noPersonal))
    }
    let duplicate = MoneyMapFile(formatVersion: 2, contexts: [
        FinanceContext(id: "personal", name: "P", kind: .personal, document: doc),
        FinanceContext(id: "a", name: "A", kind: .soleProprietorship, document: doc),
        FinanceContext(id: "a", name: "B", kind: .limitedCompany, document: doc)])
    #expect(throws: MoneyMapFileError.invalidContexts) {
        try MoneyMapFile.decode(from: JSONEncoder().encode(duplicate))
    }
}

@Test func addRenameRemoveRules() throws {
    var file = MoneyMapFile(personal: contextSample(reserve: 1))
    let newID = file.addContext(name: "JDG", kind: .soleProprietorship, month: "2027-01")
    let id = try #require(newID)
    let added = try #require(file.context(id: id))
    #expect(added.document.months == ["2027-01"])
    #expect(added.document.entries.isEmpty)
    let personalAdd = file.addContext(name: "X", kind: .personal, month: "2027-01")
    let blankAdd = file.addContext(name: "  ", kind: .limitedCompany, month: "2027-01")
    #expect(personalAdd == nil)
    #expect(blankAdd == nil)
    let renamedPersonal = file.renameContext(id: FinanceContext.personalID, to: "Dom")
    #expect(renamedPersonal)
    #expect(file.context(id: "personal")?.name == "Dom")
    let renamedBlank = file.renameContext(id: id, to: "   ")
    #expect(!renamedBlank)
    let removedPersonal = file.removeContext(id: "personal")
    #expect(!removedPersonal)
    let removedJDG = file.removeContext(id: id)
    #expect(removedJDG)
    #expect(file.context(id: id) == nil)
}
