import Foundation
import SwiftUI

private enum BudgetPersistenceError: LocalizedError {
    case changedOnDisk

    var errorDescription: String? {
        "Plik budżetu zmienił się na dysku. Zachowano obecną wersję i nie nadpisano jej oczekującą zmianą."
    }
}

private enum BudgetLoadError: LocalizedError {
    case missingSeed

    var errorDescription: String? {
        "Nie znaleziono pliku seed.json we wskazanym katalogu danych. Popraw katalog i ponów odczyt."
    }
}

@MainActor
final class BudgetStore: ObservableObject {
    private static func resourceURL(_ name: String, directory: URL?) -> URL? {
        if let directory {
            let localURL = directory.appendingPathComponent("\(name).json")
            return FileManager.default.fileExists(atPath: localURL.path) ? localURL : nil
        }
        return Bundle.module.url(forResource: name, withExtension: "json")
    }

    private static var placeholderFile: MoneyMapFile {
        MoneyMapFile(personal: BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:]))
    }

    static let activeContextKey = "MoneyMap.activeContextID"

    @Published private(set) var file: MoneyMapFile {
        didSet {
            documentRevision &+= 1
            // A rollback or reload can drop the active context; never point at a missing one.
            // Remember the fallback too, so this Mac never keeps an id the file does not have.
            if file.context(id: activeContextID) == nil {
                activeContextID = FinanceContext.personalID
                preferences.set(FinanceContext.personalID, forKey: Self.activeContextKey)
                resetContextTransientState()
            }
        }
    }
    @Published private(set) var activeContextID = FinanceContext.personalID
    var document: BudgetDocument {
        get { file[document: activeContextID] ?? file.personal }
        set { file[document: activeContextID] = newValue }
    }
    /// Changes the document of the given context; false (and no change) for an unknown context
    /// or when `change` reports that nothing changed. Lives here because `file` is settable only in this file.
    @discardableResult
    func updateDocument(in contextID: String, _ change: (inout BudgetDocument) -> Bool) -> Bool {
        guard var document = file[document: contextID], change(&document) else { return false }
        file[document: contextID] = document
        return true
    }
    @Published var errorMessage: String?
    @Published private(set) var isLoadBlocked = false
    @Published private(set) var isLoading = false
    @Published private(set) var hasPendingSave = false
    @Published private(set) var isSaving = false
    @Published private(set) var pendingRecoveryPath: String?
    @Published var isRefreshingGoldPrice = false
    @Published var goldPriceError: String?
    @Published var isRefreshingSilverPrice = false
    @Published var silverPriceError: String?
    @Published var isRefreshingCashQuotes = false
    @Published var cashQuoteError: String?
    @Published var refreshingCryptoIDs: Set<String> = []
    @Published var cryptoPriceErrors: [String: String] = [:]
    @Published var isRefreshingStockPrices = false
    @Published var stockPriceProgress: String?
    @Published var stockPriceErrors: [String: String] = [:]
    @Published var refreshingInvestmentIncomeRateIDs: Set<String> = []
    @Published var investmentIncomeRateErrors: [String: String] = [:]
    @Published var priceWatchErrors: [String: String] = [:]
    @Published var isCheckingPriceWatches = false
    @Published var priceWatchLastChecked: Date?
    @Published var priceAlertAuthorization: PriceAlertAuthorization = .unknown
    @Published var priceAlertTestResult: String?
    let priceAlertNotifier: any PriceAlertNotifying
    var priceWatchTask: Task<Void, Never>?
    var priceWatchWakeObserver: NSObjectProtocol?
    var priceWatchSleep: (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    var priceWatchClock: () -> Date = Date.init
    /// The month (`yyyy-MM`) a new context starts with.
    var monthProvider: () -> String = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: Date())
    }
    let preferences: UserDefaults

    private var fileURL: URL
    private var scopedFolder: ScopedBudgetFolder?
    private let privateDataDirectory: URL?
    private let localBackupDirectory: URL
    private let localBudgetURL: URL
    private var storageBookmarkFailed = false
    private var migrationPending = false
    var budgetFilePath: String { fileURL.path }
    var usesSelectedFolder: Bool { scopedFolder != nil }
    var hasLocalBudget: Bool { FileManager.default.fileExists(atPath: localBudgetURL.path) }
    private var lastSavedFile: MoneyMapFile?
    private var lastSavedData: Data?
    private var pendingFile: MoneyMapFile?
    /// Whether the waiting save contains a change made by the user; see `save(rotatesBackup:)`.
    private var pendingRotatesBackup = false
    /// Original bytes of a legacy file that must be backed up before the first format-2 write.
    private var pendingContextsBackup: Data?
    private var remoteSaveTask: Task<Void, Never>?
    private var selectedLoadTask: Task<Void, Never>?
    private var remoteSaveCount = 0
    private var documentRevision = 0
    let goldPriceClient: any GoldPriceFetching
    let silverPriceClient: any SilverPriceFetching
    let cryptoPriceClient: any CryptoPriceFetching
    let stockMarketPriceClient: any StockMarketPriceFetching
    let stockFXRateClient: any StockFXRateFetching
    /// Revisions per context (and item) discard a download when its data changed meanwhile;
    /// refreshes in different contexts never discard each other.
    var stockPriceRevisions: [ContextScopedID: Int] = [:]
    /// In-flight dividend downloads and the time of the last failed one, per instrument in a context.
    var dividendRefreshTasks: [ContextScopedID: Task<Void, Never>] = [:]
    var dividendFailures: [ContextScopedID: Date] = [:]
    /// Price refreshes in flight per context; the published refreshing flags show only the active one.
    var goldRefreshContextIDs: Set<String> = []
    var silverRefreshContextIDs: Set<String> = []
    var stockRefreshContextIDs: Set<String> = []
    var cashRefreshContextIDs: Set<String> = []
    var investmentIncomeRateRequests: Set<ContextScopedID> = []
    var attemptedAutomaticGoldPrice = false
    var attemptedAutomaticSilverPrice = false
    var goldPriceRevisions: [String: Int] = [:]
    var silverPriceRevisions: [String: Int] = [:]
    var cryptoPriceRevisions: [ContextScopedID: Int] = [:]
    var attemptedAutomaticCryptoIDs: Set<String> = []
    var activeCryptoRequests: [ContextScopedID: Int] = [:]

    init(fileURL: URL? = nil, goldPriceClient: any GoldPriceFetching = NBPGoldPriceClient(),
         silverPriceClient: any SilverPriceFetching = SilverSpotClient(),
         cryptoPriceClient: any CryptoPriceFetching = CoinbaseCryptoPriceClient(),
         stockMarketPriceClient: any StockMarketPriceFetching = YahooStockMarketPriceClient(),
         stockFXRateClient: any StockFXRateFetching = NBPStockFXClient(),
         privateDataDirectory: URL? = nil, scopedFolder: ScopedBudgetFolder? = nil,
         localBackupDirectory: URL? = nil, localBudgetURL: URL? = nil,
         defaultBudgetURL: URL? = nil, preloadedData: Data? = nil,
         priceAlertNotifier: (any PriceAlertNotifying)? = nil,
         preferences: UserDefaults = .standard) {
        self.preferences = preferences
        self.priceAlertNotifier = priceAlertNotifier ?? SystemPriceAlertNotifier()
        self.goldPriceClient = goldPriceClient
        self.silverPriceClient = silverPriceClient
        self.cryptoPriceClient = cryptoPriceClient
        self.stockMarketPriceClient = stockMarketPriceClient
        self.stockFXRateClient = stockFXRateClient
        let configuredDirectory = AppDataLocation.value(of: "MONEYMAP_PRIVATE_DATA_DIR",
                                                          in: ProcessInfo.processInfo.environment)
        self.privateDataDirectory = privateDataDirectory ?? configuredDirectory.map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
        let base = AppDataLocation.directory
        self.localBudgetURL = localBudgetURL ?? defaultBudgetURL ?? fileURL
            ?? base.appendingPathComponent("budget.json")
        self.localBackupDirectory = localBackupDirectory ?? fileURL?.deletingLastPathComponent() ?? base
        var storageError: Error?
        var selectedFolder = scopedFolder
        if fileURL == nil && selectedFolder == nil {
            do { selectedFolder = try ScopedBudgetFolder.remembered() }
            catch { storageError = error }
        }
        self.scopedFolder = selectedFolder
        self.storageBookmarkFailed = storageError != nil
        self.fileURL = fileURL ?? selectedFolder?.url.appendingPathComponent("budget.json")
            ?? defaultBudgetURL
            ?? base.appendingPathComponent("budget.json")
        if fileURL == nil && selectedFolder != nil && storageError == nil {
            file = Self.placeholderFile
            isLoading = true
            selectedLoadTask = Task { await loadSelectedBudget() }
            return
        }
        let existingFile = preloadedData != nil || FileManager.default.fileExists(atPath: self.fileURL.path)
        var importedGold = false
        var addedSilver = false
        var migratedAllocations = false
        var migratedStockCatalog = false
        var migratedStockQuantity = false
        var repairedNationalGridPenceQuote = false
        var importedInvestmentIncome = false
        var migratedContexts = false
        var originalFile: MoneyMapFile?
        var originalData: Data?
        do {
            if let storageError { throw storageError }
            if selectedFolder != nil && !existingFile { throw BudgetStorageError.missingBudget }
            let url: URL
            if existingFile {
                url = self.fileURL
            } else if let seedURL = Self.resourceURL("seed", directory: self.privateDataDirectory) {
                url = seedURL
            } else {
                throw BudgetLoadError.missingSeed
            }
            let sourceData = try preloadedData ?? BudgetFileIO.read(url, coordinated: selectedFolder != nil && existingFile)
            originalData = existingFile ? sourceData : nil
            migratedStockQuantity = existingFile && sourceData.range(of: Data("\"quantityTenThousandthShares\"".utf8)) != nil
            let decoded = try MoneyMapFile.decode(from: sourceData)
            var loadedFile = decoded.file
            loadedFile.initializeBusinessMetalsIfNeeded()
            var loaded = loadedFile.personal
            if !existingFile && loaded.months.isEmpty {
                let monthFormatter = DateFormatter()
                monthFormatter.locale = Locale(identifier: "en_US_POSIX")
                monthFormatter.dateFormat = "yyyy-MM"
                loaded.months = [monthFormatter.string(from: Date())]
            }
            loadedFile.personal = loaded
            originalFile = loadedFile
            loaded.migrateLegacyIncome()
            var importErrors: [String] = []
            if let goldURL = Self.resourceURL("gold", directory: self.privateDataDirectory) {
                do {
                    let source = try JSONDecoder().decode(GoldPortfolio.self, from: Data(contentsOf: goldURL))
                    importedGold = loaded.importGoldIfNeeded(source) && existingFile
                } catch {
                    importErrors.append("Nie udało się wczytać danych złota: \(error.localizedDescription)")
                }
            }
            addedSilver = loaded.initializeSilverIfNeeded() && existingFile
            let migratedGold = loaded.gold?.migrateAllocationsIfNeeded() ?? false
            let migratedSilver = loaded.silver?.migrateAllocationsIfNeeded() ?? false
            migratedAllocations = (migratedGold || migratedSilver) && existingFile
            migratedStockCatalog = loaded.migrateStockCatalogIfNeeded() && existingFile
            repairedNationalGridPenceQuote = loaded.repairNationalGridPenceQuoteIfNeeded() && existingFile
            if let incomeURL = Self.resourceURL("investment-income", directory: self.privateDataDirectory) {
                do {
                    let source = try JSONDecoder().decode([InvestmentIncome].self, from: Data(contentsOf: incomeURL))
                    guard source.allSatisfy(\.isValid) else {
                        throw CocoaError(.coderReadCorrupt)
                    }
                    importedInvestmentIncome = loaded.importInvestmentIncomeIfNeeded(source) && existingFile
                } catch {
                    importErrors.append("Nie udało się wczytać historii wpływów z inwestycji: \(error.localizedDescription)")
                }
            }
            loadedFile.personal = loaded
            file = loadedFile
            lastSavedFile = existingFile ? originalFile : loadedFile
            lastSavedData = originalData
            migratedContexts = decoded.wasLegacy && existingFile
            errorMessage = importErrors.isEmpty ? nil : importErrors.joined(separator: " ")
            resolveRememberedContext()
        } catch {
            file = Self.placeholderFile
            isLoadBlocked = true
            errorMessage = "Nie udało się otworzyć budżetu: \(error.localizedDescription)"
        }
        if importedGold || addedSilver || migratedAllocations || migratedStockCatalog || migratedStockQuantity || repairedNationalGridPenceQuote || importedInvestmentIncome || migratedContexts {
            // The first format-2 write happens only after save() has backed up these bytes.
            if migratedContexts { pendingContextsBackup = originalData }
            if selectedFolder != nil {
                migrationPending = true
                return
            }
            do {
                for (needed, name) in [(importedGold, "budget-before-gold-import.json"),
                                       (addedSilver, "budget-before-silver-addition.json"),
                                       (migratedAllocations, "budget-before-metal-allocation.json"),
                                       (migratedStockCatalog, "budget-before-stock-catalog.json"),
                                       (migratedStockQuantity, "budget-before-stock-quantity-precision.json"),
                                       (repairedNationalGridPenceQuote, "budget-before-ng-pence-fix.json"),
                                       (importedInvestmentIncome, "budget-before-investment-income-import.json")] where needed {
                    let backupURL = self.fileURL.deletingLastPathComponent().appendingPathComponent(name)
                    if !FileManager.default.fileExists(atPath: backupURL.path) {
                        try FileManager.default.copyItem(at: self.fileURL, to: backupURL)
                    }
                }
                let importMessage = errorMessage
                save()
                if hasPendingSave, let importMessage {
                    errorMessage = [importMessage, errorMessage].compactMap { $0 }.joined(separator: " ")
                }
            } catch {
                errorMessage = "Nie udało się zachować kopii budżetu przed importem danych: \(error.localizedDescription)"
            }
        }
    }

    func useBudgetFolder(_ folderURL: URL, rememberSelection: Bool = true,
                         didPrepareSelection: (() -> Void)? = nil) async throws {
        guard !hasPendingSave && !isSaving && !isLoading else { throw BudgetStorageError.busyStore }
        let folder = ScopedBudgetFolder(url: folderURL)
        let target = folder.url.appendingPathComponent("budget.json")
        if target.standardizedFileURL == fileURL.standardizedFileURL && !isLoadBlocked { return }
        isLoading = true
        defer { isLoading = false }
        let currentURL = fileURL
        let revision = documentRevision
        let currentIsRemote = scopedFolder != nil
        let currentFile = try JSONEncoder().encode(file)
        let backupDirectory = localBackupDirectory
        let wasBlocked = isLoadBlocked
        let selection = try await Task.detached { () -> (data: Data, created: Bool) in
            guard FileManager.default.fileExists(atPath: folderURL.path) else {
                throw BudgetStorageError.unavailableFolder
            }
            if FileManager.default.fileExists(atPath: target.path) {
                return (try BudgetFileIO.read(target, coordinated: true), false)
            }
            guard !wasBlocked else { throw BudgetStorageError.busyStore }
            let source = FileManager.default.fileExists(atPath: currentURL.path)
                ? try BudgetFileIO.read(currentURL, coordinated: currentIsRemote)
                : currentFile
            try BudgetFileIO.write(source, to: target, coordinated: true,
                                   localBackupDirectory: backupDirectory) { existing in
                guard existing == nil else { throw BudgetPersistenceError.changedOnDisk }
            }
            let observed = try BudgetFileIO.read(target, coordinated: true)
            guard observed == source else { throw BudgetStorageError.staleCopy(target.path) }
            return (source, true)
        }.value
        didPrepareSelection?()
        if hasPendingSave || isSaving || documentRevision != revision ||
            fileURL.standardizedFileURL != currentURL.standardizedFileURL {
            if selection.created {
                let expected = selection.data
                let removed = (try? await Task.detached {
                    try BudgetFileIO.removeIfMatches(target, expected: expected)
                }.value) ?? false
                if !removed { throw BudgetStorageError.staleCopy(target.path) }
            }
            throw BudgetStorageError.changedDuringSwitch
        }
        let data = selection.data
        guard (try? MoneyMapFile.decode(from: data)) != nil else {
            throw BudgetStorageError.invalidBudget
        }
        let reloaded = BudgetStore(fileURL: target, goldPriceClient: goldPriceClient,
            silverPriceClient: silverPriceClient, cryptoPriceClient: cryptoPriceClient,
            stockMarketPriceClient: stockMarketPriceClient, stockFXRateClient: stockFXRateClient,
            privateDataDirectory: privateDataDirectory, scopedFolder: folder,
            localBackupDirectory: localBackupDirectory, localBudgetURL: localBudgetURL,
            preloadedData: data, preferences: preferences)
        guard !reloaded.isLoadBlocked, !reloaded.hasPendingSave else {
            throw BudgetStorageError.invalidBudget
        }
        if rememberSelection { try ScopedBudgetFolder.remember(folder.url) }
        fileURL = target
        scopedFolder = folder
        adopt(reloaded)
        isLoading = false
        if reloaded.migrationPending { save() }
    }

    func useLocalBudget() throws {
        guard !hasPendingSave && !isSaving && !isLoading else { throw BudgetStorageError.busyStore }
        let local = localBudgetURL
        guard FileManager.default.fileExists(atPath: local.path) else { throw BudgetStorageError.missingBudget }
        let reloaded = BudgetStore(fileURL: local, goldPriceClient: goldPriceClient,
            silverPriceClient: silverPriceClient, cryptoPriceClient: cryptoPriceClient,
            stockMarketPriceClient: stockMarketPriceClient, stockFXRateClient: stockFXRateClient,
            privateDataDirectory: privateDataDirectory, localBackupDirectory: localBackupDirectory,
            localBudgetURL: localBudgetURL, preferences: preferences)
        guard !reloaded.isLoadBlocked, !reloaded.hasPendingSave else {
            throw BudgetStorageError.invalidBudget
        }
        ScopedBudgetFolder.forget()
        fileURL = local
        scopedFolder = nil
        adopt(reloaded)
    }

    private func adopt(_ reloaded: BudgetStore) {
        storageBookmarkFailed = false
        file = reloaded.file
        lastSavedFile = reloaded.lastSavedFile
        lastSavedData = reloaded.lastSavedData
        pendingContextsBackup = reloaded.pendingContextsBackup
        pendingFile = nil
        hasPendingSave = false
        pendingRecoveryPath = nil
        isLoadBlocked = false
        errorMessage = reloaded.errorMessage
        resolveRememberedContext()
    }

    private func loadSelectedBudget(discardPendingSave: Bool = false) async {
        guard let folder = scopedFolder else { return }
        isLoading = true
        let target = fileURL
        let revision = documentRevision
        do {
            let data = try await Task.detached {
                try BudgetFileIO.read(target, coordinated: true)
            }.value
            guard (discardPendingSave || !hasPendingSave), !isSaving,
                  documentRevision == revision else {
                throw BudgetStorageError.changedDuringSwitch
            }
            let reloaded = BudgetStore(fileURL: target, goldPriceClient: goldPriceClient,
                silverPriceClient: silverPriceClient, cryptoPriceClient: cryptoPriceClient,
                stockMarketPriceClient: stockMarketPriceClient, stockFXRateClient: stockFXRateClient,
                privateDataDirectory: privateDataDirectory, scopedFolder: folder,
                localBackupDirectory: localBackupDirectory, localBudgetURL: localBudgetURL,
                preloadedData: data, preferences: preferences)
            guard !reloaded.isLoadBlocked, !reloaded.hasPendingSave else {
                throw BudgetStorageError.invalidBudget
            }
            adopt(reloaded)
            isLoading = false
            if reloaded.migrationPending { save() }
        } catch {
            if !hasPendingSave {
                isLoadBlocked = true
            }
            errorMessage = "Nie udało się otworzyć budżetu w wybranym folderze: \(error.localizedDescription)"
        }
        isLoading = false
    }

    /// Pass `rotatesBackup: false` when the app itself changed the data (quotes, alerts), not the user.
    func save(rotatesBackup: Bool = true) {
        guard !isLoadBlocked else { return }
        if isLoading {
            pendingRotatesBackup = rotatesBackup || (hasPendingSave && pendingRotatesBackup)
            pendingFile = file
            hasPendingSave = true
            errorMessage = "Budżet zmienił się podczas przełączania folderu. Ponów zapis po zakończeniu operacji."
            return
        }
        guard pendingFile == nil else {
            if let lastSavedFile { file = lastSavedFile }
            return
        }
        if let legacyData = pendingContextsBackup {
            do {
                try BudgetFileIO.backUpMigration(legacyData, named: "budget-before-contexts", in: localBackupDirectory)
                pendingContextsBackup = nil
            } catch {
                pendingFile = file
                pendingRotatesBackup = rotatesBackup
                hasPendingSave = true
                if let lastSavedFile { file = lastSavedFile }
                errorMessage = "Nie udało się zachować kopii budżetu przed zmianą formatu pliku, więc zmian nie zapisano: \(error.localizedDescription)"
                return
            }
        }
        if scopedFolder != nil {
            document.pruneOwnershipAssignments()
            let snapshot = file
            let previous = remoteSaveTask
            let target = fileURL
            let backupDirectory = localBackupDirectory
            remoteSaveCount += 1
            isSaving = true
            remoteSaveTask = Task { [weak self] in
                await previous?.value
                await self?.persistRemote(snapshot, target: target, backupDirectory: backupDirectory,
                                          rotatesBackup: rotatesBackup)
            }
            return
        }
        do {
            document.pruneOwnershipAssignments()
            guard scopedFolder == nil || FileManager.default.fileExists(atPath: fileURL.deletingLastPathComponent().path)
            else { throw BudgetStorageError.unavailableFolder }
            if scopedFolder == nil {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            let data = try JSONEncoder().encode(file)
            let backupNames = migrationBackupNames(for: file)
            try BudgetFileIO.write(data, to: fileURL, coordinated: scopedFolder != nil,
                                   localBackupDirectory: localBackupDirectory,
                                   rotatesBackup: rotatesBackup) { [self] currentData in
                guard BudgetFileIO.sameContents(currentData, lastSavedData) else {
                    if pendingRecoveryPath == nil {
                        let recoveryDirectory = scopedFolder == nil ? fileURL.deletingLastPathComponent() :
                            localBackupDirectory
                        try? FileManager.default.createDirectory(at: recoveryDirectory, withIntermediateDirectories: true)
                        let recoveryURL = recoveryDirectory.appendingPathComponent(
                            "budget-conflict-\(UUID().uuidString).json")
                        if (try? data.write(to: recoveryURL, options: .atomic)) != nil {
                            pendingRecoveryPath = recoveryURL.path
                        }
                    }
                    throw BudgetPersistenceError.changedOnDisk
                }
                if let currentData {
                    for name in backupNames {
                        try BudgetFileIO.backUpMigration(currentData, named: name, in: localBackupDirectory)
                    }
                }
            }
            lastSavedFile = file
            lastSavedData = data
            hasPendingSave = false
            pendingRecoveryPath = nil
            errorMessage = nil
        } catch {
            pendingFile = file
            pendingRotatesBackup = rotatesBackup
            hasPendingSave = true
            if let lastSavedFile { file = lastSavedFile }
            errorMessage = "Nie udało się zapisać zmian: \(error.localizedDescription)"
        }
    }

    private func persistRemote(_ snapshot: MoneyMapFile, target: URL,
                               backupDirectory: URL, rotatesBackup: Bool) async {
        defer {
            remoteSaveCount -= 1
            isSaving = remoteSaveCount > 0
        }
        guard !hasPendingSave else {
            // An earlier save failed; the waiting file already contains this change too.
            pendingRotatesBackup = pendingRotatesBackup || rotatesBackup
            return
        }
        do {
            let data = try JSONEncoder().encode(snapshot)
            let expected = lastSavedData
            let backupNames = migrationBackupNames(for: snapshot)
            try await Task.detached {
                try BudgetFileIO.write(data, to: target, coordinated: true,
                                       localBackupDirectory: backupDirectory,
                                       rotatesBackup: rotatesBackup) { currentData in
                    guard BudgetFileIO.sameContents(currentData, expected) else {
                        throw BudgetPersistenceError.changedOnDisk
                    }
                    if let currentData {
                        for name in backupNames {
                            try BudgetFileIO.backUpMigration(currentData, named: name, in: backupDirectory)
                        }
                    }
                }
            }.value
            lastSavedFile = snapshot
            lastSavedData = data
            hasPendingSave = false
            pendingRecoveryPath = nil
            errorMessage = nil
        } catch {
            pendingFile = file
            pendingRotatesBackup = rotatesBackup
            hasPendingSave = true
            if let lastSavedFile { file = lastSavedFile }
            let recoveryURL = localBackupDirectory.appendingPathComponent(
                "budget-conflict-\(UUID().uuidString).json")
            if let pendingFile, let recovery = try? JSONEncoder().encode(pendingFile),
               (try? recovery.write(to: recoveryURL, options: .atomic)) != nil {
                pendingRecoveryPath = recoveryURL.path
            }
            errorMessage = "Nie udało się zapisać zmian: \(error.localizedDescription)"
        }
    }

    private func migrationBackupNames(for snapshot: MoneyMapFile) -> [String] {
        guard let previousVersion = lastSavedFile?.formatVersion else { return [] }
        let migrations = [
            (MoneyMapFile.companySharesFormatVersion, "budget-before-company-shares"),
            (MoneyMapFile.companyValuationFormatVersion, "budget-before-company-valuation"),
            (MoneyMapFile.taxesFormatVersion, "budget-before-taxes"),
            (MoneyMapFile.cashReportFormatVersion, "budget-before-cash-report")
        ]
        return migrations.compactMap { version, name in
            previousVersion < version && snapshot.formatVersion >= version ? name : nil
        }
    }

    func waitForRemoteSaves() async {
        await remoteSaveTask?.value
    }

    func waitForSelectedBudgetLoad() async {
        await selectedLoadTask?.value
    }

    func retryPendingSave() {
        guard let pendingFile, !isLoadBlocked else { return }
        self.pendingFile = nil
        hasPendingSave = false
        file = pendingFile
        save(rotatesBackup: pendingRotatesBackup)
    }

    func discardPendingSave() {
        guard hasPendingSave else { return }
        if pendingRecoveryPath != nil {
            reloadCurrentBudget()
            return
        }
        pendingFile = nil
        hasPendingSave = false
        pendingRecoveryPath = nil
        errorMessage = nil
    }

    private func reloadCurrentBudget() {
        if scopedFolder != nil {
            selectedLoadTask = Task { await loadSelectedBudget(discardPendingSave: true) }
            return
        }
        let reloaded = BudgetStore(fileURL: fileURL, goldPriceClient: goldPriceClient,
            silverPriceClient: silverPriceClient, cryptoPriceClient: cryptoPriceClient,
            stockMarketPriceClient: stockMarketPriceClient, stockFXRateClient: stockFXRateClient,
            privateDataDirectory: privateDataDirectory, scopedFolder: scopedFolder,
            localBackupDirectory: localBackupDirectory, localBudgetURL: localBudgetURL, preferences: preferences)
        guard !reloaded.isLoadBlocked, !reloaded.hasPendingSave else {
            errorMessage = reloaded.errorMessage
            return
        }
        file = reloaded.file
        lastSavedFile = reloaded.lastSavedFile
        lastSavedData = reloaded.lastSavedData
        pendingContextsBackup = reloaded.pendingContextsBackup
        pendingFile = nil
        hasPendingSave = false
        pendingRecoveryPath = nil
        errorMessage = reloaded.errorMessage
        resolveRememberedContext()
    }

    /// Applies a change to the context list in memory; the caller saves it. Returns whether anything changed.
    func changeContexts(_ change: (inout MoneyMapFile) -> Bool) -> Bool {
        var updated = file
        guard change(&updated) else { return false }
        file = updated
        return true
    }

    /// Makes `id` the active context and remembers it on this Mac. Ignores ids missing from the file.
    func applyActiveContext(_ id: String) {
        guard file.context(id: id) != nil else { return }
        activeContextID = id
        preferences.set(id, forKey: Self.activeContextKey)
    }

    /// Activates the context remembered on this Mac, or the personal one when the file no longer has it.
    private func resolveRememberedContext() {
        let remembered = preferences.string(forKey: Self.activeContextKey)
        activeContextID = remembered.flatMap { file.context(id: $0)?.id } ?? FinanceContext.personalID
    }

    func retryLoad() {
        guard isLoadBlocked else { return }
        if storageBookmarkFailed {
            do {
                guard let folder = try ScopedBudgetFolder.remembered() else {
                    throw BudgetStorageError.unavailableFolder
                }
                scopedFolder = folder
                fileURL = folder.url.appendingPathComponent("budget.json")
                storageBookmarkFailed = false
            } catch {
                errorMessage = "Nie udało się otworzyć wybranego folderu: \(error.localizedDescription)"
                return
            }
        }
        if scopedFolder != nil {
            selectedLoadTask = Task { await loadSelectedBudget() }
            return
        }
        let reloaded = BudgetStore(fileURL: fileURL, goldPriceClient: goldPriceClient,
            silverPriceClient: silverPriceClient, cryptoPriceClient: cryptoPriceClient,
            stockMarketPriceClient: stockMarketPriceClient, stockFXRateClient: stockFXRateClient,
            privateDataDirectory: privateDataDirectory, scopedFolder: scopedFolder,
            localBackupDirectory: localBackupDirectory, localBudgetURL: localBudgetURL, preferences: preferences)
        guard !reloaded.isLoadBlocked, !reloaded.hasPendingSave else {
            errorMessage = reloaded.errorMessage
            return
        }
        file = reloaded.file
        lastSavedFile = reloaded.lastSavedFile
        lastSavedData = reloaded.lastSavedData
        pendingContextsBackup = reloaded.pendingContextsBackup
        isLoadBlocked = false
        errorMessage = reloaded.errorMessage
        resolveRememberedContext()
    }
}
