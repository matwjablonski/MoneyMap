import Foundation
import Testing
@testable import MoneyMap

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
    let newer = Data(#"{"formatVersion":7,"contexts":[]}"#.utf8)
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

@Test func taxesRaiseTheFormatToFiveAndRoundTrip() throws {
    var file = MoneyMapFile(personal: contextSample(reserve: 100))
    let newID = file.addContext(name: "JDG", kind: .soleProprietorship, month: "2026-12")
    let id = try #require(newID)
    let zus = TaxObligation.make(kind: .zus, contextKind: .soleProprietorship, startPeriod: "2026-01", id: "zus")
    #expect(file.formatVersion == 2)
    let unchanged = file.updateTaxes(contextID: id) { _ in false }
    #expect(!unchanged)
    #expect(file.formatVersion == 2)
    let added = file.updateTaxes(contextID: id) { $0.upsertTax(zus) }
    #expect(added)
    #expect(file.formatVersion == MoneyMapFile.taxesFormatVersion)
    #expect(MoneyMapFile.taxesFormatVersion == 5)

    let decoded = try MoneyMapFile.decode(from: JSONEncoder().encode(file)).file
    #expect(decoded[document: id]?.allTaxes == [zus])
    #expect(decoded.personal.allTaxes.isEmpty)
}

@Test func invalidTaxChangesAreRejectedByTheFile() throws {
    var file = MoneyMapFile(personal: contextSample(reserve: 100))
    let payment = TaxPayment(id: "p", taxID: "missing", periodStart: "2026-01", periodEnd: "2026-01",
                             amountCents: 1, dueDate: "2026-02-20", status: .due)
    let accepted = file.updateTaxes(contextID: FinanceContext.personalID) { document in
        document.taxPayments = [payment]
        return true
    }
    #expect(!accepted)
    #expect(file.personal.allTaxPayments.isEmpty)
    #expect(file.formatVersion == 2)
}

@Test func taxesInAnOlderFormatAreRejected() throws {
    var file = MoneyMapFile(personal: contextSample(reserve: 100))
    file.formatVersion = MoneyMapFile.companyValuationFormatVersion
    var personal = file.personal
    personal.taxes = [TaxObligation.make(kind: .pitAnnual, contextKind: .personal, startPeriod: "2025-01")]
    file.personal = personal
    #expect(throws: MoneyMapFileError.invalidContexts) {
        try MoneyMapFile.decode(from: JSONEncoder().encode(file))
    }
}

@Test @MainActor func taxesUpgradeKeepsPreviousCloudFileInLocalBackup() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let backups = root.appendingPathComponent("backups", isDirectory: true)
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    let remote = cloud.appendingPathComponent("budget.json")
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    try JSONEncoder().encode(MoneyMapFile(personal: contextSample(reserve: 100))).write(to: remote)
    let store = BudgetStore(scopedFolder: ScopedBudgetFolder(url: cloud), localBackupDirectory: backups,
                            localBudgetURL: root.appendingPathComponent("local.json"))
    await store.waitForSelectedBudgetLoad()
    await store.waitForRemoteSaves()
    let previous = try Data(contentsOf: remote)

    let tax = TaxObligation.make(kind: .pitAnnual, contextKind: .personal, startPeriod: "2025-01", id: "pit")
    let saved0 = store.changeTaxes { $0.upsertTax(tax) }
    #expect(saved0)
    await store.waitForRemoteSaves()
    let saved = try decodedFile(Data(contentsOf: remote))
    #expect(saved.formatVersion == 5)
    #expect(saved.personal.allTaxes == [tax])
    #expect(try Data(contentsOf: backups.appendingPathComponent("budget-before-taxes.json")) == previous)
}

@Test func cashReportsRaiseTheFormatToSixAndRoundTrip() throws {
    var file = MoneyMapFile(personal: contextSample(reserve: 100))
    let added1 = file.addContext(name: "Spółka", kind: .limitedCompany, month: "2026-12")
    let id = try #require(added1)
    let unchanged = file.updateCashReports(contextID: id) { _ in false }
    #expect(!unchanged)
    #expect(file.formatVersion == 2)
    let added = file.updateCashReports(contextID: id) { $0.addCashReport(month: "2026-11", openingBalanceCents: 100_00) }
    #expect(added)
    #expect(file.formatVersion == MoneyMapFile.cashReportFormatVersion)
    #expect(MoneyMapFile.cashReportFormatVersion == 6)
    let decoded = try MoneyMapFile.decode(from: JSONEncoder().encode(file)).file
    #expect(decoded[document: id]?.allCashReports.map(\.month) == ["2026-11"])
}

