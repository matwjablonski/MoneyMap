import Foundation

struct SilverSpotQuote: Equatable {
    let updatedAt: String
    let exchangeRateDate: String
    let pricePerOunceCents: Int
}

enum SilverPriceError: LocalizedError {
    case invalidResponse
    case invalidQuote

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "Serwer notowań srebra lub NBP nie zwrócił poprawnej odpowiedzi."
        case .invalidQuote: return "Nie udało się odczytać ceny srebra lub kursu USD."
        }
    }
}

protocol SilverPriceFetching {
    func fetchLatest() async throws -> SilverSpotQuote
}

struct SilverSpotClient: SilverPriceFetching {
    private struct Spot: Decodable {
        let symbol: String
        let currency: String
        let price: Decimal
        let updatedAt: String
    }

    private struct ExchangeRate: Decodable {
        struct Rate: Decodable {
            let effectiveDate: String
            let mid: Decimal
        }

        let table: String
        let code: String
        let rates: [Rate]
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchLatest() async throws -> SilverSpotQuote {
        var spotRequest = URLRequest(url: URL(string: "https://api.gold-api.com/price/XAG")!)
        spotRequest.timeoutInterval = 15
        var exchangeRequest = URLRequest(url: URL(string: "https://api.nbp.pl/api/exchangerates/rates/a/usd/?format=json")!)
        exchangeRequest.timeoutInterval = 15
        let silverRequest = spotRequest
        let usdRequest = exchangeRequest
        async let spotResult = session.data(for: silverRequest)
        async let exchangeResult = session.data(for: usdRequest)
        let (spotData, spotResponse) = try await spotResult
        let (exchangeData, exchangeResponse) = try await exchangeResult
        guard let spotHTTP = spotResponse as? HTTPURLResponse, spotHTTP.statusCode == 200,
              let exchangeHTTP = exchangeResponse as? HTTPURLResponse, exchangeHTTP.statusCode == 200 else {
            throw SilverPriceError.invalidResponse
        }
        return try Self.decode(spotData: spotData, exchangeData: exchangeData)
    }

    static func decode(spotData: Data, exchangeData: Data) throws -> SilverSpotQuote {
        let spot = try JSONDecoder().decode(Spot.self, from: spotData)
        let exchange = try JSONDecoder().decode(ExchangeRate.self, from: exchangeData)
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormatter.dateFormat = "yyyy-MM-dd"
        dateFormatter.isLenient = false
        guard spot.symbol == "XAG", spot.currency == "USD", spot.price > 0,
              parseTimestamp(spot.updatedAt) != nil,
              exchange.table.uppercased() == "A", exchange.code.uppercased() == "USD",
              let rate = exchange.rates.first, rate.mid > 0,
              rate.effectiveDate.count == 10,
              dateFormatter.date(from: rate.effectiveDate) != nil else { throw SilverPriceError.invalidQuote }
        var rawCents = spot.price * rate.mid * 100
        var roundedCents = Decimal()
        NSDecimalRound(&roundedCents, &rawCents, 0, .plain)
        guard roundedCents > 0, roundedCents <= Decimal(Int.max) else {
            throw SilverPriceError.invalidQuote
        }
        return SilverSpotQuote(updatedAt: spot.updatedAt,
                               exchangeRateDate: rate.effectiveDate,
                               pricePerOunceCents: NSDecimalNumber(decimal: roundedCents).intValue)
    }

    static func parseTimestamp(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? fractionalFormatter.date(from: value)
    }
}
