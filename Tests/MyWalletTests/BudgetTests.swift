import Foundation
import Testing
@testable import MyWallet

private func sampleBudget() -> BudgetDocument {
    BudgetDocument(
        months: ["2026-01", "2026-02"],
        entries: [BudgetEntry(id: "expense", name: "Sample expense", category: "Home",
                              amounts: ["2026-01": 1_000, "2026-02": 2_000],
                              paid: ["2026-01": true, "2026-02": false])],
        income: [:], reserve: ["2026-01": 500], sourceTotals: [:],
        incomeEntries: [IncomeEntry(id: "income", name: "Sample income",
                                    amounts: ["2026-01": 5_000, "2026-02": 6_000])]
    )
}

@Test func emptyBudgetCanStartWithFirstMonth() {
    var document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    let invalid = document.addFirstMonth("2026-13")
    let accepted = document.addFirstMonth("2026-12")
    let duplicate = document.addFirstMonth("2026-11")
    #expect(!invalid)
    #expect(accepted)
    #expect(!duplicate)
    #expect(document.nextMonth == "2027-01")
}

@MainActor private func sampleStore(at url: URL) throws -> BudgetStore {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(sampleBudget()).write(to: url)
    return BudgetStore(fileURL: url)
}

@Test @MainActor func visibleRowsDetermineTotalsAndUnpaid() {
    let document = sampleBudget()
    #expect(document.total(in: "2026-01") == 1_000)
    #expect(document.unpaid(in: "2026-01") == 0)
    #expect(document.unpaid(in: "2026-02") == 2_000)
    #expect(document.totalIncome(in: "2026-02") == 6_000)
}

@Test func moneyParsingPreservesCentsAndRejectsInvalidInput() {
    #expect(Money.parse("1 234,56 PLN") == 123_456)
    #expect(Money.parse("0") == 0)
    #expect(Money.parse("-5") == nil)
    #expect(Money.parse("12,345") == nil)
    #expect(Money.parse("") == nil)
}

@Test func moneyParsingRejectsUnrealisticAmountsAndOtherNumberCharacters() {
    #expect(Money.parse("100000000000,00") == 10_000_000_000_000)
    #expect(Money.parse("100000000000,01") == nil)
    #expect(Money.parse("99999999999999999999999") == nil)
    #expect(Money.parse("1½") == nil)
    #expect(Money.parse("١٢") == nil)
}

@Test func totalsOfTheLargestAmountsDoNotOverflow() throws {
    let largest = try #require(Money.parse("100000000000"))
    var document = BudgetDocument(months: ["2026-12"], entries: [], income: [:], reserve: [:], sourceTotals: [:])
    document.incomeEntries = (0..<1_000).map { IncomeEntry(id: "\($0)", name: "x", amounts: ["2026-12": largest]) }
    #expect(document.totalIncome(in: "2026-12") == 1_000 * largest)
}

@Test @MainActor func savesAndReloadsEditedBudget() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("budget.json")
    let store = try sampleStore(at: url)
    store.upsertIncomeEntry(IncomeEntry(id: UUID().uuidString, name: "Dodatkowy przychód", amounts: ["2026-11": 3_000_000]))
    store.document.entries[0].amounts["2026-02"] = 12_345
    store.save()
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.totalIncome(in: "2026-11") == 3_000_000)
    #expect(reloaded.document.entries[0].amounts["2026-02"] == 12_345)
    #expect(reloaded.errorMessage == nil)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

@Test @MainActor func addsMonthsAndPersistsCopiedPlan() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("budget.json")
    let store = try sampleStore(at: url)
    #expect(store.document.nextMonth == "2026-03")
    #expect(store.document.addNextMonth(copyAmounts: true) == "2026-03")
    #expect(store.document.total(in: "2026-03") == 2_000)
    #expect(store.document.unpaid(in: "2026-03") == 2_000)
    #expect(store.document.totalIncome(in: "2026-03") == 6_000)
    #expect(store.document.addNextMonth(copyAmounts: false) == "2026-04")
    #expect(store.document.total(in: "2026-04") == 0)
    store.save()
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.months.suffix(2) == ["2026-03", "2026-04"])
    #expect(reloaded.document.total(in: "2026-03") == 2_000)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

@Test @MainActor func markingOnePaymentPaidUpdatesOnlyItsMonthAndPersists() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("budget.json")
    let store = try sampleStore(at: url)
    let entry = store.document.entries[0]
    store.markPaid(entryID: entry.id, in: "2026-02")
    #expect(store.document.unpaid(in: "2026-02") == 0)
    #expect(store.document.entries[0].isPaid(in: "2026-02"))
    #expect(store.document.entries[0].isPaid(in: "2026-01"))
    let markedAgain = store.document.markPaid(entryID: entry.id, in: "2026-02")
    #expect(!markedAgain)
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.entries[0].isPaid(in: "2026-02"))
    #expect(reloaded.document.unpaid(in: "2026-02") == 0)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

