import Foundation

enum StockQuotePriceUnit: String, Codable {
    case major
    case pence
}

struct StockMarketQuote: Equatable {
    let symbol: String
    let currency: StockCurrency
    let price: Decimal
    let marketTime: Date
    let exchange: String

    func priceUnitsPLN(exchangeRate: Decimal) -> Int? {
        guard price > 0, exchangeRate > 0 else { return nil }
        var source = price * exchangeRate * 10_000
            / (currency == .gbpPence ? 100 : 1)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 0, .plain)
        guard rounded > 0, rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }

    var originalPriceUnits: Int? {
        guard price > 0 else { return nil }
        var source = price * 10_000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 0, .plain)
        guard rounded > 0, rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

enum StockMarketPriceError: LocalizedError {
    case invalidSymbol
    case unavailable
    case invalidQuote
    case unsupportedCurrency(String)
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidSymbol: return "Symbol notowań może zawierać litery, cyfry, kropkę i myślnik."
        case .unavailable: return "Nie znaleziono notowania dla tego symbolu. Sprawdź symbol giełdowy."
        case .invalidQuote: return "Serwis notowań zwrócił niepoprawną cenę lub datę."
        case .unsupportedCurrency(let currency):
            return "Notowanie jest w walucie \(currency), której automatyczna wycena w PLN jeszcze nie obsługuje."
        case .httpStatus(let code): return "Serwis notowań zwrócił błąd HTTP \(code). Zachowano poprzednią cenę."
        }
    }
}

protocol StockMarketPriceFetching {
    func fetchQuote(symbol: String) async throws -> StockMarketQuote
    /// The company's whole dividend history, oldest first.
    func fetchDividends(symbol: String) async throws -> [DividendPayment]
}

extension StockMarketPriceFetching {
    func fetchDividends(symbol: String) async throws -> [DividendPayment] {
        throw StockMarketPriceError.unavailable
    }
}

struct YahooStockMarketPriceClient: StockMarketPriceFetching {
    private struct Response: Decodable {
        struct Chart: Decodable {
            struct Result: Decodable {
                struct Meta: Decodable {
                    let symbol: String
                    let currency: String
                    let regularMarketPrice: Decimal
                    let regularMarketTime: Int
                    let exchangeName: String?
                }
                let meta: Meta
            }
            let result: [Result]?
        }
        let chart: Chart
    }

    private struct DividendResponse: Decodable {
        struct Chart: Decodable {
            struct Result: Decodable {
                struct Events: Decodable {
                    struct Dividend: Decodable {
                        let amount: Decimal
                        let date: Int
                    }
                    let dividends: [String: Dividend]?
                }
                let events: Events?
            }
            let result: [Result]?
        }
        let chart: Chart
    }

    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    func fetchDividends(symbol: String) async throws -> [DividendPayment] {
        guard let url = Self.dividendsURL(symbol: symbol) else { throw StockMarketPriceError.invalidSymbol }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw StockMarketPriceError.invalidQuote }
        if http.statusCode == 404 { throw StockMarketPriceError.unavailable }
        guard http.statusCode == 200 else { throw StockMarketPriceError.httpStatus(http.statusCode) }
        return try Self.decodeDividends(data)
    }

    static func dividendsURL(symbol: String) -> URL? {
        guard let quoteURL = url(symbol: symbol) else { return nil }
        return URL(string: quoteURL.absoluteString.replacingOccurrences(
            of: "range=5d&interval=1d", with: "range=max&interval=3mo&events=div"))
    }

    /// A missing `events` block means a company that paid nothing, so it decodes to an empty list;
    /// a response without a chart result is an error and must not wipe stored history.
    static func decodeDividends(_ data: Data) throws -> [DividendPayment] {
        guard let response = try? JSONDecoder().decode(DividendResponse.self, from: data),
              let result = response.chart.result?.first else { throw StockMarketPriceError.unavailable }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return (result.events?.dividends ?? [:]).values.compactMap { dividend in
            var scaled = dividend.amount * 10_000
            var rounded = Decimal()
            NSDecimalRound(&rounded, &scaled, 0, .plain)
            let amount = NSDecimalNumber(decimal: rounded).intValue
            guard amount > 0 else { return nil }
            let date = Date(timeIntervalSince1970: TimeInterval(dividend.date))
            return DividendPayment(date: SavingsDates.text(calendar.startOfDay(for: date)),
                                   amountTenThousandths: amount)
        }.sorted { $0.date < $1.date }
    }

    func fetchQuote(symbol: String) async throws -> StockMarketQuote {
        guard let url = Self.url(symbol: symbol) else { throw StockMarketPriceError.invalidSymbol }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw StockMarketPriceError.invalidQuote }
        if http.statusCode == 404 { throw StockMarketPriceError.unavailable }
        guard http.statusCode == 200 else { throw StockMarketPriceError.httpStatus(http.statusCode) }
        return try Self.decode(data, requestedSymbol: symbol)
    }

    static func url(symbol: String) -> URL? {
        let clean = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty, clean.count <= 30,
              clean.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber || $0 == "." || $0 == "-") })
        else { return nil }
        return URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(clean)?range=5d&interval=1d")
    }

    static func decode(_ data: Data, requestedSymbol: String) throws -> StockMarketQuote {
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              let meta = response.chart.result?.first?.meta else {
            throw StockMarketPriceError.unavailable
        }
        guard meta.symbol.caseInsensitiveCompare(requestedSymbol) == .orderedSame else {
            throw StockMarketPriceError.unavailable
        }
        let isPence = meta.currency == "GBp" || meta.currency.uppercased() == "GBX" ||
            (meta.currency.uppercased() == "GBP" &&
             requestedSymbol.caseInsensitiveCompare("NG.L") == .orderedSame &&
             (meta.exchangeName ?? "").caseInsensitiveCompare("LSE") == .orderedSame)
        let currency = isPence ? StockCurrency.gbpPence
            : StockCurrency(rawValue: meta.currency.uppercased())
        guard let currency else {
            throw StockMarketPriceError.unsupportedCurrency(meta.currency)
        }
        guard meta.regularMarketPrice > 0, meta.regularMarketTime > 0 else {
            throw StockMarketPriceError.invalidQuote
        }
        let time = Date(timeIntervalSince1970: TimeInterval(meta.regularMarketTime))
        guard time <= Date().addingTimeInterval(300),
              time >= Date().addingTimeInterval(-14 * 24 * 60 * 60) else {
            throw StockMarketPriceError.invalidQuote
        }
        return StockMarketQuote(symbol: meta.symbol, currency: currency,
                                price: meta.regularMarketPrice, marketTime: time,
                                exchange: meta.exchangeName ?? "")
    }
}
