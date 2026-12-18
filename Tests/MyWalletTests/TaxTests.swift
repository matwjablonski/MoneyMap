import Foundation
import Testing
@testable import MyWallet

@Test func easterAndHolidays() {
    #expect(TaxCalendar.easterSunday(year: 2024) == "2024-03-31")
    #expect(TaxCalendar.easterSunday(year: 2025) == "2025-04-20")
    #expect(TaxCalendar.easterSunday(year: 2026) == "2026-04-05")
    #expect(TaxCalendar.easterSunday(year: 2027) == "2027-03-28")
    #expect(TaxCalendar.publicHolidays(year: 2026).isSuperset(of: ["2026-04-06", "2026-06-04", "2026-12-24"]))
    #expect(!TaxCalendar.publicHolidays(year: 2024).contains("2024-12-24"))
    #expect(TaxCalendar.firstBusinessDay(onOrAfter: "2025-12-24") == "2025-12-29")
    #expect(TaxCalendar.firstBusinessDay(onOrAfter: "2026-04-04") == "2026-04-07")
    #expect(TaxCalendar.firstBusinessDay(onOrAfter: "2026-06-15") == "2026-06-15")
    #expect(!TaxCalendar.isBusinessDay("2026-11-11"))
}

@Test func defaultDueDatesFollowPolishRules() {
    let cit = TaxObligation.make(kind: .citAdvance, contextKind: .limitedCompany, startPeriod: "2024-01")
    #expect(cit.dueDate(for: TaxPeriod(start: "2024-03", end: "2024-03")) == "2024-04-22")
    let vatQ = TaxObligation.make(kind: .vat, contextKind: .limitedCompany, frequency: .quarterly, startPeriod: "2025-01")
    #expect(vatQ.dueDate(for: TaxPeriod(start: "2025-10", end: "2025-12")) == "2026-01-26")
    #expect(TaxObligation.make(kind: .zus, contextKind: .limitedCompany, startPeriod: "2026-01")
        .dueDate(for: TaxPeriod(start: "2026-05", end: "2026-05")) == "2026-06-15")
    #expect(TaxObligation.make(kind: .zus, contextKind: .soleProprietorship, startPeriod: "2026-01")
        .dueDate(for: TaxPeriod(start: "2026-05", end: "2026-05")) == "2026-06-22")
    #expect(TaxObligation.make(kind: .pitAnnual, contextKind: .personal, startPeriod: "2025-01")
        .dueDate(for: TaxPeriod(start: "2025-01", end: "2025-12")) == "2026-04-30")
    #expect(TaxObligation.make(kind: .citAnnual, contextKind: .limitedCompany, startPeriod: "2025-01")
        .dueDate(for: TaxPeriod(start: "2025-01", end: "2025-12")) == "2026-03-31")
    var unshifted = TaxObligation.make(kind: .zus, contextKind: .soleProprietorship, startPeriod: "2026-01")
    unshifted.dueRule.shiftsToBusinessDay = false
    #expect(unshifted.dueDate(for: TaxPeriod(start: "2026-05", end: "2026-05")) == "2026-06-20")
    var lastDay = cit
    lastDay.dueRule.day = 31
    #expect(lastDay.dueDate(for: TaxPeriod(start: "2026-01", end: "2026-01")) == "2026-03-02")
}

@Test func periodsPerFrequency() {
    let vatQ = TaxObligation.make(kind: .vat, contextKind: .soleProprietorship, frequency: .quarterly, startPeriod: "2026-02")
    let quarters = vatQ.periods(from: "2026-01", through: "2026-07")
    #expect(quarters.map(\.start) == ["2026-01", "2026-04", "2026-07"])
    #expect(quarters.map(\.title) == ["I kw. 2026", "II kw. 2026", "III kw. 2026"])
    let property = TaxObligation.make(kind: .propertyTax, contextKind: .personal, startPeriod: "2026-01")
    let installments = property.periods(from: "2026-01", through: "2026-12")
    #expect(installments.map(\.start) == ["2026-03", "2026-05", "2026-09", "2026-11"])
    #expect(installments.map(property.dueDate) == ["2026-03-16", "2026-05-15", "2026-09-15", "2026-11-16"])
    let zus = TaxObligation.make(kind: .zus, contextKind: .limitedCompany, startPeriod: "2026-03")
    #expect(zus.periods(from: "2026-01", through: "2026-04").map(\.start) == ["2026-03", "2026-04"])
    #expect(zus.periods(from: "2026-01", through: "2026-04").first?.title == "03.2026")
    let annual = TaxObligation.make(kind: .pitAnnual, contextKind: .personal, startPeriod: "2025-01")
    #expect(annual.periods(from: "2025-06", through: "2026-02").map(\.title) == ["2025", "2026"])
}

@Test func defaultsDependOnTheContextKind() {
    #expect(TaxKind.offered(for: .personal) == [.pitAnnual, .propertyTax, .other])
    #expect(TaxKind.offered(for: .limitedCompany).contains(.citAdvance))
    #expect(!TaxKind.offered(for: .soleProprietorship).contains(.citAdvance))
    let property = TaxObligation.make(kind: .propertyTax, contextKind: .limitedCompany, startPeriod: "2026-01")
    #expect(property.frequency == .monthly)
    #expect(property.dueDate(for: TaxPeriod(start: "2026-02", end: "2026-02")) == "2026-02-16")
    #expect(TaxObligation.make(kind: .other, contextKind: .personal, startPeriod: "2026-01", name: "Opłata").name == "Opłata")
}
