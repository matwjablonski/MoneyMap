import Foundation
import Testing
@testable import MoneyMap

/// A temporary folder with `local`, `cloud`, `private` and `backups` inside.
private struct LoadingFolders {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var local: URL { root.appendingPathComponent("local", isDirectory: true) }
    var cloud: URL { root.appendingPathComponent("cloud", isDirectory: true) }
    var privateData: URL { root.appendingPathComponent("private", isDirectory: true) }
    var backups: URL { root.appendingPathComponent("backups", isDirectory: true) }
    var localBudget: URL { local.appendingPathComponent("budget.json") }
    var cloudBudget: URL { cloud.appendingPathComponent("budget.json") }

    init() throws {
        for folder in [local, cloud, privateData] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

private func exists(_ name: String, in folder: URL) -> Bool {
    FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
}

private func loadingSample(reserve: Int = 100) -> BudgetDocument {
    var document = BudgetDocument(months: ["2026-12"], entries: [], income: [:],
                                  reserve: ["2026-12": reserve], sourceTotals: [:])
    document.initializeSilverIfNeeded()
    _ = document.silver?.migrateAllocationsIfNeeded()
    _ = document.migrateStockCatalogIfNeeded()
    return document
}

/// A file in the current format that needs no migration.
private func currentFile(_ document: BudgetDocument = loadingSample()) throws -> Data {
    try JSONEncoder().encode(MoneyMapFile(personal: document))
}

private func goldSample(allocationVersion: Int? = 1) -> GoldPortfolio {
    GoldPortfolio(purchases: [GoldPurchase(id: "coin", date: "2024-01-10", quantityTenThousandthGrams: 100_000,
                                           pricePerGramCents: 30_000, amountCents: 300_000)],
                  holdings: [GoldHolding(id: "safe", name: "Safe", quantityTenThousandthGrams: 200_000,
                                         quantityTenThousandthOunces: 0)],
                  pricePerOunceCents: 1_000_000, sourceDescription: nil, allocationVersion: allocationVersion)
}

private func incomeSample(amountCents: Int = 5_000) -> InvestmentIncome {
    InvestmentIncome(id: "interest", date: "2024-03-01", kind: .interest, name: "Example", currency: .pln,
                     amountCents: amountCents, amountPLNCents: amountCents, account: nil, platform: nil)
}

@Test @MainActor func currentBudgetOpensWithoutAnyWrite() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    let data = try currentFile()
    try data.write(to: folders.localBudget)
    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData)
    #expect(!store.isLoadBlocked)
    #expect(store.errorMessage == nil)
    #expect(try Data(contentsOf: folders.localBudget) == data)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folders.local.path) == ["budget.json"])
}

@Test @MainActor func goldFileIsImportedOnceWithBackup() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    let data = try currentFile()
    try data.write(to: folders.localBudget)
    let source = folders.privateData.appendingPathComponent("gold.json")
    try JSONEncoder().encode(goldSample()).write(to: source)

    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData)
    #expect(store.document.gold == goldSample())
    #expect(try Data(contentsOf: folders.local.appendingPathComponent("budget-before-gold-import.json")) == data)
    #expect(try decodedPersonal(Data(contentsOf: folders.localBudget)).gold == goldSample())

    var changed = goldSample()
    changed.pricePerOunceCents = 1
    try JSONEncoder().encode(changed).write(to: source)
    let reopened = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData)
    #expect(reopened.document.gold == goldSample())
}

@Test @MainActor func investmentIncomeFileIsImportedOnceWithBackup() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    let data = try currentFile()
    try data.write(to: folders.localBudget)
    let source = folders.privateData.appendingPathComponent("investment-income.json")
    try JSONEncoder().encode([incomeSample()]).write(to: source)

    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData)
    #expect(store.document.allInvestmentIncome == [incomeSample()])
    #expect(try Data(contentsOf: folders.local
        .appendingPathComponent("budget-before-investment-income-import.json")) == data)
    #expect(try decodedPersonal(Data(contentsOf: folders.localBudget)).allInvestmentIncome == [incomeSample()])

    try JSONEncoder().encode([incomeSample(amountCents: 1)]).write(to: source)
    let reopened = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData)
    #expect(reopened.document.allInvestmentIncome == [incomeSample()])
}

