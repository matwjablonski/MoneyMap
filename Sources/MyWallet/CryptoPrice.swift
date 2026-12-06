import Foundation

struct CryptoPriceQuote: Equatable {
    let symbol: String
    let pricePerUnitPLNUnits: Int
    let fetchedAt: String
}

enum CryptoPriceError: LocalizedError {
    case invalidSymbol
    case unavailable
    case invalidQuote
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidSymbol: return "Symbol waluty musi zawierać tylko litery A–Z i cyfry."
        case .unavailable: return "Coinbase nie udostępnił kursu PLN dla tej waluty."
        case .invalidQuote: return "Coinbase zwrócił niepoprawny kurs PLN."
        case .httpStatus(let code): return "Coinbase zwrócił błąd HTTP \(code). Spróbuj ponownie później."
        }
    }
}

protocol CryptoPriceFetching {
    func fetchPrice(symbol: String) async throws -> CryptoPriceQuote
}

struct CoinbaseCryptoPriceClient: CryptoPriceFetching {
    private struct Response: Decodable {
        struct Payload: Decodable {
            let currency: String
            let rates: [String: String]
        }
        let data: Payload
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchPrice(symbol: String) async throws -> CryptoPriceQuote {
        guard !symbol.isEmpty, symbol.count <= 20,
              symbol.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else {
            throw CryptoPriceError.invalidSymbol
        }
        var components = URLComponents(string: "https://api.coinbase.com/v2/exchange-rates")!
        components.queryItems = [URLQueryItem(name: "currency", value: symbol)]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw CryptoPriceError.httpStatus((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let timestamp = ISO8601DateFormatter().string(from: Date())
        return try Self.decode(data, symbol: symbol, fetchedAt: timestamp)
    }

    static func decode(_ data: Data, symbol: String, fetchedAt: String) throws -> CryptoPriceQuote {
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              response.data.currency == symbol,
              let raw = response.data.rates["PLN"],
              let rate = Decimal(string: raw), rate > 0 else {
            throw CryptoPriceError.unavailable
        }
        var scaled = rate * 100_000_000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        guard rounded > 0, rounded <= Decimal(Int.max) else {
            throw CryptoPriceError.invalidQuote
        }
        return CryptoPriceQuote(symbol: symbol,
                                pricePerUnitPLNUnits: NSDecimalNumber(decimal: rounded).intValue,
                                fetchedAt: fetchedAt)
    }
}
