import Foundation
import Testing
@testable import MoneyMap

@Test func stockFXUsesHistoricalNBPRateAndRoundsToGrosz() throws {
    let response = Data(#"{"table":"A","code":"USD","rates":[{"effectiveDate":"2024-03-29","mid":3.98},{"effectiveDate":"2024-04-02","mid":4.0009}]}"#.utf8)
    let quote = try NBPStockFXClient.decode(response, currency: .usd, onOrBefore: "2024-04-02")
    #expect(quote.effectiveDate == "2024-04-02")
    #expect(quote.convertedCents(1_500) == 6_001)
    let earlier = try NBPStockFXClient.decode(response, currency: .usd, onOrBefore: "2024-04-01")
    #expect(earlier.effectiveDate == "2024-03-29")
    #expect(NBPStockFXClient.url(currency: .usd, on: LoanDates.parse("2024-04-02")!)?.absoluteString ==
            "https://api.nbp.pl/api/exchangerates/rates/a/usd/2024-03-19/2024-04-02/?format=json")
    #expect(throws: StockFXError.self) {
        try NBPStockFXClient.decode(response, currency: .eur, onOrBefore: "2024-04-02")
    }
}

@Test func stockFXSupportsHistoricalGBP() throws {
    let response = Data(#"{"table":"A","code":"GBP","rates":[{"effectiveDate":"2024-03-29","mid":5.01},{"effectiveDate":"2024-04-02","mid":5.0241}]}"#.utf8)
    let quote = try NBPStockFXClient.decode(response, currency: .gbp, onOrBefore: "2024-04-02")
    #expect(quote.effectiveDate == "2024-04-02")
    #expect(quote.convertedCents(1_500) == 7_536)
    #expect(NBPStockFXClient.url(currency: .gbp, on: LoanDates.parse("2024-04-02")!)?.absoluteString ==
            "https://api.nbp.pl/api/exchangerates/rates/a/gbp/2024-03-19/2024-04-02/?format=json")
}

@Test func stockFXUsesGBPRateForGBpAndConvertsPenceOnce() throws {
    let response = Data(#"{"table":"A","code":"GBP","rates":[{"effectiveDate":"2024-04-02","mid":5.3195}]}"#.utf8)
    let quote = try NBPStockFXClient.decode(response, currency: .gbpPence,
                                             onOrBefore: "2024-04-02")
    #expect(quote.currency == .gbpPence)
    #expect(quote.convertedCents(10_000) == 532) // 100,00 GBp = 1 GBP
    #expect(quote.convertedCents(126_750) == 6_742)
    #expect(NBPStockFXClient.url(currency: .gbpPence,
                                on: LoanDates.parse("2024-04-02")!)?.absoluteString ==
            "https://api.nbp.pl/api/exchangerates/rates/a/gbp/2024-03-19/2024-04-02/?format=json")
}
