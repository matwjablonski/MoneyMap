import Foundation
import Testing
@testable import MyWallet

private func contextSample(reserve: Int) -> BudgetDocument {
    BudgetDocument(months: ["2026-12"], entries: [], income: [:],
                   reserve: ["2026-12": reserve], sourceTotals: [:])
}

private func temporaryRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
}

@Test @MainActor func legacyLocalFileIsBackedUpAndRewrittenAsContexts() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("budget.json")
    let original = contextSample(reserve: 120)
    let legacy = try JSONEncoder().encode(original)
    try legacy.write(to: url)

    let store = BudgetStore(fileURL: url)

    let backup = root.appendingPathComponent("budget-before-contexts.json")
    #expect(try Data(contentsOf: backup) == legacy)
    let saved = try MoneyMapFile.decode(from: Data(contentsOf: url))
    #expect(saved.wasLegacy == false)
    #expect(saved.file.personal.reserve == original.reserve)
    #expect(store.document.reserve == original.reserve)
    #expect(!store.isLoadBlocked)
}

@Test @MainActor func legacyFileInSelectedFolderIsBackedUpLocallyAndMigrated() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let local = root.appendingPathComponent("local/budget.json")
    let backups = root.appendingPathComponent("backups", isDirectory: true)
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    try JSONEncoder().encode(MoneyMapFile(personal: contextSample(reserve: 100))).write(to: local)
    let remote = cloud.appendingPathComponent("budget.json")
    let legacy = try JSONEncoder().encode(contextSample(reserve: 300))
    try legacy.write(to: remote)

    let store = BudgetStore(fileURL: local, localBackupDirectory: backups)
    try await store.useBudgetFolder(cloud, rememberSelection: false)
    await store.waitForRemoteSaves()

    #expect(store.document.reserve["2026-12"] == 300)
    #expect(try Data(contentsOf: backups.appendingPathComponent("budget-before-contexts.json")) == legacy)
    #expect(!FileManager.default.fileExists(atPath: cloud.appendingPathComponent("budget-before-contexts.json").path))
    let saved = try MoneyMapFile.decode(from: Data(contentsOf: remote))
    #expect(saved.wasLegacy == false)
    #expect(saved.file.personal.reserve["2026-12"] == 300)
    #expect(!store.hasPendingSave)
}

@Test @MainActor func legacyFileInRememberedFolderIsBackedUpLocallyAtLaunch() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let backups = root.appendingPathComponent("backups", isDirectory: true)
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    let remote = cloud.appendingPathComponent("budget.json")
    let legacy = try JSONEncoder().encode(contextSample(reserve: 300))
    try legacy.write(to: remote)

    let store = BudgetStore(scopedFolder: ScopedBudgetFolder(url: cloud),
                            localBackupDirectory: backups,
                            localBudgetURL: root.appendingPathComponent("local/budget.json"))
    await store.waitForSelectedBudgetLoad()
    await store.waitForRemoteSaves()

    #expect(store.document.reserve["2026-12"] == 300)
    #expect(try Data(contentsOf: backups.appendingPathComponent("budget-before-contexts.json")) == legacy)
    #expect(!FileManager.default.fileExists(atPath: cloud.appendingPathComponent("budget-before-contexts.json").path))
    #expect(try MoneyMapFile.decode(from: Data(contentsOf: remote)).wasLegacy == false)
    #expect(!store.hasPendingSave)
    #expect(!store.isLoadBlocked)
}

@Test @MainActor func formatTwoFileIsNotBackedUpAgain() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("budget.json")
    try JSONEncoder().encode(contextSample(reserve: 120)).write(to: url)
    _ = BudgetStore(fileURL: url)
    let backup = root.appendingPathComponent("budget-before-contexts.json")
    try FileManager.default.removeItem(at: backup)
    let migrated = try Data(contentsOf: url)

    let second = BudgetStore(fileURL: url)

    #expect(!FileManager.default.fileExists(atPath: backup.path))
    #expect(try Data(contentsOf: url) == migrated)
    #expect(second.document.reserve["2026-12"] == 120)
}

@Test @MainActor func savingWritesEveryContext() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("budget.json")
    var file = MoneyMapFile(personal: contextSample(reserve: 100))
    let jdg = contextSample(reserve: 900)
    file.contexts.append(FinanceContext(id: "jdg-1", name: "JDG", kind: .soleProprietorship, document: jdg))
    try JSONEncoder().encode(file).write(to: url)

    let store = BudgetStore(fileURL: url)
    store.document.reserve["2026-12"] = 250
    store.save()

    #expect(!store.hasPendingSave)
    let saved = try decodedFile(Data(contentsOf: url))
    #expect(saved.contexts.map(\.id) == [FinanceContext.personalID, "jdg-1"])
    #expect(saved.personal.reserve["2026-12"] == 250)
    #expect(saved[document: "jdg-1"]?.reserve == jdg.reserve)
    #expect(saved.context(id: "jdg-1")?.kind == .soleProprietorship)
}

@Test @MainActor func newerFormatBlocksEditingAndLeavesFileUntouched() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("budget.json")
    let newer = Data(#"{"formatVersion":5,"contexts":[]}"#.utf8)
    try newer.write(to: url)

    let store = BudgetStore(fileURL: url)
    store.document.reserve["2026-12"] = 1
    store.save()

    #expect(store.isLoadBlocked)
    #expect(try Data(contentsOf: url) == newer)
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("budget-before-contexts.json").path))
}

