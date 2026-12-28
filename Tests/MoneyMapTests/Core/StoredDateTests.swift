import Foundation
import Testing
@testable import MoneyMap

@Test(arguments: ["2024-02-31", "", "2024-01-10x", "10.01.2024", "2024", "abc",
                  "24-01-05", "5-1-24", "2024-1-5", "2024/01/10", " 2024-01-05", "20245-01-10", "2024-+1-05"])
func unreadableDateIsNeverReplacedWithToday(_ text: String) {
    #expect(LoanDates.parse(text) == nil)
    var input = StoredDateInput(text)
    #expect(input.date == nil)
    #expect(input.text == nil)
    #expect(input.unreadableText == text)
    #expect(input.warning != nil)
    input.startChoosing()
    #expect(input.text == LoanDates.format(Date()))
    // The original text stays visible while the user corrects it.
    #expect(input.unreadableText == text)
}

@Test func readableDateIsKeptUnchanged() {
    let input = StoredDateInput("2024-02-29")
    #expect(input.text == "2024-02-29")
    #expect(input.warning == nil)
}

@Test func everyDayRoundTripsInZonesWithoutMidnightOnSomeDays() throws {
    for name in ["Africa/Cairo", "America/Santiago", "Asia/Beirut", "Europe/Warsaw", "Pacific/Kiritimati"] {
        let formatter = LoanDates.makeFormatter(in: try #require(TimeZone(identifier: name)))
        for month in 1...12 {
            for day in 1...TaxMonth.lastDay(of: String(format: "2024-%02d", month)) {
                let text = String(format: "2024-%02d-%02d", month, day)
                #expect(LoanDates.parse(text, using: formatter).map(formatter.string) == text, "\(name) \(text)")
            }
        }
        #expect(LoanDates.parse("2024-02-31", using: formatter) == nil)
    }
}

@Test func choosingADateStartsInsideTheAllowedRange() throws {
    let first = try #require(LoanDates.parse("2024-03-01")), last = try #require(LoanDates.parse("2024-03-31"))
    var input = StoredDateInput("2024-03-99")
    input.startChoosing(in: first...last, today: try #require(LoanDates.parse("2024-05-10")))
    #expect(input.text == "2024-03-31")
    input.startChoosing(in: first...last, today: try #require(LoanDates.parse("2024-01-10")))
    #expect(input.text == "2024-03-01")
    input.startChoosing(in: first...last, today: try #require(LoanDates.parse("2024-03-15")))
    #expect(input.text == "2024-03-15")
}

@Test func repeatEndDateIsNotGuessedFromAnUnreadableDueDate() throws {
    let today = try #require(LoanDates.parse("2026-12-05"))
    func installment(_ dates: [String]) -> LiabilityInstallment {
        LiabilityInstallment(id: "i", name: "Example", plannedAmountCents: 100, parts: dates.enumerated().map { index, date in
            LiabilityPaymentPart(id: "\(index)", name: "Part", dueDate: date, amountCents: 100,
                                 balanceReductionCents: 0, isPaid: false)
        })
    }
    #expect(installment(["2026-01-10", "2026-02-10"]).suggestedRepeatEndDate(today: today) == "2027-02-10")
    #expect(installment([]).suggestedRepeatEndDate(today: today) == "2027-12-05")
    #expect(installment(["2026-02-31"]).suggestedRepeatEndDate(today: today) == "")
}

@Test func suggestedDateReplacesOnlyAMissingOne() throws {
    let today = try #require(LoanDates.parse("2026-12-28"))
    let missing = StoredDateInput(nil, suggesting: today)
    #expect(missing.text == "2026-12-28")
    #expect(missing.warning == nil)
    let unreadable = StoredDateInput("2024-02-31", suggesting: today)
    #expect(unreadable.text == nil)
    #expect(unreadable.unreadableText == "2024-02-31")
    #expect(StoredDateInput("2024-02-29", suggesting: today).text == "2024-02-29")
    // Without a readable start, the end of a period is not suggested either.
    let end = StoredDateInput(nil, suggesting: unreadable.lastDay(ofYears: 1))
    #expect(end.text == nil)
    #expect(end.warning != nil)
}

@Test(arguments: [("2026-12-28", 1, "2027-12-27"), ("2024-02-29", 1, "2025-02-27"), ("2026-01-01", 30, "2055-12-31")])
func periodEndsTheDayBeforeItsAnniversary(start: String, years: Int, end: String) {
    #expect(StoredDateInput(start).lastDay(ofYears: years).map(LoanDates.format) == end)
}
