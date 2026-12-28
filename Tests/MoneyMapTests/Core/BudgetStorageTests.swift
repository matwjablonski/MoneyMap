import Foundation
import Testing
@testable import MoneyMap

private func storageSample(reserve: Int) -> BudgetDocument {
    BudgetDocument(months: ["2026-12"], entries: [], income: [:],
                   reserve: ["2026-12": reserve], sourceTotals: [:])
}

@Test @MainActor func selectingEmptyFolderCopiesBudgetAndKeepsLocalOriginal() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let local = root.appendingPathComponent("local/budget.json")
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    let original = try JSONEncoder().encode(storageSample(reserve: 100))
    try original.write(to: local)

    let store = BudgetStore(fileURL: local)
    let localBeforeSwitch = try Data(contentsOf: local)
    try await store.useBudgetFolder(cloud, rememberSelection: false)
    let remote = cloud.appendingPathComponent("budget.json")
    #expect(store.usesSelectedFolder)
    #expect(store.budgetFilePath == remote.path)
    #expect(store.document.reserve["2026-12"] == 100)
    let remoteBeforeSave = try Data(contentsOf: remote)
    store.document.reserve["2026-12"] = 200
    store.save()
    await store.waitForRemoteSaves()
    #expect(!store.hasPendingSave)
    #expect(try Data(contentsOf: local) == localBeforeSwitch)
    #expect(try decodedPersonal(Data(contentsOf: remote)).reserve["2026-12"] == 200)
    #expect(try Data(contentsOf: local.deletingLastPathComponent()
        .appendingPathComponent("budget-icloud-previous.json")) == remoteBeforeSave)
}

@Test @MainActor func selectingExistingFolderLoadsItsBudgetWithoutReplacingEitherFile() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let local = root.appendingPathComponent("local/budget.json")
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    let localData = try JSONEncoder().encode(storageSample(reserve: 100))
    let remoteData = try JSONEncoder().encode(storageSample(reserve: 300))
    try localData.write(to: local)
    let remote = cloud.appendingPathComponent("budget.json")
    try remoteData.write(to: remote)

    let store = BudgetStore(fileURL: local)
    let localBeforeSwitch = try Data(contentsOf: local)
    try await store.useBudgetFolder(cloud, rememberSelection: false)
    #expect(store.document.reserve["2026-12"] == 300)
    #expect(try Data(contentsOf: local) == localBeforeSwitch)
    #expect(try decodedPersonal(Data(contentsOf: remote)).reserve["2026-12"] == 300)
}

@Test @MainActor func changedSelectedBudgetCannotBeOverwritten() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let local = root.appendingPathComponent("local/budget.json")
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    try JSONEncoder().encode(storageSample(reserve: 100)).write(to: local)
    let store = BudgetStore(fileURL: local)
    try await store.useBudgetFolder(cloud, rememberSelection: false)
    let remote = cloud.appendingPathComponent("budget.json")
    let external = try JSONEncoder().encode(storageSample(reserve: 400))
    try external.write(to: remote, options: .atomic)
    store.document.reserve["2026-12"] = 500
    store.save()
    await store.waitForRemoteSaves()
    #expect(store.hasPendingSave)
    #expect(try Data(contentsOf: remote) == external)
    store.discardPendingSave()
    await store.waitForSelectedBudgetLoad()
    await store.waitForRemoteSaves()
    #expect(!store.hasPendingSave)
    #expect(!store.isLoadBlocked)
    #expect(store.document.reserve["2026-12"] == 400)
}

@Test @MainActor func formattingOnlyChangeInSelectedBudgetDoesNotBlockSave() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let local = root.appendingPathComponent("local/budget.json")
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    try JSONEncoder().encode(storageSample(reserve: 100)).write(to: local)
    let store = BudgetStore(fileURL: local)
    try await store.useBudgetFolder(cloud, rememberSelection: false)
    let remote = cloud.appendingPathComponent("budget.json")
    let before = try Data(contentsOf: remote)
    let object = try JSONSerialization.jsonObject(with: before)
    let formatted = try JSONSerialization.data(withJSONObject: object,
                                               options: [.prettyPrinted, .sortedKeys])
    #expect(before != formatted)
    try formatted.write(to: remote, options: .atomic)

    store.document.reserve["2026-12"] = 200
    store.save()
    await store.waitForRemoteSaves()
    #expect(!store.hasPendingSave)
    #expect(try decodedPersonal(Data(contentsOf: remote)).reserve["2026-12"] == 200)
    #expect(try Data(contentsOf: local) != Data(contentsOf: remote))
}

@Test @MainActor func folderSwitchDiscardsItsStaleCopyWhenBudgetChangesMidway() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let local = root.appendingPathComponent("local/budget.json")
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    try JSONEncoder().encode(storageSample(reserve: 100)).write(to: local)
    let store = BudgetStore(fileURL: local)
    do {
        try await store.useBudgetFolder(cloud, rememberSelection: false) {
            store.document.reserve["2026-12"] = 200
            store.save()
        }
        Issue.record("Zmiana folderu powinna zostać przerwana")
    } catch BudgetStorageError.changedDuringSwitch {
        // The current location remains active and the stale copy is removed.
    }
    #expect(store.budgetFilePath == local.path)
    #expect(!FileManager.default.fileExists(atPath: cloud.appendingPathComponent("budget.json").path))
    #expect(store.hasPendingSave)
    store.retryPendingSave()
    #expect(!store.hasPendingSave)
    #expect(try decodedPersonal(Data(contentsOf: local)).reserve["2026-12"] == 200)
    try await store.useBudgetFolder(cloud, rememberSelection: false)
    #expect(store.document.reserve["2026-12"] == 200)
}

