import Foundation

extension BudgetStore {
    /// Returned (never published) when a refresh applied no value because another refresh of the same
    /// item was already running or the data changed during the download.
    static let discardedQuoteMessage = "Wynik odrzucony — dane zmieniły się w trakcie pobierania."

    /// Each refresh below works on one context: `contextID`, or the context active when it starts.
    /// Results are written only there, and published progress and errors are updated only while that
    /// context is the active one. The returned message tells a caller the outcome even when the user
    /// has switched to another context in the meantime:
    /// - nil: this call stored a fresh value, or there was nothing to refresh when it started
    ///   (no such item, no gold/silver, an amount already converted, dividends still recent or a failed dividend
    ///   download still waiting before a retry);
    /// - `discardedQuoteMessage`: no value was applied because a refresh of the same item in the same
    ///   context was already running, or the data changed during the download (a manual price, a
    ///   changed symbol, a removed item or context); the published error state is left as it was;
    /// - any other text: the error, also published while the context is active.
    @discardableResult
    func refreshInvestmentIncomeRate(id: String, in contextID: String? = nil) async -> String? {
        let contextID = contextID ?? activeContextID
        let request = ContextScopedID(contextID: contextID, id: id)
        guard let original = document(in: contextID)?.allInvestmentIncome.first(where: { $0.id == id }),
              original.currency != .pln, original.amountPLNCents == nil,
              let paymentDate = LoanDates.formatter.date(from: original.date) else { return nil }
        guard !investmentIncomeRateRequests.contains(request) else { return Self.discardedQuoteMessage }
        investmentIncomeRateRequests.insert(request)
        if contextID == activeContextID {
            refreshingInvestmentIncomeRateIDs.insert(id)
            investmentIncomeRateErrors.removeValue(forKey: id)
        }
        defer {
            investmentIncomeRateRequests.remove(request)
            if contextID == activeContextID { refreshingInvestmentIncomeRateIDs.remove(id) }
        }
        func report(_ message: String) -> String {
            if contextID == activeContextID { investmentIncomeRateErrors[id] = message }
            return message
        }
        do {
            let quote = try await stockFXRateClient.fetchRate(
                currency: original.currency.stockCurrency, on: paymentDate)
            guard quote.currency == original.currency.stockCurrency,
                  PropertyPeriod.isValid(quote.effectiveDate), quote.effectiveDate.count == 10,
                  quote.effectiveDate <= original.date else {
                throw StockFXError.invalidResponse
            }
            guard let current = document(in: contextID)?.allInvestmentIncome.first(where: { $0.id == id }),
                  current == original else { return Self.discardedQuoteMessage }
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
            guard updateDocument(in: contextID, { $0.upsertInvestmentIncome(updated) }) else {
                throw StockFXError.invalidResponse
            }
            save(rotatesBackup: false)
            if let errorMessage { return report(errorMessage) }
            return nil
        } catch {
            return report(error.localizedDescription)
        }
    }

    func setGoldPricePerOunce(_ cents: Int) {
        guard cents >= 0, document.gold != nil else { return }
        document.gold?.pricePerOunceCents = cents
        document.gold?.quotedPricePerGramCents = nil
        document.gold?.quoteDate = nil
        document.gold?.quoteSource = .manual
        goldPriceRevisions[activeContextID, default: 0] += 1
        goldPriceError = nil
        save()
    }

    func refreshGoldPriceIfNeeded() async {
        guard !attemptedAutomaticGoldPrice else { return }
        attemptedAutomaticGoldPrice = true
        guard document.gold?.effectiveQuoteSource != .manual else { return }
        await refreshGoldPrice()
    }