@Test @MainActor func unreadableImportFilesAreReportedAndBudgetStaysUnchanged() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    let data = try currentFile()
    try data.write(to: folders.localBudget)
    try Data("{".utf8).write(to: folders.privateData.appendingPathComponent("gold.json"))
    try JSONEncoder().encode([incomeSample(amountCents: 0)])
        .write(to: folders.privateData.appendingPathComponent("investment-income.json"))

    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData)
    #expect(!store.isLoadBlocked)
    #expect(store.document.reserve["2026-12"] == 100)
    #expect(store.errorMessage?.contains("danych złota") == true)
    #expect(store.errorMessage?.contains("wpływów z inwestycji") == true)
    #expect(try Data(contentsOf: folders.localBudget) == data)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folders.local.path) == ["budget.json"])
}

@Test @MainActor func oldMetalAllocationsMigrateWithBackup() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    var document = loadingSample()
    document.gold = goldSample(allocationVersion: nil)
    let data = try currentFile(document)
    try data.write(to: folders.localBudget)

    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData)
    #expect(store.document.gold?.allocationVersion == 1)
    #expect(store.document.gold?.holdings.first?.quantityTenThousandthGrams == 100_000)
    #expect(try Data(contentsOf: folders.local.appendingPathComponent("budget-before-metal-allocation.json")) == data)
    #expect(try decodedPersonal(Data(contentsOf: folders.localBudget)).gold == store.document.gold)
}

@Test @MainActor func migrationIsNotWrittenWhenItsBackupFails() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    // A budget file without a version needs a copy in the backup folder, which here is a file.
    let data = try JSONEncoder().encode(loadingSample())
    try data.write(to: folders.localBudget)
    try Data().write(to: folders.backups)

    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData,
                            localBackupDirectory: folders.backups)
    #expect(store.hasPendingSave)
    #expect(store.errorMessage != nil)
    #expect(try Data(contentsOf: folders.localBudget) == data)
}

@Test @MainActor func migrationInSelectedFolderIsSavedAfterTheSwitch() async throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    try currentFile().write(to: folders.localBudget)
    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData,
                            localBackupDirectory: folders.backups)
    let remote = try JSONEncoder().encode(loadingSample(reserve: 300))
    try remote.write(to: folders.cloudBudget)
    try JSONEncoder().encode(goldSample()).write(to: folders.privateData.appendingPathComponent("gold.json"))

    try await store.useBudgetFolder(folders.cloud, rememberSelection: false)
    await store.waitForRemoteSaves()
    #expect(!store.hasPendingSave)
    #expect(store.document.reserve["2026-12"] == 300)
    #expect(store.document.gold == goldSample())
    #expect(try decodedPersonal(Data(contentsOf: folders.cloudBudget)).gold == goldSample())
    #expect(try Data(contentsOf: folders.backups.appendingPathComponent("budget-before-contexts.json")) == remote)
    // Copies are never left in the selected folder.
    #expect(try FileManager.default.contentsOfDirectory(atPath: folders.cloud.path) == ["budget.json"])
    #expect(!exists("budget-before-gold-import.json", in: folders.backups))
}

@Test @MainActor func returningToLocalBudgetMigratesItWithBackup() async throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    try currentFile(loadingSample(reserve: 300)).write(to: folders.cloudBudget)
    let legacy = try JSONEncoder().encode(loadingSample(reserve: 700))
    try legacy.write(to: folders.localBudget)
    let store = BudgetStore(fileURL: folders.cloudBudget, privateDataDirectory: folders.privateData,
                            localBackupDirectory: folders.backups, localBudgetURL: folders.localBudget)

    try store.useLocalBudget()
    #expect(store.document.reserve["2026-12"] == 700)
    #expect(store.budgetFilePath == folders.localBudget.path)
    #expect(try Data(contentsOf: folders.backups.appendingPathComponent("budget-before-contexts.json")) == legacy)
    // The store must know the migrated bytes, or the next save would report a conflict.
    store.document.reserve["2026-12"] = 800
    store.save()
    #expect(!store.hasPendingSave)
    #expect(try decodedPersonal(Data(contentsOf: folders.localBudget)).reserve["2026-12"] == 800)
}

