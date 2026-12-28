import Foundation
import Testing
@testable import MyWallet

private struct FixedGoldPrice: GoldPriceFetching {
    func fetchLatest() async throws -> NBPGoldQuote { NBPGoldQuote(date: "2026-12-18", pricePerGramCents: 40_000) }
}

private struct BackupFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    var budget: URL { root.appendingPathComponent("data/budget.json") }
    var backups: URL { root.appendingPathComponent("local", isDirectory: true) }

    init() throws {
        try FileManager.default.createDirectory(at: budget.deletingLastPathComponent(), withIntermediateDirectories: true)
        var document = MoneyMapFile.emptyDocument(month: "2026-12")
        document.gold = GoldPortfolio(purchases: [], holdings: [], pricePerOunceCents: 1_000)
        try JSONEncoder().encode(MoneyMapFile(personal: document)).write(to: budget)
    }

    @MainActor func store(inFolder: Bool) throws -> BudgetStore {
        let folder = inFolder ? ScopedBudgetFolder(url: budget.deletingLastPathComponent()) : nil
        return BudgetStore(fileURL: budget, goldPriceClient: FixedGoldPrice(), scopedFolder: folder,
                           localBackupDirectory: backups, preloadedData: try Data(contentsOf: budget),
                           preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Test(arguments: [false, true]) @MainActor
func quoteRefreshKeepsTheBackupOfARemovedContext(inFolder: Bool) async throws {
    let fixture = try BackupFixture()
    defer { fixture.remove() }
    let store = try fixture.store(inFolder: inFolder)
    let id = try #require(store.addContext(name: "Firma", kind: .limitedCompany))
    await store.waitForRemoteSaves()
    #expect(store.removeContext(id: id))
    await store.waitForRemoteSaves()

    #expect(await store.refreshGoldPrice() == nil)
    await store.waitForRemoteSaves()

    #expect(!store.hasPendingSave)
    #expect(try decodedPersonal(Data(contentsOf: fixture.budget)).gold?.quoteDate == "2026-12-18")
    let previous = inFolder ? fixture.backups.appendingPathComponent("budget-icloud-previous.json")
        : fixture.budget.deletingLastPathComponent().appendingPathComponent("budget-previous.json")
    #expect(try decodedFile(Data(contentsOf: previous)).context(id: id) != nil)
}

@Test(arguments: [(false, "budget-"), (true, "budget-icloud-")]) @MainActor
func firstSaveOfTheDayKeepsTheEarlierBudget(inFolder: Bool, prefix: String) async throws {
    let fixture = try BackupFixture()
    defer { fixture.remove() }
    let store = try fixture.store(inFolder: inFolder)
    await store.waitForRemoteSaves()
    for reserve in [100, 200] {
        store.document.reserve["2026-12"] = reserve
        store.save()
        await store.waitForRemoteSaves()
    }
    let folder = fixture.backups.appendingPathComponent("backups")
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(names.count == 1)
    let name = try #require(names.first)
    #expect(name.range(of: "^\(prefix)[0-9]{4}-[0-9]{2}-[0-9]{2}\\.json$", options: .regularExpression) != nil)
    let kept = try decodedPersonal(Data(contentsOf: folder.appendingPathComponent(name)))
    #expect(kept.reserve["2026-12"] == nil)
}

@Test func dailyBackupsKeepTheNewestThirtyAndLeaveOtherFilesAlone() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent("backups")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let others = ["budget-2020-01-01 kopia.json", "budget-before-taxes.json", "budget-icloud-2020-01-01.json"]
    for name in others { try Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
    let start = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12)))
    for day in 0..<31 {
        let date = try #require(Calendar(identifier: .gregorian).date(byAdding: .day, value: day, to: start))
        try BudgetFileIO.keepDailyBackup(Data("\(day)".utf8), prefix: "budget-", on: date, in: root)
        try BudgetFileIO.keepDailyBackup(Data("later".utf8), prefix: "budget-", on: date, in: root)
    }
    let names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    #expect(names.count == 30 + others.count)
    #expect(names.isSuperset(of: others))
    #expect(!names.contains("budget-2026-01-01.json"))
    #expect(try Data(contentsOf: folder.appendingPathComponent("budget-2026-01-31.json")) == Data("30".utf8))
}

@Test @MainActor func retryingAFailedQuoteSaveKeepsThePreviousBackup() async throws {
    let fixture = try BackupFixture()
    defer { fixture.remove() }
    let store = try fixture.store(inFolder: false)
    let folder = fixture.budget.deletingLastPathComponent()
    let moved = folder.appendingPathExtension("moved")
    let id = try #require(store.addContext(name: "Firma", kind: .limitedCompany))
    #expect(store.removeContext(id: id))

    try FileManager.default.moveItem(at: folder, to: moved)
    try Data("blocked".utf8).write(to: folder)
    await store.refreshGoldPrice()
    #expect(store.hasPendingSave)
    try FileManager.default.removeItem(at: folder)
    try FileManager.default.moveItem(at: moved, to: folder)
    store.retryPendingSave()

    #expect(!store.hasPendingSave)
    let previous = try Data(contentsOf: folder.appendingPathComponent("budget-previous.json"))
    #expect(try decodedFile(previous).context(id: id) != nil)
}

@Test @MainActor func anUnavailableBackupFolderDoesNotBlockSaving() throws {
    let fixture = try BackupFixture()
    defer { fixture.remove() }
    try Data("not a directory".utf8).write(to: fixture.backups)
    let store = try fixture.store(inFolder: false)
    store.document.reserve["2026-12"] = 100
    store.save()
    #expect(!store.hasPendingSave)
    #expect(try decodedPersonal(Data(contentsOf: fixture.budget)).reserve["2026-12"] == 100)
}