@Test @MainActor func deletingEntryAffectsOnlySelectedMonthAndPersists() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("budget.json")
    let store = try sampleStore(at: url)
    let entry = store.document.entries[0]
    let januaryBefore = store.document.total(in: "2026-01")
    let februaryBefore = store.document.total(in: "2026-02")
    let countBefore = store.document.entries.count

    store.removeEntry(id: entry.id, from: "2026-02")

    #expect(store.document.entries.count == countBefore)
    #expect(store.document.entries.contains { $0.id == entry.id })
    #expect(!store.document.visibleEntries(in: "2026-02").contains { $0.id == entry.id })
    #expect(store.document.visibleEntries(in: "2026-01").contains { $0.id == entry.id })
    #expect(store.document.total(in: "2026-01") == januaryBefore)
    #expect(store.document.total(in: "2026-02") == februaryBefore - 2_000)
    #expect(store.document.entries[0].amount(in: "2026-01") == 1_000)
    #expect(store.document.entries[0].amount(in: "2026-02") == nil)
    let reloaded = BudgetStore(fileURL: url)
    #expect(!reloaded.document.visibleEntries(in: "2026-02").contains { $0.id == entry.id })
    #expect(reloaded.document.visibleEntries(in: "2026-01").contains { $0.id == entry.id })
    #expect(reloaded.document.total(in: "2026-02") == februaryBefore - 2_000)
    #expect(reloaded.document.total(in: "2026-01") == januaryBefore)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

@Test @MainActor func statusFilterPartitionsEntriesForSelectedMonth() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("budget.json")
    let store = try sampleStore(at: url)
    let month = "2026-02"
    let all = store.document.entries
    let paid = all.filter { StatusFilter.paid.matches($0, in: month) }
    let unpaid = all.filter { StatusFilter.unpaid.matches($0, in: month) }
    let noPayment = all.filter { StatusFilter.noPayment.matches($0, in: month) }
    #expect(paid.count + unpaid.count + noPayment.count == all.count)
    #expect(all.allSatisfy { StatusFilter.all.matches($0, in: month) })
    #expect(paid.isEmpty)
    #expect(unpaid.count == 1)
    #expect(noPayment.isEmpty)
    store.markPaid(entryID: all[0].id, in: month)
    #expect(StatusFilter.paid.matches(store.document.entries[0], in: month))
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

@Test @MainActor func copiesIncomeExpensesAndReserveFromChosenMonth() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("budget.json")
    let store = try sampleStore(at: url)
    let bonus = IncomeEntry(id: UUID().uuidString, name: "Bonus", amounts: ["2026-01": 50_000, "2026-02": 25_000])
    store.upsertIncomeEntry(bonus)
    #expect(store.document.totalIncome(in: "2026-01") == 55_000)
    #expect(store.document.addNextMonth(copyAmounts: true, from: "2026-01") == "2026-03")
    #expect(store.document.total(in: "2026-03") == store.document.total(in: "2026-01"))
    #expect(store.document.totalIncome(in: "2026-03") == 55_000)
    #expect(store.document.incomeEntries?.first { $0.id == bonus.id }?.amount(in: "2026-03") == 50_000)
    #expect(store.document.reserve["2026-03"] == 500)
    #expect(store.document.unpaid(in: "2026-03") == store.document.total(in: "2026-03"))
    #expect(store.document.sourceTotals["2026-03"] == nil)
    store.save()
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.totalIncome(in: "2026-03") == 55_000)
    #expect(reloaded.document.reserve["2026-03"] == 500)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

@Test @MainActor func deletingIncomeAffectsOnlySelectedMonth() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("budget.json")
    let store = try sampleStore(at: url)
    let entry = store.document.incomeEntries!.first!
    let january = store.document.totalIncome(in: "2026-01")
    store.removeIncomeEntry(id: entry.id, from: "2026-02")
    #expect(store.document.totalIncome(in: "2026-02") == nil)
    #expect(store.document.totalIncome(in: "2026-01") == january)
    #expect(!store.document.visibleIncomeEntries(in: "2026-02").contains { $0.id == entry.id })
    #expect(store.document.visibleIncomeEntries(in: "2026-01").contains { $0.id == entry.id })
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.totalIncome(in: "2026-02") == nil)
    #expect(reloaded.document.totalIncome(in: "2026-01") == january)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