@Test @MainActor func failedLocalMigrationBackupKeepsLegacyFileUntilRetrySucceeds() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("budget.json")
    let legacy = try JSONEncoder().encode(contextSample(reserve: 120))
    try legacy.write(to: url)
    let backups = root.appendingPathComponent("backups")
    try Data("not a directory".utf8).write(to: backups)

    let store = BudgetStore(fileURL: url, localBackupDirectory: backups)
    #expect(store.hasPendingSave)
    #expect(store.errorMessage != nil)
    store.document.reserve["2026-12"] = 130
    store.save()
    #expect(try Data(contentsOf: url) == legacy)
    #expect(store.hasPendingSave)
    #expect(store.errorMessage != nil)
    #expect(!store.isLoadBlocked)

    try FileManager.default.removeItem(at: backups)
    store.retryPendingSave()

    #expect(!store.hasPendingSave)
    #expect(try Data(contentsOf: backups.appendingPathComponent("budget-before-contexts.json")) == legacy)
    let saved = try MoneyMapFile.decode(from: Data(contentsOf: url))
    #expect(saved.wasLegacy == false)
    #expect(saved.file.personal.reserve["2026-12"] == 120)
}

@Test @MainActor func failedSelectedFolderMigrationBackupKeepsLegacyFileUntilRetrySucceeds() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let local = root.appendingPathComponent("local/budget.json")
    let backups = root.appendingPathComponent("backups")
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    try JSONEncoder().encode(MoneyMapFile(personal: contextSample(reserve: 100))).write(to: local)
    let remote = cloud.appendingPathComponent("budget.json")
    let legacy = try JSONEncoder().encode(contextSample(reserve: 300))
    try legacy.write(to: remote)
    try Data("not a directory".utf8).write(to: backups)

    let store = BudgetStore(fileURL: local, localBackupDirectory: backups)
    try await store.useBudgetFolder(cloud, rememberSelection: false)
    await store.waitForRemoteSaves()
    #expect(store.hasPendingSave)
    #expect(store.errorMessage != nil)
    store.document.reserve["2026-12"] = 310
    store.save()
    await store.waitForRemoteSaves()
    #expect(try Data(contentsOf: remote) == legacy)
    #expect(store.hasPendingSave)

    try FileManager.default.removeItem(at: backups)
    store.retryPendingSave()
    await store.waitForRemoteSaves()

    #expect(!store.hasPendingSave)
    #expect(try Data(contentsOf: backups.appendingPathComponent("budget-before-contexts.json")) == legacy)
    let saved = try MoneyMapFile.decode(from: Data(contentsOf: remote))
    #expect(saved.wasLegacy == false)
    #expect(saved.file.personal.reserve["2026-12"] == 300)
}

@Test @MainActor func companySharesUpgradeKeepsPreviousCloudFileInLocalBackup() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let backups = root.appendingPathComponent("backups", isDirectory: true)
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    let remote = cloud.appendingPathComponent("budget.json")
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    var personal = contextSample(reserve: 100)
    let added = personal.upsertFamilyMember(FamilyMember(id: "a", name: "Osoba A"))
    #expect(added)
    try JSONEncoder().encode(MoneyMapFile(personal: personal)).write(to: remote)
    let store = BudgetStore(scopedFolder: ScopedBudgetFolder(url: cloud), localBackupDirectory: backups,
                            localBudgetURL: root.appendingPathComponent("local.json"))
    await store.waitForSelectedBudgetLoad()
    await store.waitForRemoteSaves()
    #expect(!store.isLoadBlocked)
    #expect(!store.hasPendingSave)
    let previous = try Data(contentsOf: remote)
    #expect(try decodedFile(previous).formatVersion == 2)

    let shares = [OwnershipShare(memberID: "a", basisPoints: 8_500)]
    let id = try #require(store.addContext(name: "Spółka", kind: .limitedCompany, companyShares: shares))
    await store.waitForRemoteSaves()
    #expect(!store.hasPendingSave)
    #expect(try decodedFile(Data(contentsOf: remote)).context(id: id)?.companyShares == shares)

    #expect(store.renameContext(id: id, to: "Nowa nazwa"))
    await store.waitForRemoteSaves()
    #expect(try decodedFile(Data(contentsOf: remote)).context(id: id)?.name == "Nowa nazwa")
    #expect(try Data(contentsOf: backups.appendingPathComponent("budget-before-company-shares.json")) == previous)

    let beforeValuation = try Data(contentsOf: remote)
    #expect(try decodedFile(beforeValuation).formatVersion == 3)
    let valuation = CompanyValuation(amountCents: 20_000_000, day: "2024-12-01", method: .income)
    #expect(store.setCompanyOwnership(shares, valuation: valuation, contextID: id))
    await store.waitForRemoteSaves()
    let valuedFile = try decodedFile(Data(contentsOf: remote))
    #expect(valuedFile.formatVersion == 4)
    #expect(valuedFile.context(id: id)?.companyValuation == valuation)

    #expect(store.setCompanyOwnership(shares, valuation: nil, contextID: id))
    await store.waitForRemoteSaves()
    #expect(try decodedFile(Data(contentsOf: remote)).context(id: id)?.companyValuation == nil)
    #expect(try Data(contentsOf: backups.appendingPathComponent("budget-before-company-valuation.json")) == beforeValuation)
}
