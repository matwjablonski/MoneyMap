import Foundation
import Testing
@testable import MoneyMap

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

private func taxDocument() -> BudgetDocument {
    MoneyMapFile.emptyDocument(month: "2026-12")
}

private func payment(_ id: String, tax: String, _ start: String, _ end: String? = nil, amount: Int = 10_000,
                     due: String = "2026-12-21", status: TaxPaymentStatus = .due, paid: String? = nil) -> TaxPayment {
    TaxPayment(id: id, taxID: tax, periodStart: start, periodEnd: end ?? start, amountCents: amount,
               dueDate: due, status: status, paidDate: paid)
}

@Test func taxPaymentsRejectOverlapAndKeepHistoryAcrossFrequencyChange() {
    var document = taxDocument()
    var vat = TaxObligation.make(kind: .vat, contextKind: .soleProprietorship, startPeriod: "2026-01", id: "vat")
    let r1 = document.upsertTax(vat)
    #expect(r1)
    let r2 = document.upsertTaxPayment(payment("p1", tax: "vat", "2026-01", due: "2026-02-25"))
    #expect(r2)
    let r3 = document.upsertTaxPayment(payment("p2", tax: "vat", "2026-02", due: "2026-03-25"))
    #expect(r3)
    let before = document.allTaxPayments
    vat.frequency = .quarterly
    let r4 = document.upsertTax(vat)
    #expect(r4)
    let r5 = document.upsertTaxPayment(payment("q1", tax: "vat", "2026-01", "2026-03", due: "2026-04-27"))
    #expect(!r5)
    let r6 = document.upsertTaxPayment(payment("q2", tax: "vat", "2026-04", "2026-06", due: "2026-07-27"))
    #expect(r6)
    #expect(Array(document.allTaxPayments.prefix(2)) == before)
    #expect(document.allTaxPayments.last?.period.title == "II kw. 2026")
}

@Test func taxValidationRejectsBrokenData() {
    var document = taxDocument()
    let r7 = document.upsertTax(TaxObligation.make(kind: .zus, contextKind: .soleProprietorship,
                                                   startPeriod: "2026-01", id: "zus"))
    #expect(r7)
    let r8 = document.upsertTaxPayment(payment("x", tax: "missing", "2026-01"))
    #expect(!r8)
    let r9 = document.upsertTaxPayment(payment("x", tax: "zus", "2026-03", "2026-02"))
    #expect(!r9)
    let r10 = document.upsertTaxPayment(payment("x", tax: "zus", "2026-01", amount: -1))
    #expect(!r10)
    let r11 = document.upsertTaxPayment(payment("x", tax: "zus", "2026-01", due: "2026-02-30"))
    #expect(!r11)
    let r12 = document.upsertTaxPayment(payment("x", tax: "zus", "2026-01", paid: "2026-02-10"))
    #expect(!r12)
    let r13 = document.upsertTaxPayment(payment("x", tax: "zus", "2026-01", status: .paid, paid: "2026-02-10"))
    #expect(r13)
    var other = TaxObligation.make(kind: .other, contextKind: .personal, startPeriod: "2026-01", id: "o")
    other.name = "  "
    let r14 = document.upsertTax(other)
    #expect(!r14)
    var badEnd = TaxObligation.make(kind: .vat, contextKind: .personal, startPeriod: "2026-05", id: "v")
    badEnd.endPeriod = "2026-04"
    let r15 = document.upsertTax(badEnd)
    #expect(!r15)
    #expect(document.hasValidTaxes)
}

@Test func removingATaxRemovesItsPayments() {
    var document = taxDocument()
    let r16 = document.upsertTax(TaxObligation.make(kind: .zus, contextKind: .soleProprietorship,
                                                   startPeriod: "2026-01", id: "zus"))
    #expect(r16)
    let r17 = document.upsertTax(TaxObligation.make(kind: .vat, contextKind: .soleProprietorship,
                                                   startPeriod: "2026-01", id: "vat"))
    #expect(r17)
    let r18 = document.upsertTaxPayment(payment("z", tax: "zus", "2026-01"))
    #expect(r18)
    let r19 = document.upsertTaxPayment(payment("v", tax: "vat", "2026-01"))
    #expect(r19)
    let r20 = document.removeTax(id: "zus")
    #expect(r20)
    #expect(document.allTaxes.map(\.id) == ["vat"])
    #expect(document.allTaxPayments.map(\.id) == ["v"])
    let r21 = document.removeTax(id: "zus")
    #expect(!r21)
}

