import Foundation
import Testing
@testable import MoneyMap

private let activeContextKey = "MoneyMap.activeContextID"

private struct SwitchingFixture {
    let root: URL
    let url: URL
    let defaults: UserDefaults
    let original: BudgetDocument

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        url = root.appendingPathComponent("budget.json")
        defaults = UserDefaults(suiteName: UUID().uuidString)!
        original = BudgetDocument(
            months: ["2026-12"],
            entries: [BudgetEntry(id: "rent", name: "Czynsz", category: "Dom",
                                  amounts: ["2026-12": 2_000], paid: [:])],
            income: [:], reserve: ["2026-12": 150], sourceTotals: [:])
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(MoneyMapFile(personal: original)).write(to: url)
    }

    @MainActor func makeStore() -> BudgetStore {
        let store = BudgetStore(fileURL: url, preferences: defaults)
        store.monthProvider = { "2026-12" }
        return store
    }

    func changeFileBehindStore() throws {
        var changed = try decodedFile(Data(contentsOf: url))
        changed.personal.reserve["2026-12"] = 7
        try JSONEncoder().encode(changed).write(to: url)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }
}

@Test @MainActor func dataEnteredInCompanyStaysInCompany() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()

    let companyID = try #require(store.addContext(name: "Spółka", kind: .limitedCompany))
    #expect(store.activeContextID == companyID)
    store.document.reserve["2026-12"] = 900
    store.document.entries.append(BudgetEntry(id: "fuel", name: "Paliwo", category: "Auto",
                                              amounts: ["2026-12": 300], paid: [:]))
    store.save()
    #expect(!store.hasPendingSave)

    #expect(store.switchContext(to: FinanceContext.personalID))
    #expect(store.document.reserve == fixture.original.reserve)
    #expect(store.document.entries == fixture.original.entries)

    #expect(store.switchContext(to: companyID))
    #expect(store.document.reserve["2026-12"] == 900)
    let saved = try decodedFile(Data(contentsOf: fixture.url))
    #expect(saved[document: companyID]?.reserve["2026-12"] == 900)
    #expect(saved.personal.reserve == fixture.original.reserve)
}

@Test @MainActor func activeContextIsRememberedPerMac() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()
    let jdgID = try #require(store.addContext(name: "JDG", kind: .soleProprietorship))

    let reopened = fixture.makeStore()

    #expect(reopened.activeContextID == jdgID)
    #expect(reopened.activeContext.name == "JDG")
    #expect(fixture.defaults.string(forKey: activeContextKey) == jdgID)
}

@Test @MainActor func unknownRememberedContextFallsBackToPersonal() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    fixture.defaults.set("removed-on-another-mac", forKey: activeContextKey)

    let store = fixture.makeStore()

    #expect(store.activeContextID == FinanceContext.personalID)
    #expect(store.document.reserve == fixture.original.reserve)
    #expect(!store.switchContext(to: "removed-on-another-mac"))
    #expect(store.activeContextID == FinanceContext.personalID)
}

@Test @MainActor func removingActiveContextSwitchesToPersonal() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()
    let jdgID = try #require(store.addContext(name: "JDG", kind: .soleProprietorship))

    #expect(store.removeContext(id: jdgID))

    #expect(store.activeContextID == FinanceContext.personalID)
    #expect(store.contexts.map(\.id) == [FinanceContext.personalID])
    #expect(fixture.defaults.string(forKey: activeContextKey) == FinanceContext.personalID)
    #expect(try decodedFile(Data(contentsOf: fixture.url)).context(id: jdgID) == nil)
}

@Test @MainActor func personalCannotBeRemoved() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()

    #expect(!store.removeContext(id: FinanceContext.personalID))
    #expect(store.contexts.count == 1)
    #expect(store.activeContextID == FinanceContext.personalID)
}

@Test @MainActor func renamingContextIsSaved() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()
    let jdgID = try #require(store.addContext(name: "JDG", kind: .soleProprietorship))

    #expect(store.renameContext(id: jdgID, to: "  Firma  "))

    #expect(store.activeContext.name == "Firma")
    #expect(try decodedFile(Data(contentsOf: fixture.url)).context(id: jdgID)?.name == "Firma")
}

