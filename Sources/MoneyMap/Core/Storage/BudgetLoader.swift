import Foundation

private enum BudgetLoadError: LocalizedError {
    case missingSeed

    var errorDescription: String? {
        "Nie znaleziono pliku seed.json we wskazanym katalogu danych. Popraw katalog i ponów odczyt."
    }
}

/// A change made while opening an existing budget. The raw value names the copy of the original
/// file kept next to a local budget.
enum BudgetLoadMigration: String {
    case goldImport = "budget-before-gold-import"
    case silverAddition = "budget-before-silver-addition"
    case metalAllocation = "budget-before-metal-allocation"
    case stockCatalog = "budget-before-stock-catalog"
    case stockQuantityPrecision = "budget-before-stock-quantity-precision"
    case nationalGridPence = "budget-before-ng-pence-fix"
    case investmentIncomeImport = "budget-before-investment-income-import"
}

/// A budget read and migrated in memory. Nothing is written until the store saves it.
struct LoadedBudget {
    let file: MoneyMapFile
    /// The file as it is on disk, before the migrations below; the new file itself when it comes from a seed.
    let savedFile: MoneyMapFile
    /// The bytes on disk; nil when the budget comes from a seed.
    let savedData: Data?
    let migrations: [BudgetLoadMigration]
    /// Whether the file on disk has no contexts yet and must be backed up before the first format-2 write.
    let addsContexts: Bool
    /// Import files that could not be read; the budget itself is fine.
    let importErrors: [String]

    var needsSave: Bool { addsContexts || !migrations.isEmpty }
}

/// Reads a budget file (or the seed of a new one), migrates it and adds the optional import files.
struct BudgetLoader {
    let fileURL: URL
    let isInSelectedFolder: Bool
    let privateDataDirectory: URL?

    func load(preloadedData: Data? = nil) throws -> LoadedBudget {
        let existingFile = preloadedData != nil || FileManager.default.fileExists(atPath: fileURL.path)
        if isInSelectedFolder && !existingFile { throw BudgetStorageError.missingBudget }
        let url: URL
        if existingFile {
            url = fileURL
        } else if let seedURL = resourceURL("seed") {
            url = seedURL
        } else {
            throw BudgetLoadError.missingSeed
        }
        let sourceData = try preloadedData ?? BudgetFileIO.read(url, coordinated: isInSelectedFolder && existingFile)
        let decoded = try MoneyMapFile.decode(from: sourceData)
        var file = decoded.file
        file.initializeBusinessMetalsIfNeeded()
        var personal = file.personal
        if !existingFile && personal.months.isEmpty {
            let monthFormatter = DateFormatter()
            monthFormatter.locale = Locale(identifier: "en_US_POSIX")
            monthFormatter.dateFormat = "yyyy-MM"
            personal.months = [monthFormatter.string(from: Date())]
        }
        file.personal = personal
        let originalFile = file

        var migrations: [BudgetLoadMigration] = []
        var importErrors: [String] = []
        personal.migrateLegacyIncome()
        if let goldURL = resourceURL("gold") {
            do {
                let source = try JSONDecoder().decode(GoldPortfolio.self, from: Data(contentsOf: goldURL))
                if personal.importGoldIfNeeded(source) { migrations.append(.goldImport) }
            } catch {
                importErrors.append("Nie udało się wczytać danych złota: \(error.localizedDescription)")
            }
        }
        if personal.initializeSilverIfNeeded() { migrations.append(.silverAddition) }
        let migratedGold = personal.gold?.migrateAllocationsIfNeeded() ?? false
        let migratedSilver = personal.silver?.migrateAllocationsIfNeeded() ?? false
        if migratedGold || migratedSilver { migrations.append(.metalAllocation) }
        if personal.migrateStockCatalogIfNeeded() { migrations.append(.stockCatalog) }
        // Decoding already converted the old share quantities; the file still has to be saved.
        if sourceData.range(of: Data("\"quantityTenThousandthShares\"".utf8)) != nil {
            migrations.append(.stockQuantityPrecision)
        }
        if personal.repairNationalGridPenceQuoteIfNeeded() { migrations.append(.nationalGridPence) }
        if let incomeURL = resourceURL("investment-income") {
            do {
                let source = try JSONDecoder().decode([InvestmentIncome].self, from: Data(contentsOf: incomeURL))
                guard source.allSatisfy(\.isValid) else {
                    throw CocoaError(.coderReadCorrupt)
                }
                if personal.importInvestmentIncomeIfNeeded(source) { migrations.append(.investmentIncomeImport) }
            } catch {
                importErrors.append("Nie udało się wczytać historii wpływów z inwestycji: \(error.localizedDescription)")
            }
        }
        file.personal = personal
        // A new budget is not saved until the user changes something, so it has nothing to migrate.
        return LoadedBudget(file: file, savedFile: existingFile ? originalFile : file,
                            savedData: existingFile ? sourceData : nil,
                            migrations: existingFile ? migrations : [],
                            addsContexts: existingFile && decoded.wasLegacy, importErrors: importErrors)
    }

    /// Copies the file on disk once per migration. Call it before the migrated budget is saved.
    func backUpFile(before migrations: [BudgetLoadMigration]) throws {
        for migration in migrations {
            let backupURL = fileURL.deletingLastPathComponent().appendingPathComponent("\(migration.rawValue).json")
            if !FileManager.default.fileExists(atPath: backupURL.path) {
                try FileManager.default.copyItem(at: fileURL, to: backupURL)
            }
        }
    }

    private func resourceURL(_ name: String) -> URL? {
        if let privateDataDirectory {
            let localURL = privateDataDirectory.appendingPathComponent("\(name).json")
            return FileManager.default.fileExists(atPath: localURL.path) ? localURL : nil
        }
        return Bundle.module.url(forResource: name, withExtension: "json")
    }
}
