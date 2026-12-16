import Foundation

protocol MarketHistoryFetching {
    func fetchHistory(symbol: String, from: String, to: String) async throws -> MarketHistory
}

protocol FXHistoryFetching {
    /// PLN per one unit of the currency on every day it was published.
    func fetchRates(code: String, from: String, to: String) async throws -> [PricePoint]
}

protocol CPIFetching {
    func fetchCPI() async throws -> [PricePoint]
}

protocol ReferenceRateFetching {
    /// The NBP reference rate as a yearly fraction, dated on the day it came into force.
    func fetchReferenceRates() async throws -> [PricePoint]
}

/// Every decision on interest rates since 1998.
struct NBPReferenceRateClient: ReferenceRateFetching {
    private final class Archive: NSObject, XMLParserDelegate {
        var points: [PricePoint] = []
        private var date: String?

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            if elementName == "pozycje" { date = attributes["obowiazuje_od"] }
            guard elementName == "pozycja", attributes["id"] == "ref", let date, SavingsDates.date(date) != nil,
                  let percent = attributes["oprocentowanie"]
                      .flatMap({ Double($0.replacingOccurrences(of: ",", with: ".")) }) else { return }
            points.append(PricePoint(date: date, value: percent / 100))
        }
    }

    var session: URLSession = .shared

    static func decode(_ data: Data) throws -> [PricePoint] {
        let archive = Archive()
        let parser = XMLParser(data: data)
        parser.delegate = archive
        guard parser.parse(), !archive.points.isEmpty else { throw StockMarketPriceError.unavailable }
        return archive.points.sorted { $0.date < $1.date }
    }

    func fetchReferenceRates() async throws -> [PricePoint] {
        var request = URLRequest(url: URL(string: "https://static.nbp.pl/dane/stopy/stopy_procentowe_archiwum.xml")!)
        request.timeoutInterval = 30
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw StockMarketPriceError.invalidQuote }
        guard http.statusCode == 200 else { throw StockMarketPriceError.httpStatus(http.statusCode) }
        return try Self.decode(data)
    }
}

/// Polish HICP from Eurostat; close to, but not the same as, the CPI published by GUS.
struct EurostatCPIClient: CPIFetching {
    private struct Response: Decodable {
        struct Dimension: Decodable {
            struct Time: Decodable {
                struct Category: Decodable { let index: [String: Int] }
                let category: Category
            }
            let time: Time
        }
        let value: [String: Double]
        let dimension: Dimension
    }

    var session: URLSession = .shared

    static func decode(_ data: Data) throws -> [PricePoint] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw StockMarketPriceError.unavailable
        }
        let points = response.dimension.time.category.index.compactMap { month, position in
            response.value[String(position)].map { PricePoint(date: month, value: $0) }
        }.filter { $0.value > 0 }.sorted { $0.date < $1.date }
        guard !points.isEmpty else { throw StockMarketPriceError.unavailable }
        return points
    }

    func fetchCPI() async throws -> [PricePoint] {
        let url = URL(string: "https://ec.europa.eu/eurostat/api/dissemination/statistics/1.0/data/prc_hicp_minr?geo=PL&coicop18=TOTAL&unit=I25&sinceTimePeriod=2000-01")!
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw StockMarketPriceError.invalidQuote }
        guard http.statusCode == 200 else { throw StockMarketPriceError.httpStatus(http.statusCode) }
        return try Self.decode(data)
    }
}

struct YahooHistoryClient: MarketHistoryFetching {
    private struct Response: Decodable {
        struct Chart: Decodable {
            struct Result: Decodable {
                struct Meta: Decodable {
                    let currency: String
                    let gmtoffset: Int?
                }
                struct Events: Decodable {
                    struct Dividend: Decodable { let amount: Double; let date: Int }
                    struct Split: Decodable { let date: Int; let numerator: Double; let denominator: Double }
                    let dividends: [String: Dividend]?
                    let splits: [String: Split]?
                }
                struct Indicators: Decodable {
                    struct Quote: Decodable { let close: [Double?]? }
                    let quote: [Quote]
                }
                let meta: Meta
                let timestamp: [Int]?
                let events: Events?
                let indicators: Indicators
            }
            let result: [Result]?
        }
        let chart: Chart
    }

    var session: URLSession = .shared