@Test @MainActor func failedSaveRollsBackContextChanges() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()
    try fixture.changeFileBehindStore()

    let id = store.addContext(name: "Spółka", kind: .limitedCompany)

    #expect(id == nil)
    #expect(store.hasPendingSave)
    #expect(store.contexts.count == 1)
    #expect(store.activeContextID == FinanceContext.personalID)
    #expect(fixture.defaults.string(forKey: activeContextKey) == nil)
}

@Test @MainActor func cannotSwitchWhileSaveIsPending() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()
    let jdgID = try #require(store.addContext(name: "JDG", kind: .soleProprietorship))
    #expect(store.switchContext(to: FinanceContext.personalID))
    try fixture.changeFileBehindStore()
    store.document.reserve["2026-12"] = 1
    store.save()
    #expect(store.hasPendingSave)

    #expect(!store.canChangeContexts)
    #expect(!store.switchContext(to: jdgID))
    #expect(store.activeContextID == FinanceContext.personalID)
    #expect(store.addContext(name: "Spółka", kind: .limitedCompany) == nil)
}

@Test @MainActor func switchingClearsPriceErrorsWithoutSaving() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()
    let jdgID = try #require(store.addContext(name: "JDG", kind: .soleProprietorship))
    let savedBytes = try Data(contentsOf: fixture.url)
    store.goldPriceError = "gold"
    store.silverPriceError = "silver"
    store.cryptoPriceErrors = ["btc": "error"]
    store.stockPriceErrors = ["ng": "error"]
    store.stockPriceProgress = "1/2"
    store.investmentIncomeRateErrors = ["x": "error"]
    store.attemptedAutomaticGoldPrice = true
    store.attemptedAutomaticSilverPrice = true
    store.attemptedAutomaticCryptoIDs = ["btc"]

    #expect(store.switchContext(to: FinanceContext.personalID))

    #expect(store.goldPriceError == nil)
    #expect(store.silverPriceError == nil)
    #expect(store.cryptoPriceErrors.isEmpty)
    #expect(store.stockPriceErrors.isEmpty)
    #expect(store.stockPriceProgress == nil)
    #expect(store.investmentIncomeRateErrors.isEmpty)
    #expect(!store.attemptedAutomaticGoldPrice)
    #expect(!store.attemptedAutomaticSilverPrice)
    #expect(store.attemptedAutomaticCryptoIDs.isEmpty)
    #expect(try Data(contentsOf: fixture.url) == savedBytes)
    #expect(store.switchContext(to: jdgID))
}

@Test @MainActor func reloadKeepsRememberedContext() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()
    let jdgID = try #require(store.addContext(name: "JDG", kind: .soleProprietorship))
    try fixture.changeFileBehindStore()
    store.document.reserve["2026-12"] = 5
    store.save()
    #expect(store.hasPendingSave)
    #expect(store.pendingRecoveryPath != nil)

    store.discardPendingSave()

    #expect(!store.hasPendingSave)
    #expect(store.activeContextID == jdgID)
    #expect(store.file.personal.reserve["2026-12"] == 7)
}

@Test @MainActor func failedRemoteSaveForgetsTheAddedContext() async throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let cloud = fixture.root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    let remote = cloud.appendingPathComponent("budget.json")
    try FileManager.default.copyItem(at: fixture.url, to: remote)
    let store = BudgetStore(scopedFolder: ScopedBudgetFolder(url: cloud),
                            localBackupDirectory: fixture.root.appendingPathComponent("backups"),
                            localBudgetURL: fixture.url, preferences: fixture.defaults)
    store.monthProvider = { "2026-12" }
    await store.waitForSelectedBudgetLoad()
    #expect(!store.isLoadBlocked)
    var changed = try decodedFile(Data(contentsOf: remote))
    changed.personal.reserve["2026-12"] = 7
    try JSONEncoder().encode(changed).write(to: remote)

    let id = try #require(store.addContext(name: "Spółka", kind: .limitedCompany))
    await store.waitForRemoteSaves()

    #expect(store.hasPendingSave)
    #expect(store.file.context(id: id) == nil)
    #expect(store.activeContextID == FinanceContext.personalID)
    let remembered = fixture.defaults.string(forKey: activeContextKey)
    #expect(remembered == nil || remembered == FinanceContext.personalID)
}