    @discardableResult
    func refreshGoldPrice(in contextID: String? = nil) async -> String? {
        let contextID = contextID ?? activeContextID
        guard document(in: contextID)?.gold != nil else { return nil }
        guard !goldRefreshContextIDs.contains(contextID) else { return Self.discardedQuoteMessage }
        goldRefreshContextIDs.insert(contextID)
        if contextID == activeContextID {
            isRefreshingGoldPrice = true
            goldPriceError = nil
        }
        let revision = goldPriceRevisions[contextID, default: 0]
        defer {
            goldRefreshContextIDs.remove(contextID)
            if contextID == activeContextID { isRefreshingGoldPrice = false }
        }
        func report(_ message: String) -> String {
            if contextID == activeContextID { goldPriceError = message }
            return message
        }
        do {
            let quote = try await goldPriceClient.fetchLatest()
            guard goldPriceRevisions[contextID, default: 0] == revision,
                  let gold = document(in: contextID)?.gold else { return Self.discardedQuoteMessage }
            if gold.effectiveQuoteSource == .nbp, let currentDate = gold.quoteDate, quote.date < currentDate {
                return report("NBP zwrócił starsze notowanie. Zachowano dotychczasowy kurs.")
            }
            // Only the requesting context's gold; a context without gold any more gets nothing.
            guard updateDocument(in: contextID, { document in
                guard document.gold != nil else { return false }
                document.gold?.applyNBPQuote(quote)
                return true
            }) else { return Self.discardedQuoteMessage }
            goldPriceRevisions[contextID, default: 0] += 1
            save(rotatesBackup: false)
            return nil
        } catch {
            return report("Nie udało się pobrać ceny NBP: \(error.localizedDescription). Zachowano zapisany kurs.")
        }
    }

    /// Refreshes every instrument of the context; returns the first failure, if any.
    @discardableResult
    func refreshStockPrices(in contextID: String? = nil) async -> String? {
        let contextID = contextID ?? activeContextID
        guard let ids = document(in: contextID)?.allStockInstruments.map(\.id), !ids.isEmpty else { return nil }
        guard !stockRefreshContextIDs.contains(contextID) else { return Self.discardedQuoteMessage }
        stockRefreshContextIDs.insert(contextID)
        if contextID == activeContextID { isRefreshingStockPrices = true }
        defer {
            stockRefreshContextIDs.remove(contextID)
            if contextID == activeContextID {
                isRefreshingStockPrices = false
                stockPriceProgress = nil
            }
        }
        var firstFailure: String?
        for (index, id) in ids.enumerated() {
            if contextID == activeContextID { stockPriceProgress = "Pobieranie \(index + 1)/\(ids.count)" }
            let failure = await refreshStockPrice(id: id, in: contextID)
            if firstFailure == nil { firstFailure = failure }
        }
        return firstFailure
    }

    @discardableResult
    func refreshStockPrice(id: String, in contextID: String? = nil) async -> String? {
        let contextID = contextID ?? activeContextID
        guard let instrument = document(in: contextID)?.allStockInstruments.first(where: { $0.id == id }) else {
            return nil
        }
        let revisionKey = ContextScopedID(contextID: contextID, id: id)
        let revision = stockPriceRevisions[revisionKey, default: 0]
        let lookup = (instrument.quoteSymbol ?? instrument.symbol)
            .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if contextID == activeContextID { stockPriceErrors.removeValue(forKey: id) }
        func report(_ message: String) -> String {
            if contextID == activeContextID { stockPriceErrors[id] = message }
            return message
        }
        do {
            let quote = try await stockMarketPriceClient.fetchQuote(symbol: lookup)
            let fx: StockFXQuote?
            if quote.currency == .pln {
                fx = nil
            } else {
                fx = try await stockFXRateClient.fetchRate(currency: quote.currency, on: quote.marketTime)
            }
            guard stockPriceRevisions[revisionKey, default: 0] == revision,
                  let current = document(in: contextID)?.allStockInstruments.first(where: { $0.id == id }),
                  (current.quoteSymbol ?? current.symbol).trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare(lookup) == .orderedSame else { return Self.discardedQuoteMessage }
            if let previous = current.quoteTimestamp,
               let previousDate = ISO8601DateFormatter().date(from: previous),
               current.quoteCurrency != nil, quote.marketTime < previousDate {
                return report("Serwis zwrócił starsze notowanie. Zachowano poprzednią cenę.")
            }
            guard let priceUnits = quote.priceUnitsPLN(exchangeRate: fx?.plnPerUnit ?? 1),
                  let originalUnits = quote.originalPriceUnits else {
                return report("Nie udało się przeliczyć ceny na PLN. Zachowano poprzednią cenę.")
            }
            var updated = current
            updated.pricePerShareTenThousandthPLN = priceUnits
            updated.quotePriceTenThousandthCurrencyUnits = originalUnits
            updated.quoteCurrency = quote.currency
            updated.quotePriceUnit = nil
            updated.quoteTimestamp = ISO8601DateFormatter().string(from: quote.marketTime)
            updated.quoteExchange = quote.exchange
            updated.exchangeRateDate = fx?.effectiveDate
            guard updateDocument(in: contextID, { $0.upsertStockInstrument(updated) }) else {
                return Self.discardedQuoteMessage
            }
            stockPriceRevisions[revisionKey, default: 0] += 1
            save(rotatesBackup: false)
            startDividendRefresh(instrumentID: id, lookup: lookup, in: contextID)
            return nil
        } catch {
            guard stockPriceRevisions[revisionKey, default: 0] == revision else { return Self.discardedQuoteMessage }
            return report("\(error.localizedDescription)")
        }
    }