@Test @MainActor func folderSwitchNeverRemovesAnotherWritersReplacement() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let local = root.appendingPathComponent("local/budget.json")
    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    try JSONEncoder().encode(storageSample(reserve: 100)).write(to: local)
    let replacement = try JSONEncoder().encode(storageSample(reserve: 300))
    let remote = cloud.appendingPathComponent("budget.json")
    let store = BudgetStore(fileURL: local)
    do {
        try await store.useBudgetFolder(cloud, rememberSelection: false) {
            try? replacement.write(to: remote, options: .atomic)
            store.document.reserve["2026-12"] = 200
            store.save()
        }
        Issue.record("Zmiana folderu powinna zostać przerwana")
    } catch BudgetStorageError.staleCopy {
        // Another writer's file must remain untouched.
    }
    #expect(try Data(contentsOf: remote) == replacement)
    #expect(store.budgetFilePath == local.path)
}

@Test @MainActor func blockedStoreCanReturnToExistingLocalBudget() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let broken = root.appendingPathComponent("broken.json")
    let local = root.appendingPathComponent("local.json")
    try Data("{broken".utf8).write(to: broken)
    try JSONEncoder().encode(storageSample(reserve: 700)).write(to: local)
    let store = BudgetStore(fileURL: broken, localBudgetURL: local)
    #expect(store.isLoadBlocked)
    #expect(store.hasLocalBudget)
    try store.useLocalBudget()
    #expect(!store.isLoadBlocked)
    #expect(store.budgetFilePath == local.path)
    #expect(store.document.reserve["2026-12"] == 700)
}

@Test @MainActor func rememberedFolderLoadsOnlyAfterSuccessfulResolution() async throws {
    let key = "MoneyMap.selectedBudgetFolderBookmark"
    let previous = UserDefaults.standard.data(forKey: key)
    defer {
        if let previous { UserDefaults.standard.set(previous, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }
    UserDefaults.standard.set(Data("invalid bookmark".utf8), forKey: key)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let local = root.appendingPathComponent("budget.json")
    try JSONEncoder().encode(storageSample(reserve: 700)).write(to: local)
    let store = BudgetStore(localBackupDirectory: root, defaultBudgetURL: local)
    #expect(store.isLoadBlocked)
    store.retryLoad()
    #expect(store.isLoadBlocked)
    #expect(store.document.reserve["2026-12"] == nil)
    try store.useLocalBudget()
    #expect(!store.isLoadBlocked)
    #expect(store.document.reserve["2026-12"] == 700)
    #expect(UserDefaults.standard.data(forKey: key) == nil)

    let cloud = root.appendingPathComponent("cloud", isDirectory: true)
    try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    try JSONEncoder().encode(storageSample(reserve: 900))
        .write(to: cloud.appendingPathComponent("budget.json"))
    try ScopedBudgetFolder.remember(cloud)
    let restarted = BudgetStore(localBackupDirectory: root, defaultBudgetURL: local)
    await restarted.waitForSelectedBudgetLoad()
    #expect(!restarted.isLoadBlocked)
    #expect(restarted.usesSelectedFolder)
    #expect(restarted.document.reserve["2026-12"] == 900)
    await restarted.waitForRemoteSaves()
}

@Test func testRunsNeverResolveTheRealDataFolder() {
    #expect(AppDataLocation.isRunningTests(ProcessInfo.processInfo))
    #expect(!AppDataLocation.isInsideRealDirectory(AppDataLocation.directory))
    #expect(!AppDataLocation.isInsideRealDirectory(PerformanceModel.defaultCacheURL))
    let real = AppDataLocation.realDirectory
    #expect(AppDataLocation.isInsideRealDirectory(real.appendingPathComponent("budget.json")))
    let pointedAtReal = AppDataLocation.resolve(
        environment: [AppDataLocation.overrideVariable: real.path], runningTests: true)
    #expect(!AppDataLocation.isInsideRealDirectory(pointedAtReal))
    #expect(AppDataLocation.resolve(environment: [:], runningTests: false) == real)
    let elsewhere = FileManager.default.temporaryDirectory.appendingPathComponent("elsewhere", isDirectory: true)
    #expect(AppDataLocation.resolve(environment: [AppDataLocation.overrideVariable: elsewhere.path],
                                    runningTests: true).path == elsewhere.standardizedFileURL.path)
}

@Test func environmentVariablesWithTheOlderPrefixStillWork() {
    let current = FileManager.default.temporaryDirectory.appendingPathComponent("current", isDirectory: true)
    let older = FileManager.default.temporaryDirectory.appendingPathComponent("older", isDirectory: true)
    func resolvedPath(_ environment: [String: String]) -> String {
        AppDataLocation.resolve(environment: environment, runningTests: false).path
    }
    #expect(resolvedPath(["MONEYMAP_APP_SUPPORT_DIR": current.path]) == current.standardizedFileURL.path)
    #expect(resolvedPath(["MYWALLET_APP_SUPPORT_DIR": older.path]) == older.standardizedFileURL.path)
    #expect(resolvedPath(["MONEYMAP_APP_SUPPORT_DIR": "", "MYWALLET_APP_SUPPORT_DIR": older.path])
        == older.standardizedFileURL.path)
    #expect(resolvedPath(["MONEYMAP_APP_SUPPORT_DIR": current.path, "MYWALLET_APP_SUPPORT_DIR": older.path])
        == current.standardizedFileURL.path)
    #expect(AppDataLocation.value(of: "MONEYMAP_PRIVATE_DATA_DIR",
                                  in: ["MYWALLET_PRIVATE_DATA_DIR": older.path]) == older.path)
}

@Test func dataFolderKeepsItsNameForExistingInstallations() {
    #expect(AppDataLocation.realDirectory.lastPathComponent == "MyWallet")
}