@Test @MainActor func failedMigrationKeepsTheCurrentBudgetOpen() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    try currentFile(loadingSample(reserve: 300)).write(to: folders.cloudBudget)
    let legacy = try JSONEncoder().encode(loadingSample(reserve: 700))
    try legacy.write(to: folders.localBudget)
    try Data().write(to: folders.backups)
    let store = BudgetStore(fileURL: folders.cloudBudget, privateDataDirectory: folders.privateData,
                            localBackupDirectory: folders.backups, localBudgetURL: folders.localBudget)

    #expect(throws: BudgetStorageError.self) { try store.useLocalBudget() }
    #expect(store.budgetFilePath == folders.cloudBudget.path)
    #expect(store.document.reserve["2026-12"] == 300)
    #expect(!store.hasPendingSave)
    #expect(!store.isLoadBlocked)
    #expect(try Data(contentsOf: folders.localBudget) == legacy)
}

@Test @MainActor func discardingAConflictLoadsTheLocalVersionFromDisk() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    try currentFile().write(to: folders.localBudget)
    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData)
    try currentFile(loadingSample(reserve: 400)).write(to: folders.localBudget)
    store.document.reserve["2026-12"] = 500
    store.save()
    #expect(store.hasPendingSave)
    let recovery = try #require(store.pendingRecoveryPath)
    #expect(try decodedPersonal(Data(contentsOf: URL(fileURLWithPath: recovery))).reserve["2026-12"] == 500)

    store.discardPendingSave()
    #expect(!store.hasPendingSave)
    #expect(store.pendingRecoveryPath == nil)
    #expect(store.document.reserve["2026-12"] == 400)
    store.document.reserve["2026-12"] = 600
    store.save()
    #expect(!store.hasPendingSave)
    #expect(try decodedPersonal(Data(contentsOf: folders.localBudget)).reserve["2026-12"] == 600)
}

@Test @MainActor func discardingAConflictKeepsPendingChangeWhenDiskVersionIsUnreadable() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    try currentFile().write(to: folders.localBudget)
    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData)
    try Data("{".utf8).write(to: folders.localBudget)
    store.document.reserve["2026-12"] = 500
    store.save()
    #expect(store.hasPendingSave)
    store.discardPendingSave()
    #expect(store.hasPendingSave)
    #expect(store.pendingRecoveryPath != nil)
    #expect(store.errorMessage != nil)
    #expect(try Data(contentsOf: folders.localBudget) == Data("{".utf8))
}

/// Makes the copy before the gold import fail, while the budget itself can still be written.
private func blockGoldImportCopy(in folder: URL) throws -> URL {
    let link = folder.appendingPathComponent("budget-before-gold-import.json")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.appendingPathComponent("missing"))
    return link
}

@Test @MainActor func budgetStaysClosedWhenTheCopyBeforeMigrationFails() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    let data = try currentFile()
    try data.write(to: folders.localBudget)
    try JSONEncoder().encode(goldSample()).write(to: folders.privateData.appendingPathComponent("gold.json"))
    let link = try blockGoldImportCopy(in: folders.local)

    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData)
    #expect(store.isLoadBlocked)
    #expect(store.errorMessage?.contains("kopii budżetu") == true)
    store.document.reserve["2026-12"] = 500
    store.save()
    #expect(try Data(contentsOf: folders.localBudget) == data)

    try FileManager.default.removeItem(at: link)
    store.retryLoad()
    #expect(!store.isLoadBlocked)
    #expect(store.errorMessage == nil)
    #expect(store.document.gold == goldSample())
    #expect(store.document.reserve["2026-12"] == 100)
    #expect(try Data(contentsOf: link) == data)
}