    static func url(symbol: String, from: String, to: String) -> URL? {
        let clean = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty, clean.count <= 30,
              clean.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber || ".-^".contains($0)) }),
              let start = SavingsDates.date(from), let end = SavingsDates.date(to) else { return nil }
        let path = clean.replacingOccurrences(of: "^", with: "%5E")
        return URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(path)?period1=\(Int(start.timeIntervalSince1970))&period2=\(Int(end.timeIntervalSince1970) + 86_400)&interval=1d&events=div%2Csplit")
    }

    /// Yahoo sometimes reports a few days at a tenth of the price. Such a run is dropped;
    /// one lasting more than ten sessions is taken as real.
    static func withoutGlitches(_ prices: [PricePoint]) -> [PricePoint] {
        var result: [PricePoint] = []
        var suspects: [PricePoint] = []
        for price in prices {
            guard let last = result.last else {
                result.append(price)
                continue
            }
            if price.value > last.value * 5 || price.value < last.value / 5 {
                suspects.append(price)
                if suspects.count > 10 {
                    result += suspects
                    suspects = []
                }
            } else {
                suspects = []
                result.append(price)
            }
        }
        // Nothing came after them, so they may well be a real collapse.
        return result + suspects
    }

    static func decode(_ data: Data) throws -> MarketHistory {
        guard let result = (try? JSONDecoder().decode(Response.self, from: data))?.chart.result?.first else {
            throw StockMarketPriceError.unavailable
        }
        let offset = result.meta.gmtoffset ?? 0
        func day(_ timestamp: Int) -> String {
            SavingsDates.text(Date(timeIntervalSince1970: TimeInterval(timestamp + offset)))
        }
        let closes = result.indicators.quote.first?.close ?? []
        var byDate: [String: Double] = [:]
        for (timestamp, close) in zip(result.timestamp ?? [], closes) {
            if let close, close > 0 { byDate[day(timestamp)] = close }
        }
        guard !byDate.isEmpty else { throw StockMarketPriceError.unavailable }
        return MarketHistory(
            currency: result.meta.currency,
            prices: withoutGlitches(byDate.keys.sorted().map { PricePoint(date: $0, value: byDate[$0]!) }),
            dividends: (result.events?.dividends ?? [:]).values
                .map { PricePoint(date: day($0.date), value: $0.amount) }.sorted { $0.date < $1.date },
            splits: (result.events?.splits ?? [:]).values.filter { $0.numerator > 0 && $0.denominator > 0 }
                .map { PricePoint(date: day($0.date), value: $0.numerator / $0.denominator) }
                .sorted { $0.date < $1.date })
    }

    func fetchHistory(symbol: String, from: String, to: String) async throws -> MarketHistory {
        guard let url = Self.url(symbol: symbol, from: from, to: to) else {
            throw StockMarketPriceError.invalidSymbol
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw StockMarketPriceError.invalidQuote }
        if http.statusCode == 404 { throw StockMarketPriceError.unavailable }
        guard http.statusCode == 200 else { throw StockMarketPriceError.httpStatus(http.statusCode) }
        var history = try Self.decode(data)
        // The same correction as for the current quote: Yahoo may label National Grid pence as GBP.
        if symbol.uppercased() == "NG.L" && history.currency == "GBP" { history.currency = "GBp" }
        return history
    }
}

struct NBPHistoryClient: FXHistoryFetching {
    private struct Response: Decodable {
        struct Rate: Decodable { let effectiveDate: String; let mid: Double }
        let rates: [Rate]
    }

    var session: URLSession = .shared

    /// NBP refuses ranges longer than 367 days.
    static func ranges(from: String, to: String) -> [(String, String)] {
        guard var start = SavingsDates.date(from), let end = SavingsDates.date(to) else { return [] }
        var ranges: [(String, String)] = []
        while start <= end {
            let stop = min(SavingsDates.adding(days: 365, to: start), end)
            ranges.append((SavingsDates.text(start), SavingsDates.text(stop)))
            start = SavingsDates.adding(days: 1, to: stop)
        }
        return ranges
    }

    func fetchRates(code: String, from: String, to: String) async throws -> [PricePoint] {
        guard code.count == 3, code.allSatisfy({ $0.isASCII && $0.isLetter }) else {
            throw StockFXError.invalidResponse
        }
        var points: [PricePoint] = []
        // Table A starts in 2002.
        for (start, end) in Self.ranges(from: max(from, "2002-01-02"), to: to) {
            guard let url = URL(string: "https://api.nbp.pl/api/exchangerates/rates/a/\(code.lowercased())/\(start)/\(end)/?format=json")
            else { throw StockFXError.invalidDate }
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw StockFXError.invalidResponse }
            // A range made only of days off has no table.
            if http.statusCode == 404 { continue }
            guard http.statusCode == 200 else { throw StockFXError.httpStatus(http.statusCode) }
            guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
                throw StockFXError.invalidResponse
            }
            points += decoded.rates.filter { $0.mid > 0 }.map { PricePoint(date: $0.effectiveDate, value: $0.mid) }
        }
        guard !points.isEmpty else { throw StockFXError.noQuote }
        return points.sorted { $0.date < $1.date }
    }
}

