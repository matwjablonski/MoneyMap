import Foundation

struct NBPGoldQuote: Equatable {
    let date: String
    let pricePerGramCents: Int

    var pricePerOunceCents: Int {
        Int((Double(pricePerGramCents) * 31.1035).rounded())
    }
}

enum NBPGoldPriceError: LocalizedError {
    case invalidResponse
    case invalidQuote

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "Serwer NBP nie zwrócił poprawnej odpowiedzi."
        case .invalidQuote: return "Odpowiedź NBP nie zawiera poprawnej ceny i daty."
        }
    }
}

protocol GoldPriceFetching {
    func fetchLatest() async throws -> NBPGoldQuote
}

struct NBPGoldPriceClient: GoldPriceFetching {
    private struct Entry: Decodable {
        let data: String
        let cena: Decimal
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchLatest() async throws -> NBPGoldQuote {
        var request = URLRequest(url: URL(string: "https://api.nbp.pl/api/cenyzlota/?format=json")!)
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw NBPGoldPriceError.invalidResponse
        }
        return try Self.decode(data)
    }

    static func decode(_ data: Data) throws -> NBPGoldQuote {
        guard let entry = try JSONDecoder().decode([Entry].self, from: data).first,
              entry.cena > 0 else { throw NBPGoldPriceError.invalidQuote }
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormatter.dateFormat = "yyyy-MM-dd"
        dateFormatter.isLenient = false
        guard entry.data.count == 10, dateFormatter.date(from: entry.data) != nil else {
            throw NBPGoldPriceError.invalidQuote
        }
        var cents = Decimal()
        var rawCents = entry.cena * 100
        NSDecimalRound(&cents, &rawCents, 0, .plain)
        guard cents > 0, cents <= Decimal(Int.max / 32) else {
            throw NBPGoldPriceError.invalidQuote
        }
        return NBPGoldQuote(date: entry.data, pricePerGramCents: NSDecimalNumber(decimal: cents).intValue)
    }
}
