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
    let data = Data(#"{"formatVersion":5,"contexts":[]}"#.utf8)
    #expect(throws: MoneyMapFileError.unsupportedFormat(5)) {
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

@Test func companySharesRequireKnownUniqueFamilyMembersAndAtMostOneHundredPercent() throws {
    var file = MoneyMapFile(personal: MoneyMapFile.emptyDocument(month: "2026-12"))
    let addedA = file.personal.upsertFamilyMember(FamilyMember(id: "a", name: "Osoba A"))
    let addedB = file.personal.upsertFamilyMember(FamilyMember(id: "b", name: "Osoba B"))
    #expect(addedA && addedB)
    let addedCompany = file.addContext(name: "Spółka", kind: .limitedCompany, month: "2026-12")
    let addedBusiness = file.addContext(name: "JDG", kind: .soleProprietorship, month: "2026-12")
    let company = try #require(addedCompany)
    let business = try #require(addedBusiness)
    let original = try JSONEncoder().encode(file)
    let olderFile = try MoneyMapFile.decode(from: original).file
    #expect(olderFile.formatVersion == 2)
    #expect(olderFile.context(id: company)?.companyShares == nil)

    let first = OwnershipShare(memberID: "a", basisPoints: 8_500)
    let invalidShares = [
        [first, first],
        [first, OwnershipShare(memberID: "b", basisPoints: 1_501)],
        [OwnershipShare(memberID: "unknown", basisPoints: 100)],
        [OwnershipShare(memberID: "a", basisPoints: -1)],
        [OwnershipShare(memberID: "a", basisPoints: 0)]
    ]
    for shares in invalidShares {
        let saved = file.setCompanyShares(shares, contextID: company)
        #expect(!saved)
    }
    let savedInBusiness = file.setCompanyShares([first], contextID: business)
    let createdWithShares = file.addContext(name: "Inna JDG", kind: .soleProprietorship, month: "2026-12",
                                            companyShares: [first])
    #expect(!savedInBusiness)
    #expect(createdWithShares == nil)
    #expect(file.context(id: company)?.companyShares == nil)

    let savedAtLimit = file.setCompanyShares([first, OwnershipShare(memberID: "b", basisPoints: 1_500)],
                                            contextID: company)
    #expect(savedAtLimit)
    let saved = try MoneyMapFile.decode(from: JSONEncoder().encode(file)).file
    #expect(saved.context(id: company)?.companyShares?.map(\.basisPoints) == [8_500, 1_500])
    #expect(saved.formatVersion == 3)
    #expect(OwnershipPercentage.parse("2,25") == 225)
    #expect(OwnershipPercentage.parse("2,251") == nil)
}