@Test func missingPeriodsStartAfterTheLatestPayment() {
    var document = taxDocument()
    let zus = TaxObligation.make(kind: .zus, contextKind: .soleProprietorship, startPeriod: "2026-01", id: "zus")
    let r22 = document.upsertTax(zus)
    #expect(r22)
    for month in 1...10 {
        let period = String(format: "2026-%02d", month)
        let r23 = document.upsertTaxPayment(payment("p\(month)", tax: "zus", period,
                                                  due: zus.dueDate(for: TaxPeriod(start: period, end: period))))
        #expect(r23)
    }
    let missing = document.missingTaxPeriods(asOf: "2026-12-18")
    #expect(missing.map(\.period.start) == ["2026-11", "2026-12"])
    #expect(missing.map(\.dueDate) == ["2026-12-21", "2027-01-20"])
    #expect(missing.allSatisfy { $0.taxID == "zus" })
}

@Test func missingPeriodsIncludeGapsAndTheRestOfASwitchedPeriod() {
    var document = taxDocument()
    var vat = TaxObligation.make(kind: .vat, contextKind: .soleProprietorship, startPeriod: "2026-01", id: "vat")
    let added = document.upsertTax(vat)
    #expect(added)
    for month in [1, 2, 3, 4, 6, 7, 8] {
        let period = String(format: "2026-%02d", month)
        let saved = document.upsertTaxPayment(payment("p\(month)", tax: "vat", period, due: "2026-12-28"))
        #expect(saved)
    }
    #expect(document.missingTaxPeriods(asOf: "2026-12-18").map(\.period.title)
        == ["05.2026", "09.2026", "10.2026", "11.2026", "12.2026"])

    vat.frequency = .quarterly
    let switched = document.upsertTax(vat)
    #expect(switched)
    let missing = document.missingTaxPeriods(asOf: "2026-12-18")
    #expect(missing.map(\.period.title) == ["05.2026", "09.2026", "IV kw. 2026"])
    #expect(missing.map(\.dueDate) == ["2026-06-25", "2026-10-26", "2027-01-25"])
}

@Test func paidTaxSummariesGroupPaidAmountsByPeriodYear() {
    var document = taxDocument()
    let zus = TaxObligation.make(kind: .zus, contextKind: .soleProprietorship, startPeriod: "2025-01", id: "zus")
    let vat = TaxObligation.make(kind: .vat, contextKind: .soleProprietorship, startPeriod: "2025-01", id: "vat")
    let added = [document.upsertTax(zus), document.upsertTax(vat)]
    #expect(added == [true, true])
    let payments = [
        payment("z1", tax: "zus", "2025-11", amount: 100_00, due: "2025-12-22", status: .paid, paid: "2025-12-20"),
        payment("z2", tax: "zus", "2025-12", amount: 150_00, due: "2026-01-20", status: .paid, paid: "2026-01-19"),
        payment("z3", tax: "zus", "2026-01", amount: 200_00, due: "2026-02-20", status: .paid, paid: "2026-02-20"),
        payment("z4", tax: "zus", "2026-02", amount: 999_00, due: "2026-03-20"),
        payment("v1", tax: "vat", "2025-10", "2025-12", amount: 50_00, due: "2026-01-26", status: .remitted, paid: "2026-01-10"),
        payment("v2", tax: "vat", "2026-01", "2026-03", amount: 0, due: "2026-04-27", status: .paid, paid: "2026-04-20"),
        payment("v3", tax: "vat", "2026-04", "2026-06", amount: 300_00, due: "2026-07-27", status: .paid, paid: "2026-07-20"),
    ]
    for item in payments {
        let saved = document.upsertTaxPayment(item)
        #expect(saved)
    }
    let summaries = document.paidTaxSummaries()
    #expect(summaries.map(\.year) == ["2025", "2026"])
    #expect(summaries.map(\.totalCents) == [250_00, 500_00])
    #expect(summaries[0].totals.map(\.taxID) == ["zus"])
    #expect(summaries[0].totals.map(\.count) == [2])
    #expect(summaries[1].totals.map(\.taxID) == ["zus", "vat"])
    #expect(summaries[1].totals.map(\.cents) == [200_00, 300_00])
}