    /// Dividend history changes rarely, so it is downloaded at most once a day per instrument.
    /// A failure leaves the stored history untouched and never affects the price.
    /// Runs in the background so a slow dividend service never delays prices or price alerts.
    func startDividendRefresh(instrumentID id: String, lookup: String, in contextID: String? = nil) {
        let contextID = contextID ?? activeContextID
        let key = ContextScopedID(contextID: contextID, id: id)
        guard dividendRefreshTasks[key] == nil else { return }
        dividendRefreshTasks[key] = Task { [weak self] in
            await self?.refreshDividendsIfNeeded(instrumentID: id, lookup: lookup, in: contextID)
            self?.dividendRefreshTasks.removeValue(forKey: key)
        }
    }

    func waitForDividendRefreshes() async {
        for task in Array(dividendRefreshTasks.values) { await task.value }
    }

    /// Returns the download error, if any; dividends have no published error state.
    @discardableResult
    func refreshDividendsIfNeeded(instrumentID id: String, lookup: String,
                                  in contextID: String? = nil) async -> String? {
        let contextID = contextID ?? activeContextID
        let key = ContextScopedID(contextID: contextID, id: id)
        guard let instrument = document(in: contextID)?.allStockInstruments.first(where: { $0.id == id }) else {
            return nil
        }
        // A stored time in the future (clock moved back) counts as stale.
        if let fetched = instrument.dividends?.fetchedAt,
           instrument.dividends?.isComplete == true,
           let date = ISO8601DateFormatter().date(from: fetched) {
            let age = Date().timeIntervalSince(date)
            if age >= 0 && age < 24 * 60 * 60 { return nil }
        }
        if let failed = dividendFailures[key], Date().timeIntervalSince(failed) < 6 * 60 * 60 { return nil }
        let payments: [DividendPayment]
        do {
            payments = try await stockMarketPriceClient.fetchDividends(symbol: lookup)
        } catch {
            dividendFailures[key] = Date()
            return error.localizedDescription
        }
        guard var current = document(in: contextID)?.allStockInstruments.first(where: { $0.id == id }),
              (current.quoteSymbol ?? current.symbol).trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(lookup) == .orderedSame else { return Self.discardedQuoteMessage }
        dividendFailures.removeValue(forKey: key)
        // An empty answer for a company with stored payments is more likely a degraded response than
        // a real stop; keep the stored payments (a real stop still shows once they age out).
        let kept = payments.isEmpty ? (current.dividends?.payments ?? []) : payments
        current.dividends = DividendHistory(payments: kept,
                                            fetchedAt: ISO8601DateFormatter().string(from: Date()),
                                            isComplete: true)
        guard updateDocument(in: contextID, { $0.upsertStockInstrument(current) }) else {
            return Self.discardedQuoteMessage
        }
        save(rotatesBackup: false)
        return nil
    }