/// Downloaded data only, so it lives next to the budget file rather than in it.
struct MarketHistoryCache: Codable, Equatable {
    var histories: [String: MarketHistory] = [:]
    var rates: [String: [PricePoint]] = [:]
    /// Monthly consumer price index, dated "yyyy-MM".
    var cpi: [PricePoint]? = nil
    var referenceRates: [PricePoint]? = nil
    var fetchedOn: String? = nil
    /// What the last download could not get, kept so that old data is never shown as current.
    var failures: [String]? = nil
}

extension StockInstrument {
    var historySymbol: String {
        (quoteSymbol ?? symbol).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}

@MainActor
final class PerformanceModel: ObservableObject {
    @Published private(set) var cache: MarketHistoryCache
    @Published private(set) var progress: String?

    var errors: [String] { cache.failures ?? [] }

    private let cacheURL: URL
    private let history: any MarketHistoryFetching
    private let rates: any FXHistoryFetching
    private let prices: any CPIFetching
    private let references: any ReferenceRateFetching

    nonisolated static var defaultCacheURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MyWallet", isDirectory: true)
            .appendingPathComponent("market-history.json")
    }

    init(cacheURL: URL = PerformanceModel.defaultCacheURL,
         history: any MarketHistoryFetching = YahooHistoryClient(),
         rates: any FXHistoryFetching = NBPHistoryClient(),
         prices: any CPIFetching = EurostatCPIClient(),
         references: any ReferenceRateFetching = NBPReferenceRateClient()) {
        self.cacheURL = cacheURL
        self.history = history
        self.rates = rates
        self.prices = prices
        self.references = references
        cache = (try? Data(contentsOf: cacheURL))
            .flatMap { try? JSONDecoder().decode(MarketHistoryCache.self, from: $0) } ?? MarketHistoryCache()
    }

    /// Downloads everything from two weeks before the first trade. What fails keeps its earlier download.
    func refresh(document: BudgetDocument) async {
        guard progress == nil,
              let first = document.allStockPositions.flatMap(\.trades).map(\.date).min(),
              let firstDay = SavingsDates.date(first) else { return }
        let from = SavingsDates.text(SavingsDates.adding(days: -14, to: firstDay))
        let today = SavingsDates.text(SavingsDates.today())
        let traded = Set(document.allStockPositions.filter { !$0.trades.isEmpty }.compactMap(\.instrumentID))
        let symbols = Set(document.allStockInstruments.filter { traded.contains($0.id) }.map(\.historySymbol))
            .union(BenchmarkSource.allCases.map(\.symbol)).sorted()
        var errors: [String] = []
        var updated = cache
        var downloaded = false
        for (number, symbol) in symbols.enumerated() {
            progress = "Pobieram historię \(number + 1) z \(symbols.count): \(symbol)"
            do {
                updated.histories[symbol] = try await history.fetchHistory(symbol: symbol, from: from, to: today)
                downloaded = true
            }
            catch { errors.append("\(symbol): \(error.localizedDescription)") }
        }
        let codes = Set(updated.histories.values.map {
            $0.currency == "GBp" || $0.currency.uppercased() == "GBX" ? "GBP" : $0.currency.uppercased()
        }).subtracting(["PLN"]).sorted()
        for code in codes {
            progress = "Pobieram kursy NBP: \(code)"
            do { updated.rates[code] = try await rates.fetchRates(code: code, from: from, to: today) }
            catch { errors.append("\(code): \(error.localizedDescription)") }
        }
        progress = "Pobieram inflację z Eurostatu"
        do { updated.cpi = try await prices.fetchCPI() }
        catch { errors.append("Inflacja: \(error.localizedDescription)") }
        progress = "Pobieram stopę referencyjną NBP"
        do { updated.referenceRates = try await references.fetchReferenceRates() }
        catch { errors.append("Stopa NBP: \(error.localizedDescription)") }
        if downloaded { updated.fetchedOn = today }
        updated.failures = errors.isEmpty ? nil : errors
        cache = updated
        do {
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(updated).write(to: cacheURL, options: .atomic)
        } catch {
            cache.failures = errors + ["Nie zapisano pobranej historii: \(error.localizedDescription)"]
        }
        progress = nil
    }

    /// The portfolio of one account, or of all accounts with nil.
    func portfolio(document: BudgetDocument, account: StockAccount?) -> PortfolioPerformance {
        let holdings = document.performanceHoldings(account: account, histories: cache.histories)
        return TimeWeightedReturn.portfolio(holdings, fx: cache.rates)
    }

    var benchmarkSeries: [BenchmarkSource: [PricePoint]] {
        Dictionary(uniqueKeysWithValues: BenchmarkSource.allCases.map { source in
            (source, cache.histories[source.symbol].map {
                TimeWeightedReturn.totalReturnPLN($0, fx: cache.rates)
            } ?? [])
        })
    }
}