@Test @MainActor func failedRemovalKeepsTheContextAndTheUserInIt() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()
    let companyID = try #require(store.addContext(name: "Spółka", kind: .limitedCompany))
    try fixture.changeFileBehindStore()

    #expect(!store.removeContext(id: companyID))

    #expect(store.hasPendingSave)
    #expect(store.file.context(id: companyID) != nil)
    #expect(store.activeContextID == companyID)
    #expect(fixture.defaults.string(forKey: activeContextKey) == companyID)
}

@Test @MainActor func failedRenameKeepsTheOldName() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()
    let jdgID = try #require(store.addContext(name: "JDG", kind: .soleProprietorship))
    try fixture.changeFileBehindStore()

    #expect(!store.renameContext(id: jdgID, to: "Firma"))

    #expect(store.hasPendingSave)
    #expect(store.activeContext.name == "JDG")
}

@Test @MainActor func blockedContextMenuExplainsWhy() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()
    #expect(store.contextChangeBlockedReason == nil)
    try fixture.changeFileBehindStore()
    store.document.reserve["2026-12"] = 1
    store.save()
    #expect(store.hasPendingSave)
    #expect(store.contextChangeBlockedReason?.contains("zapis") == true)

    let broken = fixture.root.appendingPathComponent("broken.json")
    try Data("{broken".utf8).write(to: broken)
    let blocked = BudgetStore(fileURL: broken, preferences: fixture.defaults)
    #expect(blocked.isLoadBlocked)
    #expect(blocked.contextChangeBlockedReason?.contains("wczytany") == true)
}

@Test @MainActor func familyCompanySharesCanBeAddedEditedAndReopened() throws {
    let fixture = try SwitchingFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeStore()
    let addedA = store.document.upsertFamilyMember(FamilyMember(id: "a", name: "Osoba A"))
    let addedB = store.document.upsertFamilyMember(FamilyMember(id: "b", name: "Osoba B"))
    #expect(addedA && addedB)
    store.save()

    let shares = [OwnershipShare(memberID: "a", basisPoints: 8_500),
                  OwnershipShare(memberID: "b", basisPoints: 200)]
    let companyID = try #require(store.addContext(name: "Spółka", kind: .limitedCompany, companyShares: shares))
    let previousURL = fixture.root.appendingPathComponent("budget-before-company-shares.json")
    let backup = try Data(contentsOf: previousURL)
    let beforeUpgrade = try decodedFile(backup)
    #expect(beforeUpgrade.formatVersion == 2)
    #expect(beforeUpgrade.context(id: companyID) == nil)

    let secondID = try #require(store.addContext(name: "Druga", kind: .limitedCompany))
    let secondShares = [OwnershipShare(memberID: "a", basisPoints: 1_000)]
    #expect(store.setCompanyShares(secondShares, contextID: secondID))
    #expect(store.personalFamilyMembers.map(\.id) == ["a", "b"])

    let reopened = fixture.makeStore()
    #expect(reopened.file.context(id: companyID)?.companyShares == shares)
    #expect(reopened.file.context(id: secondID)?.companyShares == secondShares)
    #expect(reopened.file.formatVersion == 3)

    #expect(reopened.switchContext(to: FinanceContext.personalID))
    let renamed = reopened.document.upsertFamilyMember(FamilyMember(id: "a", name: "Nowa nazwa"))
    #expect(renamed)
    reopened.save()
    #expect(reopened.personalFamilyMembers.first?.name == "Nowa nazwa")
    #expect(reopened.file.context(id: companyID)?.companyShares == shares)
    #expect(!reopened.removeFamilyMember(id: "a"))
    #expect(reopened.setCompanyShares([], contextID: companyID))
    #expect(!reopened.removeFamilyMember(id: "a"))
    #expect(reopened.setCompanyShares([], contextID: secondID))
    #expect(reopened.removeFamilyMember(id: "a"))

    let saved = try decodedFile(Data(contentsOf: fixture.url))
    #expect(saved.context(id: companyID)?.companyShares == nil)
    #expect(saved.context(id: secondID)?.companyShares == nil)
    #expect(saved.personal.allFamilyMembers.map(\.id) == ["b"])
    #expect(try Data(contentsOf: previousURL) == backup)
}
