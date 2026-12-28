import Foundation

/// The app's own data folder (`~/Library/Application Support/MyWallet`): local budget,
/// backups and caches. The folder keeps the app's older name so that existing installations
/// find their data. Test runs never get the real folder.
enum AppDataLocation {
    /// Points the data folder elsewhere; `scripts/test.sh` sets it to a fresh temporary folder.
    static let overrideVariable = "MONEYMAP_APP_SUPPORT_DIR"

    /// The value of a `MONEYMAP_...` variable, or of the same variable with the older `MYWALLET_`
    /// prefix, so that a setup that still uses it does not open the real data. Empty means unset.
    static func value(of variable: String, in environment: [String: String]) -> String? {
        let olderName = variable.replacingOccurrences(of: "MONEYMAP_", with: "MYWALLET_")
        return [variable, olderName].lazy.compactMap { environment[$0] }.first { !$0.isEmpty }
    }

    static var realDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MyWallet", isDirectory: true)
    }

    static let directory: URL = resolve(environment: ProcessInfo.processInfo.environment,
                                        runningTests: isRunningTests(ProcessInfo.processInfo))

    /// A test run gets the override, or a per-process temporary folder, but never the real folder.
    static func resolve(environment: [String: String], runningTests: Bool) -> URL {
        let override = value(of: overrideVariable, in: environment).map {
            URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL
        }
        guard runningTests else { return override ?? realDirectory }
        if let override, !isInsideRealDirectory(override) { return override }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("MoneyMapTests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    }

    static func isInsideRealDirectory(_ url: URL) -> Bool {
        let real = realDirectory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let candidate = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return candidate.starts(with: real)
    }

    /// XCTest (Xcode, `xctest`) and Swift Testing under SwiftPM (`swiftpm-testing-helper`
    /// loading a `.xctest` bundle) both count as test runs.
    static func isRunningTests(_ process: ProcessInfo) -> Bool {
        let environment = process.environment
        if environment["XCTestConfigurationFilePath"] != nil || environment["XCTestSessionIdentifier"] != nil
            || environment["XCTestBundlePath"] != nil { return true }
        if NSClassFromString("XCTestCase") != nil { return true }
        if ["swiftpm-testing-helper", "xctest"].contains(process.processName) { return true }
        return process.arguments.contains { $0.hasSuffix(".xctest") || $0.contains(".xctest/") }
    }
}

private enum StorageBookmark {
    static let key = "MoneyMap.selectedBudgetFolderBookmark"
}

enum BudgetStorageError: LocalizedError {
    case unavailableFolder
    case missingBudget
    case busyStore
    case invalidBudget
    case notOpened(String)
    case changedDuringSwitch
    case staleCopy(String)

    var errorDescription: String? {
        switch self {
        case .unavailableFolder: return "Nie można otworzyć wybranego folderu. Wskaż go ponownie."
        case .missingBudget: return "W wybranym folderze nie ma pliku budget.json. Sprawdź iCloud Drive i ponów odczyt."
        case .busyStore: return "Najpierw rozwiąż problem z bieżącym plikiem budżetu."
        case .invalidBudget: return "Wybrany plik budget.json nie jest poprawnym budżetem."
        case .notOpened(let reason): return reason
        case .changedDuringSwitch: return "Budżet zmienił się podczas przełączania. Pozostał w dotychczasowym miejscu; wybierz folder ponownie po zapisaniu zmian."
        case .staleCopy(let path): return "Nie udało się usunąć niedokończonej kopii w \(path). Sprawdź plik przed ponownym wyborem folderu."
        }
    }
}

final class ScopedBudgetFolder {
    let url: URL
    private let didStartAccess: Bool

    init(url: URL) {
        self.url = url
        didStartAccess = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if didStartAccess { url.stopAccessingSecurityScopedResource() }
    }

    static func remembered() throws -> ScopedBudgetFolder? {
        guard let data = UserDefaults.standard.data(forKey: StorageBookmark.key) else { return nil }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale { try remember(url) }
        return ScopedBudgetFolder(url: url)
    }

    static func remember(_ url: URL) throws {
        let data = try url.bookmarkData(options: [.withSecurityScope],
                                        includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: StorageBookmark.key)
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: StorageBookmark.key)
    }
}

