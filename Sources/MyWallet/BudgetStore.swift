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

    @Published var document: BudgetDocument
    @Published var errorMessage: String?
    @Published private(set) var isLoadBlocked = false
    @Published private(set) var hasPendingSave = false
    @Published private(set) var pendingRecoveryPath: String?
    @Published var isRefreshingGoldPrice = false
    @Published var goldPriceError: String?
    @Published var isRefreshingSilverPrice = false
    @Published var silverPriceError: String?
    @Published var refreshingCryptoIDs: Set<String> = []
    @Published var cryptoPriceErrors: [String: String] = [:]
    @Published var isRefreshingStockPrices = false
    @Published var stockPriceProgress: String?
    @Published var stockPriceErrors: [String: String] = [:]
    @Published var refreshingInvestmentIncomeRateIDs: Set<String> = []
    @Published var investmentIncomeRateErrors: [String: String] = [:]

    private let fileURL: URL
    private let privateDataDirectory: URL?
    var budgetFilePath: String { fileURL.path }
    private var lastSavedDocument: BudgetDocument?
    private var lastSavedData: Data?
    private var pendingDocument: BudgetDocument?
    let goldPriceClient: any GoldPriceFetching
    let silverPriceClient: any SilverPriceFetching
    let cryptoPriceClient: any CryptoPriceFetching
    let stockMarketPriceClient: any StockMarketPriceFetching
    let stockFXRateClient: any StockFXRateFetching
    var stockPriceRevisions: [String: Int] = [:]
    var attemptedAutomaticGoldPrice = false
    var attemptedAutomaticSilverPrice = false
    var goldPriceRevision = 0
    var silverPriceRevision = 0
    var cryptoPriceRevisions: [String: Int] = [:]
    var attemptedAutomaticCryptoIDs: Set<String> = []
    var activeCryptoRequests: [String: Int] = [:]

    init(fileURL: URL? = nil, goldPriceClient: any GoldPriceFetching = NBPGoldPriceClient(),
         silverPriceClient: any SilverPriceFetching = SilverSpotClient(),
         cryptoPriceClient: any CryptoPriceFetching = CoinbaseCryptoPriceClient(),
         stockMarketPriceClient: any StockMarketPriceFetching = YahooStockMarketPriceClient(),
         stockFXRateClient: any StockFXRateFetching = NBPStockFXClient(),
         privateDataDirectory: URL? = nil) {
        self.goldPriceClient = goldPriceClient
        self.silverPriceClient = silverPriceClient
        self.cryptoPriceClient = cryptoPriceClient
        self.stockMarketPriceClient = stockMarketPriceClient
        self.stockFXRateClient = stockFXRateClient
        let configuredDirectory = ProcessInfo.processInfo.environment["MYWALLET_PRIVATE_DATA_DIR"]
        self.privateDataDirectory = privateDataDirectory ?? configuredDirectory.flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MyWallet", isDirectory: true)
        self.fileURL = fileURL ?? base.appendingPathComponent("budget.json")
        let existingFile = FileManager.default.fileExists(atPath: self.fileURL.path)
        var importedGold = false
        var addedSilver = false
        var migratedAllocations = false
        var migratedStockCatalog = false
        var migratedStockQuantity = false
        var repairedNationalGridPenceQuote = false
        var importedInvestmentIncome = false
        var originalDocument: BudgetDocument?
        var originalData: Data?
        do {
            let url: URL
            if existingFile {
                url = self.fileURL
            } else if let seedURL = Self.resourceURL("seed", directory: self.privateDataDirectory) {
                url = seedURL
            } else {
                throw BudgetLoadError.missingSeed
            }
            let sourceData = try Data(contentsOf: url)
            originalData = existingFile ? sourceData : nil
            migratedStockQuantity = existingFile && sourceData.range(of: Data("\"quantityTenThousandthShares\"".utf8)) != nil
            var loaded = try JSONDecoder().decode(BudgetDocument.self, from: sourceData)
            if !existingFile && loaded.months.isEmpty {
                let monthFormatter = DateFormatter()
                monthFormatter.locale = Locale(identifier: "en_US_POSIX")
                monthFormatter.dateFormat = "yyyy-MM"
                loaded.months = [monthFormatter.string(from: Date())]
            }
            originalDocument = loaded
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
            document = loaded
            lastSavedDocument = existingFile ? originalDocument : loaded
            lastSavedData = originalData
            errorMessage = importErrors.isEmpty ? nil : importErrors.joined(separator: " ")
        } catch {
            document = BudgetDocument(months: [], entries: [], income: [:], reserve: [:], sourceTotals: [:])
            isLoadBlocked = true
            errorMessage = "Nie udało się otworzyć budżetu: \(error.localizedDescription)"
        }
        if importedGold || addedSilver || migratedAllocations || migratedStockCatalog || migratedStockQuantity || repairedNationalGridPenceQuote || importedInvestmentIncome {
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
                save()
            } catch {
                errorMessage = "Nie udało się zachować kopii budżetu przed importem danych: \(error.localizedDescription)"
            }
        }
    }

    func save() {
        guard !isLoadBlocked else { return }
        guard pendingDocument == nil else {
            if let lastSavedDocument { document = lastSavedDocument }
            return
        }
        do {
            document.pruneOwnershipAssignments()
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(document)
            let currentData = FileManager.default.fileExists(atPath: fileURL.path)
                ? try Data(contentsOf: fileURL) : nil
            guard currentData == lastSavedData else {
                if pendingRecoveryPath == nil {
                    let recoveryURL = fileURL.deletingLastPathComponent().appendingPathComponent(
                        "budget-conflict-\(UUID().uuidString).json")
                    if (try? data.write(to: recoveryURL, options: .atomic)) != nil {
                        pendingRecoveryPath = recoveryURL.path
                    }
                }
                throw BudgetPersistenceError.changedOnDisk
            }
            if let previous = currentData {
                let backupURL = fileURL.deletingLastPathComponent().appendingPathComponent("budget-previous.json")
                try previous.write(to: backupURL, options: .atomic)
            }
            try data.write(to: fileURL, options: .atomic)
            lastSavedDocument = document
            lastSavedData = data
            hasPendingSave = false
            pendingRecoveryPath = nil
            errorMessage = nil
        } catch {
            pendingDocument = document
            hasPendingSave = true
            if let lastSavedDocument { document = lastSavedDocument }
            errorMessage = "Nie udało się zapisać zmian: \(error.localizedDescription)"
        }
    }

    func retryPendingSave() {
        guard let pendingDocument, !isLoadBlocked else { return }
        self.pendingDocument = nil
        hasPendingSave = false
        document = pendingDocument
        save()
    }

    func discardPendingSave() {
        guard hasPendingSave else { return }
        if pendingRecoveryPath != nil {
            reloadCurrentBudget()
            return
        }
        pendingDocument = nil
        hasPendingSave = false
        pendingRecoveryPath = nil
        errorMessage = nil
    }

    private func reloadCurrentBudget() {
        let reloaded = BudgetStore(fileURL: fileURL, goldPriceClient: goldPriceClient,
            silverPriceClient: silverPriceClient, cryptoPriceClient: cryptoPriceClient,
            stockMarketPriceClient: stockMarketPriceClient, stockFXRateClient: stockFXRateClient,
            privateDataDirectory: privateDataDirectory)
        guard !reloaded.isLoadBlocked, !reloaded.hasPendingSave else {
            errorMessage = reloaded.errorMessage
            return
        }
        document = reloaded.document
        lastSavedDocument = reloaded.lastSavedDocument
        lastSavedData = reloaded.lastSavedData
        pendingDocument = nil
        hasPendingSave = false
        pendingRecoveryPath = nil
        errorMessage = reloaded.errorMessage
    }

    func retryLoad() {
        guard isLoadBlocked else { return }
        let reloaded = BudgetStore(fileURL: fileURL, goldPriceClient: goldPriceClient,
            silverPriceClient: silverPriceClient, cryptoPriceClient: cryptoPriceClient,
            stockMarketPriceClient: stockMarketPriceClient, stockFXRateClient: stockFXRateClient,
            privateDataDirectory: privateDataDirectory)
        guard !reloaded.isLoadBlocked, !reloaded.hasPendingSave else {
            errorMessage = reloaded.errorMessage
            return
        }
        document = reloaded.document
        lastSavedDocument = reloaded.lastSavedDocument
        lastSavedData = reloaded.lastSavedData
        isLoadBlocked = false
        errorMessage = reloaded.errorMessage
    }
}