    /// A price typed by hand replaces the downloaded quote.
    func setManualStockPrice(_ price: Int, for instrument: StockInstrument) -> Bool {
        // The caller may hold a copy from before the sheet opened; dividends can arrive in the meantime.
        guard var updated = document.allStockInstruments.first(where: { $0.id == instrument.id }) else { return false }
        updated.pricePerShareTenThousandthPLN = price
        updated.clearQuoteDetails()
        return upsertStockInstrument(updated)
    }

    func setCryptoPrice(id: String, priceUnits: Int) -> Bool {
        guard priceUnits > 0,
              document.updateCryptoAsset(id: id, { asset in
                  asset.pricePerUnitPLNUnits = priceUnits
                  asset.quoteSource = .manual
                  asset.quoteFetchedAt = nil
                  return true
              }) else { return false }
        let key = ContextScopedID(contextID: activeContextID, id: id)
        cryptoPriceRevisions[key, default: 0] += 1
        activeCryptoRequests.removeValue(forKey: key)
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

    @discardableResult
    func refreshCryptoPrice(id: String, in contextID: String? = nil) async -> String? {
        let contextID = contextID ?? activeContextID
        let request = ContextScopedID(contextID: contextID, id: id)
        guard let asset = document(in: contextID)?.allCryptoAssets.first(where: { $0.id == id }) else { return nil }
        let revision = cryptoPriceRevisions[request, default: 0]
        guard activeCryptoRequests[request] != revision else { return Self.discardedQuoteMessage }
        activeCryptoRequests[request] = revision
        if contextID == activeContextID {
            refreshingCryptoIDs.insert(id)
            cryptoPriceErrors.removeValue(forKey: id)
        }
        defer {
            if activeCryptoRequests[request] == revision {
                activeCryptoRequests.removeValue(forKey: request)
                if contextID == activeContextID { refreshingCryptoIDs.remove(id) }
            }
        }
        do {
            let quote = try await cryptoPriceClient.fetchPrice(symbol: asset.symbol)
            guard cryptoPriceRevisions[request, default: 0] == revision,
                  document(in: contextID)?.allCryptoAssets.first(where: { $0.id == id })?.symbol == quote.symbol
            else { return Self.discardedQuoteMessage }
            guard updateDocument(in: contextID, { document in
                document.updateCryptoAsset(id: id, { saved in
                    saved.pricePerUnitPLNUnits = quote.pricePerUnitPLNUnits
                    saved.quoteSource = .coinbase
                    saved.quoteFetchedAt = quote.fetchedAt
                    return true
                })
            }) else { return Self.discardedQuoteMessage }
            cryptoPriceRevisions[request, default: 0] += 1
            save(rotatesBackup: false)
            return nil
        } catch {
            guard cryptoPriceRevisions[request, default: 0] == revision,
                  document(in: contextID)?.allCryptoAssets.first(where: { $0.id == id })?.symbol == asset.symbol
            else { return Self.discardedQuoteMessage }
            let message = "Nie udało się pobrać kursu \(asset.symbol): \(error.localizedDescription). Zachowano zapisany kurs."
            if contextID == activeContextID { cryptoPriceErrors[id] = message }
            return message
        }
    }

    func setSilverPricePerOunce(_ cents: Int) {
        guard cents >= 0, document.silver != nil else { return }
        document.silver?.pricePerOunceCents = cents
        document.silver?.quotedPricePerGramCents = nil
        document.silver?.quoteDate = nil
        document.silver?.exchangeRateDate = nil
        document.silver?.quoteSource = .manual
        silverPriceRevisions[activeContextID, default: 0] += 1
        silverPriceError = nil
        save()
    }

    func refreshSilverPriceIfNeeded() async {
        guard !attemptedAutomaticSilverPrice else { return }
        attemptedAutomaticSilverPrice = true
        guard document.silver?.effectiveQuoteSource != .manual else { return }
        await refreshSilverPrice()
    }

    @discardableResult
    func refreshSilverPrice(in contextID: String? = nil) async -> String? {
        let contextID = contextID ?? activeContextID
        guard document(in: contextID)?.silver != nil else { return nil }
        guard !silverRefreshContextIDs.contains(contextID) else { return Self.discardedQuoteMessage }
        silverRefreshContextIDs.insert(contextID)
        if contextID == activeContextID {
            isRefreshingSilverPrice = true
            silverPriceError = nil
        }
        let revision = silverPriceRevisions[contextID, default: 0]
        defer {
            silverRefreshContextIDs.remove(contextID)
            if contextID == activeContextID { isRefreshingSilverPrice = false }
        }
        func report(_ message: String) -> String {
            if contextID == activeContextID { silverPriceError = message }
            return message
        }
        do {
            let quote = try await silverPriceClient.fetchLatest()
            guard silverPriceRevisions[contextID, default: 0] == revision,
                  let silver = document(in: contextID)?.silver else { return Self.discardedQuoteMessage }
            if silver.effectiveQuoteSource == .silverSpot,
               let currentTime = silver.quoteDate,
               let current = SilverSpotClient.parseTimestamp(currentTime),
               let fetched = SilverSpotClient.parseTimestamp(quote.updatedAt), fetched < current {
                return report("Serwer zwrócił starsze notowanie srebra. Zachowano dotychczasowy kurs.")
            }
            // Only the requesting context's silver; a context without silver any more gets nothing.
            guard updateDocument(in: contextID, { document in
                guard document.silver != nil else { return false }
                document.silver?.applySilverQuote(quote)
                return true
            }) else { return Self.discardedQuoteMessage }
            silverPriceRevisions[contextID, default: 0] += 1
            save(rotatesBackup: false)
            return nil
        } catch {
            return report("Nie udało się pobrać ceny srebra: \(error.localizedDescription). Zachowano zapisany kurs.")
        }
    }
    /// Downloads today's NBP rate for every foreign currency held in the context. A rate whose stored
    /// value changed during the download (for example a manual rate) is left as it is.
    /// Returns the failures in one message (published while the context is active),
    /// `discardedQuoteMessage` when a download of this context was already running or a rate was left
    /// as it is, and nil when every rate was stored or there was nothing to download.
    @discardableResult
    func refreshCashQuotes(in contextID: String? = nil) async -> String? {
        let contextID = contextID ?? activeContextID
        guard let currencies = document(in: contextID)?.cashCurrenciesToRefresh,
              !currencies.isEmpty else { return nil }
        guard !cashRefreshContextIDs.contains(contextID) else { return Self.discardedQuoteMessage }
        cashRefreshContextIDs.insert(contextID)
        if contextID == activeContextID {
            isRefreshingCashQuotes = true
            cashQuoteError = nil
        }
        defer {
            cashRefreshContextIDs.remove(contextID)
            if contextID == activeContextID { isRefreshingCashQuotes = false }
        }
        var failures: [String] = []
        var discarded = false
        for currency in currencies {
            let original = document(in: contextID)?.cashQuote(for: currency)
            do {
                let quote = try await stockFXRateClient.fetchRate(currency: currency.stockCurrency, on: Date())
                guard quote.currency == currency.stockCurrency, let units = CashRate.units(from: quote) else {
                    throw StockFXError.invalidResponse
                }
                let fresh = CashQuote(currency: currency, rateTenThousandthsPLN: units,
                                      effectiveDate: quote.effectiveDate, source: .nbp)
                guard fresh.isValid else { throw StockFXError.invalidResponse }
                // Only the requesting context, and only if its rate is still the one seen at the start.
                guard document(in: contextID)?.cashQuote(for: currency) == original,
                      updateDocument(in: contextID, { $0.setCashQuote(fresh) }) else {
                    discarded = true
                    continue
                }
                save(rotatesBackup: false)
            } catch {
                failures.append("\(currency.rawValue): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            let message = "Nie udało się pobrać części kursów. \(failures.joined(separator: " "))"
            if contextID == activeContextID { cashQuoteError = message }
            return message
        }
        return discarded ? Self.discardedQuoteMessage : nil
    }
}