enum BudgetFileIO {
    static func sameContents(_ first: Data?, _ second: Data?) -> Bool {
        if first == second { return true }
        guard let first, let second,
              let firstJSON = try? JSONSerialization.jsonObject(with: first, options: .fragmentsAllowed),
              let secondJSON = try? JSONSerialization.jsonObject(with: second, options: .fragmentsAllowed),
              let canonicalFirst = try? JSONSerialization.data(withJSONObject: firstJSON,
                                                               options: [.sortedKeys, .fragmentsAllowed]),
              let canonicalSecond = try? JSONSerialization.data(withJSONObject: secondJSON,
                                                                options: [.sortedKeys, .fragmentsAllowed]) else {
            return false
        }
        return canonicalFirst == canonicalSecond
    }

    static func removeIfMatches(_ url: URL, expected: Data) throws -> Bool {
        var coordinationError: NSError?
        var operationError: Error?
        var removed = false
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting,
                                       error: &coordinationError) { writableURL in
            do {
                guard FileManager.default.fileExists(atPath: writableURL.path),
                      try Data(contentsOf: writableURL) == expected else { return }
                try FileManager.default.removeItem(at: writableURL)
                removed = true
            } catch { operationError = error }
        }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
        return removed
    }

    static func read(_ url: URL, coordinated: Bool) throws -> Data {
        guard coordinated else { return try Data(contentsOf: url) }
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readableURL in
            result = Result { try Data(contentsOf: readableURL) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw BudgetStorageError.unavailableFolder }
        return try result.get()
    }

    static func backUpMigration(_ data: Data, named name: String, in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory.appendingPathComponent("\(name).json")
        if let existing = try? Data(contentsOf: url) {
            if existing == data { return }
            url = directory.appendingPathComponent("\(name)-\(UUID().uuidString).json")
        }
        try data.write(to: url, options: .withoutOverwriting)
    }

    static let dailyBackupLimit = 30

    /// Keeps the budget as it was before the first save of the day in `backups/<prefix>yyyy-MM-dd.json`
    /// and removes the oldest such files over the limit. Never touches files with other names.
    static func keepDailyBackup(_ data: Data, prefix: String, on date: Date, in directory: URL) throws {
        let folder = directory.appendingPathComponent("backups", isDirectory: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        let url = folder.appendingPathComponent("\(prefix)\(formatter.string(from: date)).json")
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        let pattern = "^\(NSRegularExpression.escapedPattern(for: prefix))[0-9]{4}-[0-9]{2}-[0-9]{2}\\.json$"
        let kept = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.range(of: pattern, options: .regularExpression) != nil }.sorted()
        for name in kept.dropLast(dailyBackupLimit) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// `rotatesBackup` is false for automatic saves (such as quotes), so that the previous-version
    /// backup keeps the state from before the user's last change.
    static func write(_ data: Data, to url: URL, coordinated: Bool,
                      localBackupDirectory: URL, rotatesBackup: Bool = true,
                      validateCurrent: @escaping (Data?) throws -> Void) throws {
        let operation: (URL) throws -> Void = { writableURL in
            let existing = FileManager.default.fileExists(atPath: writableURL.path)
                ? try Data(contentsOf: writableURL) : nil
            try validateCurrent(existing)
            if let existing {
                // An extra copy: when it fails, the user's change is still saved.
                try? keepDailyBackup(existing, prefix: coordinated ? "budget-icloud-" : "budget-",
                                     on: Date(), in: localBackupDirectory)
                if rotatesBackup {
                    let backup = coordinated
                        ? localBackupDirectory.appendingPathComponent("budget-icloud-previous.json")
                        : writableURL.deletingLastPathComponent().appendingPathComponent("budget-previous.json")
                    try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try existing.write(to: backup, options: .atomic)
                }
            }
            try data.write(to: writableURL, options: .atomic)
        }
        guard coordinated else { try operation(url); return }
        var coordinationError: NSError?
        var operationError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing,
                                       error: &coordinationError) { writableURL in
            do { try operation(writableURL) } catch { operationError = error }
        }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
    }
}
