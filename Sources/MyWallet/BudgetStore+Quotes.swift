import Foundation

extension BudgetStore {
    func refreshInvestmentIncomeRate(id: String) async {
        guard let original = document.allInvestmentIncome.first(where: { $0.id == id }),
              original.currency != .pln, original.amountPLNCents == nil,
              let paymentDate = LoanDates.formatter.date(from: original.date),
              !refreshingInvestmentIncomeRateIDs.contains(id) else { return }
        refreshingInvestmentIncomeRateIDs.insert(id)
        investmentIncomeRateErrors.removeValue(forKey: id)
        defer { refreshingInvestmentIncomeRateIDs.remove(id) }
        do {
            let quote = try await stockFXRateClient.fetchRate(
                currency: original.currency.stockCurrency, on: paymentDate)
            guard quote.currency == original.currency.stockCurrency,
                  PropertyPeriod.isValid(quote.effectiveDate), quote.effectiveDate.count == 10,
                  quote.effectiveDate <= original.date else {
                throw StockFXError.invalidResponse
            }
            guard let current = document.allInvestmentIncome.first(where: { $0.id == id }),
                  current == original else { return }
            guard let amountPLN = quote.convertedCents(current.amountCents) else {
                throw StockFXError.invalidResponse
            }
            guard let rateUnits = CashRate.units(from: quote) else {
                throw StockFXError.invalidResponse
            }
            var updated = current
            updated.amountPLNCents = amountPLN
            updated.fxRateDate = quote.effectiveDate
            updated.fxRateTenThousandthsPLN = rateUnits
            guard document.upsertInvestmentIncome(updated) else {
                throw StockFXError.invalidResponse
            }
            save()
            if let errorMessage {
                investmentIncomeRateErrors[id] = errorMessage
            }
        } catch {
            investmentIncomeRateErrors[id] = error.localizedDescription
        }
    }

    func setGoldPricePerOunce(_ cents: Int) {
        guard cents >= 0, document.gold != nil else { return }
        document.gold?.pricePerOunceCents = cents
        document.gold?.quotedPricePerGramCents = nil
        document.gold?.quoteDate = nil
        document.gold?.quoteSource = .manual
        goldPriceRevision += 1
        goldPriceError = nil
        save()
    }

    func refreshGoldPriceIfNeeded() async {
        guard !attemptedAutomaticGoldPrice else { return }
        attemptedAutomaticGoldPrice = true
        guard document.gold?.effectiveQuoteSource != .manual else { return }
        await refreshGoldPrice()
    }

    func refreshGoldPrice() async {
        guard document.gold != nil, !isRefreshingGoldPrice else { return }
        isRefreshingGoldPrice = true
        goldPriceError = nil
        let revision = goldPriceRevision
        defer { isRefreshingGoldPrice = false }
        do {
            let quote = try await goldPriceClient.fetchLatest()
            guard goldPriceRevision == revision else { return }
            if document.gold?.effectiveQuoteSource == .nbp,
               let currentDate = document.gold?.quoteDate, quote.date < currentDate {
                goldPriceError = "NBP zwrócił starsze notowanie. Zachowano dotychczasowy kurs."
                return
            }
            document.gold?.applyNBPQuote(quote)
            goldPriceRevision += 1
            save()
        } catch {
            goldPriceError = "Nie udało się pobrać ceny NBP: \(error.localizedDescription). Zachowano zapisany kurs."
        }
    }

    func refreshStockPrices() async {
        guard !isRefreshingStockPrices else { return }
        let ids = document.allStockInstruments.map(\.id)
        guard !ids.isEmpty else { return }
        isRefreshingStockPrices = true
        defer {
            isRefreshingStockPrices = false
            stockPriceProgress = nil
        }
        for (index, id) in ids.enumerated() {
            stockPriceProgress = "Pobieranie \(index + 1)/\(ids.count)"
            await refreshStockPrice(id: id)
        }
    }