@Test @MainActor func failedCopyBeforeMigrationKeepsTheCurrentBudgetOpen() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    var cloud = loadingSample(reserve: 300)
    cloud.gold = goldSample()
    try currentFile(cloud).write(to: folders.cloudBudget)
    let data = try currentFile(loadingSample(reserve: 700))
    try data.write(to: folders.localBudget)
    try JSONEncoder().encode(goldSample()).write(to: folders.privateData.appendingPathComponent("gold.json"))
    _ = try blockGoldImportCopy(in: folders.local)
    let store = BudgetStore(fileURL: folders.cloudBudget, privateDataDirectory: folders.privateData,
                            localBackupDirectory: folders.backups, localBudgetURL: folders.localBudget)

    let error = #expect(throws: BudgetStorageError.self) { try store.useLocalBudget() }
    #expect(error?.localizedDescription.contains("kopii budżetu") == true)
    #expect(store.budgetFilePath == folders.cloudBudget.path)
    #expect(store.document.reserve["2026-12"] == 300)
    #expect(!store.isLoadBlocked)
    #expect(try Data(contentsOf: folders.localBudget) == data)
}

@Test @MainActor func importErrorStaysVisibleAfterTheMigrationIsSaved() throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    try currentFile().write(to: folders.localBudget)
    try JSONEncoder().encode(goldSample()).write(to: folders.privateData.appendingPathComponent("gold.json"))
    try Data("{".utf8).write(to: folders.privateData.appendingPathComponent("investment-income.json"))

    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData)
    #expect(!store.hasPendingSave)
    #expect(try decodedPersonal(Data(contentsOf: folders.localBudget)).gold == goldSample())
    #expect(store.errorMessage?.contains("wpływów z inwestycji") == true)
    // Forms treat a message after a save as a failure, so the next save must clear it.
    store.document.reserve["2026-12"] = 200
    store.save()
    #expect(store.errorMessage == nil)
}

@Test @MainActor func importErrorStaysVisibleAfterTheMigrationIsSavedInSelectedFolder() async throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    var local = loadingSample()
    local.gold = goldSample()
    try currentFile(local).write(to: folders.localBudget)
    try currentFile(loadingSample(reserve: 300)).write(to: folders.cloudBudget)
    try JSONEncoder().encode(goldSample()).write(to: folders.privateData.appendingPathComponent("gold.json"))
    try Data("{".utf8).write(to: folders.privateData.appendingPathComponent("investment-income.json"))
    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData,
                            localBackupDirectory: folders.backups)

    try await store.useBudgetFolder(folders.cloud, rememberSelection: false)
    await store.waitForRemoteSaves()
    #expect(!store.hasPendingSave)
    #expect(try decodedPersonal(Data(contentsOf: folders.cloudBudget)).gold == goldSample())
    #expect(store.errorMessage?.contains("wpływów z inwestycji") == true)
    store.document.reserve["2026-12"] = 200
    store.save()
    await store.waitForRemoteSaves()
    #expect(store.errorMessage == nil)
}

@Test @MainActor func dismissedImportErrorDoesNotReturnAfterTheMigrationIsSaved() async throws {
    let folders = try LoadingFolders()
    defer { folders.remove() }
    var local = loadingSample()
    local.gold = goldSample()
    try currentFile(local).write(to: folders.localBudget)
    try currentFile(loadingSample(reserve: 300)).write(to: folders.cloudBudget)
    try JSONEncoder().encode(goldSample()).write(to: folders.privateData.appendingPathComponent("gold.json"))
    try Data("{".utf8).write(to: folders.privateData.appendingPathComponent("investment-income.json"))
    let store = BudgetStore(fileURL: folders.localBudget, privateDataDirectory: folders.privateData,
                            localBackupDirectory: folders.backups)

    try await store.useBudgetFolder(folders.cloud, rememberSelection: false)
    #expect(store.isSaving)
    #expect(store.errorMessage != nil)
    store.errorMessage = nil
    await store.waitForRemoteSaves()
    #expect(!store.hasPendingSave)
    #expect(store.errorMessage == nil)
}