@Test func cashReportsOutsideACompanyAreRejected() throws {
    var file = MoneyMapFile(personal: contextSample(reserve: 100))
    let added2 = file.addContext(name: "JDG", kind: .soleProprietorship, month: "2026-12")
    let id = try #require(added2)
    let added = file.updateCashReports(contextID: id) { $0.addCashReport(month: "2026-11", openingBalanceCents: 0) }
    #expect(!added)
    #expect(file[document: id]?.allCashReports.isEmpty == true)
    file.formatVersion = MoneyMapFile.cashReportFormatVersion
    var document = try #require(file[document: id])
    document.cashReports = [CashReport(month: "2026-11", openingBalanceCents: 0, entries: [])]
    file[document: id] = document
    #expect(throws: MoneyMapFileError.invalidContexts) {
        try MoneyMapFile.decode(from: JSONEncoder().encode(file))
    }
}

@Test func cashReportsInAnOlderFormatAreRejected() throws {
    var file = MoneyMapFile(personal: contextSample(reserve: 100))
    let added3 = file.addContext(name: "Spółka", kind: .limitedCompany, month: "2026-12")
    let id = try #require(added3)
    let added = file.updateCashReports(contextID: id) { $0.addCashReport(month: "2026-11", openingBalanceCents: 0) }
    #expect(added)
    file.formatVersion = MoneyMapFile.taxesFormatVersion
    #expect(throws: MoneyMapFileError.invalidContexts) {
        try MoneyMapFile.decode(from: JSONEncoder().encode(file))
    }
}

@Test func companyDetailsRoundTripAndRequireACompany() throws {
    var file = MoneyMapFile(personal: contextSample(reserve: 100))
    let added4 = file.addContext(name: "Spółka", kind: .limitedCompany, month: "2026-12")
    let company = try #require(added4)
    let added5 = file.addContext(name: "JDG", kind: .soleProprietorship, month: "2026-12")
    let sole = try #require(added5)
    let details = CompanyDetails(legalName: "Przykład Sp. z o.o.", address: "ul. Testowa 1, Warszawa", taxID: "123-456-78-90")
    let r7 = file.setCompanyDetails(details, contextID: sole)
    #expect(!r7)
    let r8 = file.setCompanyDetails(CompanyDetails(legalName: " ", address: "", taxID: ""), contextID: company)
    #expect(!r8)
    let r9 = file.setCompanyDetails(CompanyDetails(legalName: "A", address: "", taxID: "12345"), contextID: company)
    #expect(!r9)
    #expect(file.formatVersion == 2)
    let r10 = file.setCompanyDetails(details, contextID: company)
    #expect(r10)
    #expect(file.formatVersion == 6)
    let decoded = try MoneyMapFile.decode(from: JSONEncoder().encode(file)).file
    #expect(decoded.context(id: company)?.companyDetails == details)
    #expect(decoded.context(id: sole)?.companyDetails == nil)
}

@Test @MainActor func cashReportUpgradeKeepsPreviousFileInLocalBackup() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let backups = root.appendingPathComponent("backups", isDirectory: true)
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    let remote = cloud.appendingPathComponent("budget.json")
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    var initial = MoneyMapFile(personal: contextSample(reserve: 100))
    let added6 = initial.addContext(name: "Spółka", kind: .limitedCompany, month: "2026-12")
    let id = try #require(added6)
    try JSONEncoder().encode(initial).write(to: remote)
    let store = BudgetStore(scopedFolder: ScopedBudgetFolder(url: cloud), localBackupDirectory: backups,
                            localBudgetURL: root.appendingPathComponent("local.json"))
    await store.waitForSelectedBudgetLoad()
    await store.waitForRemoteSaves()
    let previous = try Data(contentsOf: remote)

    let saved0 = store.changeCashReports(contextID: id) { $0.addCashReport(month: "2026-11", openingBalanceCents: 5_00) }
    #expect(saved0)
    await store.waitForRemoteSaves()
    let saved = try decodedFile(Data(contentsOf: remote))
    #expect(saved.formatVersion == 6)
    #expect(saved[document: id]?.allCashReports.count == 1)
    #expect(try Data(contentsOf: backups.appendingPathComponent("budget-before-cash-report.json")) == previous)
}