    func refreshStockPrice(id: String) async {
        guard let instrument = document.allStockInstruments.first(where: { $0.id == id }) else { return }
        let revision = stockPriceRevisions[id, default: 0]
        let lookup = (instrument.quoteSymbol ?? instrument.symbol)
            .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        stockPriceErrors.removeValue(forKey: id)
        do {
            let quote = try await stockMarketPriceClient.fetchQuote(symbol: lookup)
            let fx: StockFXQuote?
            if quote.currency == .pln {
                fx = nil
            } else {
                fx = try await stockFXRateClient.fetchRate(currency: quote.currency, on: quote.marketTime)
            }
            guard stockPriceRevisions[id, default: 0] == revision,
                  let current = document.allStockInstruments.first(where: { $0.id == id }),
                  (current.quoteSymbol ?? current.symbol).trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare(lookup) == .orderedSame else { return }
            if let previous = current.quoteTimestamp,
               let previousDate = ISO8601DateFormatter().date(from: previous),
               current.quoteCurrency != nil, quote.marketTime < previousDate {
                stockPriceErrors[id] = "Serwis zwrócił starsze notowanie. Zachowano poprzednią cenę."
                return
            }
            guard let priceUnits = quote.priceUnitsPLN(exchangeRate: fx?.plnPerUnit ?? 1),
                  let originalUnits = quote.originalPriceUnits else {
                stockPriceErrors[id] = "Nie udało się przeliczyć ceny na PLN. Zachowano poprzednią cenę."
                return
            }
            var updated = current
            updated.pricePerShareTenThousandthPLN = priceUnits
            updated.quotePriceTenThousandthCurrencyUnits = originalUnits
            updated.quoteCurrency = quote.currency
            updated.quotePriceUnit = nil
            updated.quoteTimestamp = ISO8601DateFormatter().string(from: quote.marketTime)
            updated.quoteExchange = quote.exchange
            updated.exchangeRateDate = fx?.effectiveDate
            guard document.upsertStockInstrument(updated) else { return }
            stockPriceRevisions[id, default: 0] += 1
            save()
            startDividendRefresh(instrumentID: id, lookup: lookup)
        } catch {
            guard stockPriceRevisions[id, default: 0] == revision else { return }
            stockPriceErrors[id] = "\(error.localizedDescription)"
        }
    }

    /// Dividend history changes rarely, so it is downloaded at most once a day per instrument.
    /// A failure leaves the stored history untouched and never affects the price.
    /// Runs in the background so a slow dividend service never delays prices or price alerts.
    func startDividendRefresh(instrumentID id: String, lookup: String) {
        guard dividendRefreshTasks[id] == nil else { return }
        dividendRefreshTasks[id] = Task { [weak self] in
            await self?.refreshDividendsIfNeeded(instrumentID: id, lookup: lookup)
            self?.dividendRefreshTasks.removeValue(forKey: id)
        }
    }

    func waitForDividendRefreshes() async {
        for task in Array(dividendRefreshTasks.values) { await task.value }
    }

    func refreshDividendsIfNeeded(instrumentID id: String, lookup: String) async {
        guard let instrument = document.allStockInstruments.first(where: { $0.id == id }) else { return }
        // A stored time in the future (clock moved back) counts as stale.
        if let fetched = instrument.dividends?.fetchedAt,
           instrument.dividends?.isComplete == true,
           let date = ISO8601DateFormatter().date(from: fetched) {
            let age = Date().timeIntervalSince(date)
            if age >= 0 && age < 24 * 60 * 60 { return }
        }
        if let failed = dividendFailures[id], Date().timeIntervalSince(failed) < 6 * 60 * 60 { return }
        guard let payments = try? await stockMarketPriceClient.fetchDividends(symbol: lookup) else {
            dividendFailures[id] = Date()
            return
        }
        guard var current = document.allStockInstruments.first(where: { $0.id == id }),
              (current.quoteSymbol ?? current.symbol).trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(lookup) == .orderedSame else { return }
        dividendFailures.removeValue(forKey: id)
        // An empty answer for a company with stored payments is more likely a degraded response than
        // a real stop; keep the stored payments (a real stop still shows once they age out).
        let kept = payments.isEmpty ? (current.dividends?.payments ?? []) : payments
        current.dividends = DividendHistory(payments: kept,
                                            fetchedAt: ISO8601DateFormatter().string(from: Date()),
                                            isComplete: true)
        guard document.upsertStockInstrument(current) else { return }
        save()
    }