@Test @MainActor func migratesExistingBudgetFileWithoutIncomeEntries() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("budget.json")
    var legacy = BudgetStore(fileURL: url).document
    legacy.incomeEntries = nil
    legacy.income = ["2026-11": 123_456]
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(legacy).write(to: url)
    let store = BudgetStore(fileURL: url)
    #expect(store.document.totalIncome(in: "2026-11") == 123_456)
    #expect(store.document.incomeEntries?.count == 1)
    #expect(store.document.incomeEntries?.first?.isLegacyAggregate == true)
    store.document.incomeEntries?[0].name = "Zmieniona nazwa"
    store.save()
    let reloaded = BudgetStore(fileURL: url)
    #expect(reloaded.document.totalIncome(in: "2026-11") == 123_456)
    #expect(reloaded.document.incomeEntries?.first?.name == "Zmieniona nazwa")
    #expect(reloaded.document.incomeEntries?.first?.isLegacyAggregate == true)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

@Test @MainActor func unreadableBudgetCannotBeOverwrittenAndCanBeRetried() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let url = directory.appendingPathComponent("budget.json")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let invalid = Data("{broken".utf8)
    try invalid.write(to: url)

    let store = BudgetStore(fileURL: url)
    #expect(store.isLoadBlocked)
    store.document.reserve["2026-12"] = 42
    store.save()
    #expect(try Data(contentsOf: url) == invalid)

    let valid = BudgetStore(fileURL: directory.appendingPathComponent("fresh.json")).document
    try JSONEncoder().encode(valid).write(to: url)
    store.retryLoad()
    #expect(!store.isLoadBlocked)
    #expect(store.document.months == valid.months)
    try? FileManager.default.removeItem(at: directory)
}

@Test @MainActor func explicitlySelectedLocalSeedIsLoaded() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let seed = BudgetDocument(months: ["2024-01"], entries: [], income: [:],
                              reserve: [:], sourceTotals: [:])
    try JSONEncoder().encode(seed).write(to: directory.appendingPathComponent("seed.json"))
    let store = BudgetStore(fileURL: directory.appendingPathComponent("budget.json"),
                            privateDataDirectory: directory)
    #expect(store.document.months == ["2024-01"])
    try? FileManager.default.removeItem(at: directory)
}

@Test @MainActor func missingExplicitLocalSeedBlocksStartUntilCorrected() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("budget.json")
    let store = BudgetStore(fileURL: url, privateDataDirectory: directory)
    #expect(store.isLoadBlocked)
    store.save()
    #expect(!FileManager.default.fileExists(atPath: url.path))

    let seed = BudgetDocument(months: ["2024-01"], entries: [], income: [:],
                              reserve: [:], sourceTotals: [:])
    try JSONEncoder().encode(seed).write(to: directory.appendingPathComponent("seed.json"))
    store.retryLoad()
    #expect(!store.isLoadBlocked)
    #expect(store.document.months == ["2024-01"])
    try? FileManager.default.removeItem(at: directory)
}

@Test @MainActor func failedSaveRollsBackVisibleStateAndRetryPersistsIt() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let moved = directory.appendingPathExtension("moved")
    let url = directory.appendingPathComponent("budget.json")
    let store = BudgetStore(fileURL: url)
    store.save()
    let original = try Data(contentsOf: url)
    try FileManager.default.moveItem(at: directory, to: moved)
    try Data("blocked".utf8).write(to: directory)

    store.document.reserve["2026-11"] = 42
    store.save()
    #expect(store.hasPendingSave)
    #expect(store.document.reserve["2026-11"] != 42)
    #expect(try Data(contentsOf: moved.appendingPathComponent("budget.json")) == original)

    try FileManager.default.removeItem(at: directory)
    try FileManager.default.moveItem(at: moved, to: directory)
    store.retryPendingSave()
    #expect(!store.hasPendingSave)
    #expect(BudgetStore(fileURL: url).document.reserve["2026-11"] == 42)
    #expect(try Data(contentsOf: directory.appendingPathComponent("budget-previous.json")) == original)
    try? FileManager.default.removeItem(at: directory)
}

@Test @MainActor func retryDoesNotOverwriteBudgetChangedByAnotherWriter() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let url = directory.appendingPathComponent("budget.json")
    let store = BudgetStore(fileURL: url)
    store.save()
    var external = store.document
    external.reserve["2026-11"] = 77
    let externalData = try JSONEncoder().encode(external)
    try externalData.write(to: url, options: .atomic)

    store.document.reserve["2026-11"] = 42
    store.save()
    #expect(store.hasPendingSave)
    #expect(try Data(contentsOf: url) == externalData)
    #expect(store.pendingRecoveryPath != nil)
    store.retryPendingSave()
    #expect(store.hasPendingSave)
    #expect(try Data(contentsOf: url) == externalData)
    if let path = store.pendingRecoveryPath {
        #expect(FileManager.default.fileExists(atPath: path))
    }
    let recoveryPath = store.pendingRecoveryPath
    store.discardPendingSave()
    #expect(!store.hasPendingSave)
    #expect(store.document.reserve["2026-11"] == 77)
    if let recoveryPath {
        #expect(FileManager.default.fileExists(atPath: recoveryPath))
    }
    try? FileManager.default.removeItem(at: directory)
}
