import Foundation

struct StockFXQuote: Equatable {
    let currency: StockCurrency
    let effectiveDate: String
    let plnPerUnit: Decimal

    func convertedCents(_ foreignCents: Int) -> Int? {
        guard foreignCents >= 0 else { return nil }
        var amount = Decimal(foreignCents) * plnPerUnit
            / (currency == .gbpPence ? 100 : 1)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &amount, 0, .plain)
        guard rounded >= 0, rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

enum StockFXError: LocalizedError {
    case invalidDate
    case noQuote
    case invalidResponse
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidDate: return "Wybierz datę od 2002-01-02, nie późniejszą niż dzisiaj."
        case .noQuote: return "NBP nie opublikował kursu w ciągu 14 dni przed tą datą."
        case .invalidResponse: return "NBP zwrócił niepoprawne dane kursu walutowego."
        case .httpStatus(let code): return "NBP zwrócił błąd HTTP \(code). Spróbuj ponownie później."
        }
    }
}

protocol StockFXRateFetching {
    func fetchRate(currency: StockCurrency, on date: Date) async throws -> StockFXQuote
}

struct NBPStockFXClient: StockFXRateFetching {
    private struct Response: Decodable {
        struct Rate: Decodable {
            let effectiveDate: String
            let mid: Decimal
        }
        let table: String
        let code: String
        let rates: [Rate]
    }

    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    func fetchRate(currency: StockCurrency, on date: Date) async throws -> StockFXQuote {
        guard let url = Self.url(currency: currency, on: date) else { throw StockFXError.invalidDate }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw StockFXError.invalidResponse }
        if http.statusCode == 404 { throw StockFXError.noQuote }
        guard http.statusCode == 200 else { throw StockFXError.httpStatus(http.statusCode) }
        return try Self.decode(data, currency: currency, onOrBefore: LoanDates.format(date))
    }

    static func url(currency: StockCurrency, on date: Date) -> URL? {
        guard currency != .pln,
              date <= Date(),
              LoanDates.format(date) >= "2002-01-02",
              let start = Calendar.current.date(byAdding: .day, value: -14, to: date) else { return nil }
        return URL(string: "https://api.nbp.pl/api/exchangerates/rates/a/\(currency.nbpCode.lowercased())/\(LoanDates.format(start))/\(LoanDates.format(date))/?format=json")
    }

    static func decode(_ data: Data, currency: StockCurrency,
                       onOrBefore date: String) throws -> StockFXQuote {
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              response.table == "A", response.code == currency.nbpCode,
              let latest = response.rates.filter({ $0.effectiveDate <= date && $0.mid > 0 })
                .max(by: { $0.effectiveDate < $1.effectiveDate }),
              latest.effectiveDate.count == 10,
              LoanDates.parse(latest.effectiveDate).map(LoanDates.format) == latest.effectiveDate else {
            throw StockFXError.invalidResponse
        }
        return StockFXQuote(currency: currency, effectiveDate: latest.effectiveDate,
                            plnPerUnit: latest.mid)
    }
}