    func setCryptoPrice(id: String, priceUnits: Int) -> Bool {
        guard priceUnits > 0,
              document.updateCryptoAsset(id: id, { asset in
                  asset.pricePerUnitPLNUnits = priceUnits
                  asset.quoteSource = .manual
                  asset.quoteFetchedAt = nil
                  return true
              }) else { return false }
        cryptoPriceRevisions[id, default: 0] += 1
        activeCryptoRequests.removeValue(forKey: id)
        refreshingCryptoIDs.remove(id)
        cryptoPriceErrors.removeValue(forKey: id)
        save()
        return true
    }

    func refreshCryptoPriceIfNeeded(id: String) async {
        guard !attemptedAutomaticCryptoIDs.contains(id),
              let asset = document.allCryptoAssets.first(where: { $0.id == id }) else { return }
        attemptedAutomaticCryptoIDs.insert(id)
        guard asset.quoteSource == .coinbase || asset.pricePerUnitPLNUnits == 0 else { return }
        await refreshCryptoPrice(id: id)
    }

    func refreshCryptoPrice(id: String) async {
        guard let asset = document.allCryptoAssets.first(where: { $0.id == id }) else { return }
        let revision = cryptoPriceRevisions[id, default: 0]
        guard activeCryptoRequests[id] != revision else { return }
        activeCryptoRequests[id] = revision
        refreshingCryptoIDs.insert(id)
        cryptoPriceErrors.removeValue(forKey: id)
        defer {
            if activeCryptoRequests[id] == revision {
                activeCryptoRequests.removeValue(forKey: id)
                refreshingCryptoIDs.remove(id)
            }
        }
        do {
            let quote = try await cryptoPriceClient.fetchPrice(symbol: asset.symbol)
            guard cryptoPriceRevisions[id, default: 0] == revision,
                  document.allCryptoAssets.first(where: { $0.id == id })?.symbol == quote.symbol else { return }
            guard document.updateCryptoAsset(id: id, { saved in
                saved.pricePerUnitPLNUnits = quote.pricePerUnitPLNUnits
                saved.quoteSource = .coinbase
                saved.quoteFetchedAt = quote.fetchedAt
                return true
            }) else { return }
            cryptoPriceRevisions[id, default: 0] += 1
            save()
        } catch {
            guard cryptoPriceRevisions[id, default: 0] == revision,
                  document.allCryptoAssets.first(where: { $0.id == id })?.symbol == asset.symbol else { return }
            cryptoPriceErrors[id] = "Nie udało się pobrać kursu \(asset.symbol): \(error.localizedDescription). Zachowano zapisany kurs."
        }
    }

    func setSilverPricePerOunce(_ cents: Int) {
        guard cents >= 0, document.silver != nil else { return }
        document.silver?.pricePerOunceCents = cents
        document.silver?.quotedPricePerGramCents = nil
        document.silver?.quoteDate = nil
        document.silver?.exchangeRateDate = nil
        document.silver?.quoteSource = .manual
        silverPriceRevision += 1
        silverPriceError = nil
        save()
    }

    func refreshSilverPriceIfNeeded() async {
        guard !attemptedAutomaticSilverPrice else { return }
        attemptedAutomaticSilverPrice = true
        guard document.silver?.effectiveQuoteSource != .manual else { return }
        await refreshSilverPrice()
    }

    func refreshSilverPrice() async {
        guard document.silver != nil, !isRefreshingSilverPrice else { return }
        isRefreshingSilverPrice = true
        silverPriceError = nil
        let revision = silverPriceRevision
        defer { isRefreshingSilverPrice = false }
        do {
            let quote = try await silverPriceClient.fetchLatest()
            guard silverPriceRevision == revision else { return }
            if document.silver?.effectiveQuoteSource == .silverSpot,
               let currentTime = document.silver?.quoteDate,
               let current = SilverSpotClient.parseTimestamp(currentTime),
               let fetched = SilverSpotClient.parseTimestamp(quote.updatedAt), fetched < current {
                silverPriceError = "Serwer zwrócił starsze notowanie srebra. Zachowano dotychczasowy kurs."
                return
            }
            document.silver?.applySilverQuote(quote)
            silverPriceRevision += 1
            save()
        } catch {
            silverPriceError = "Nie udało się pobrać ceny srebra: \(error.localizedDescription). Zachowano zapisany kurs."
        }
    }
}
