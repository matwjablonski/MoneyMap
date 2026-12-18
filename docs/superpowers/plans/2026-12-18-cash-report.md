# Raport kasowy spółki Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Monthly cash reports for a limited company, counted as the company's cash, exportable to PDF.

**Architecture:** `CashReport` values are stored per context in `BudgetDocument.cashReports`. Balances, totals and the cash balance on a date are derived from them, never stored. Company header data lives on `FinanceContext.companyDetails`. Format 6 guards both. The PDF is rendered from SwiftUI page views with `ImageRenderer` into a PDF context, one page at a time.

**Tech Stack:** Swift Package (macOS 14+), SwiftUI, Swift Testing, PDFKit (tests only), AppKit `NSSavePanel`.

**Spec:** `docs/superpowers/specs/2026-12-18-cash-report-design.md`

## Global Constraints

- Only contexts of kind `.limitedCompany` may hold `cashReports` or `companyDetails`. The file is rejected otherwise.
- Amounts are integer cents in PLN. Dates are `yyyy-MM-dd` and months are `yyyy-MM`, the same as the tax code (`TaxCalendar`, `TaxMonth`, `PropertyPeriod.isValid`).
- `MoneyMapFile.cashReportFormatVersion = 6` and `currentFormatVersion = 6`. The first save with cash data writes the backup `budget-before-cash-report`.
- Tests use synthetic data only. Never read `~/Downloads` or the real `~/Library/Application Support/MyWallet`. On-screen checks use an isolated app copy: a different bundle id, ad-hoc signing and `MYWALLET_APP_SUPPORT_DIR` set to a scratch folder.
- UI text is in Polish. Labels: section „Raport kasowy”, cash position „Kasa (raport kasowy)”, button „Zapisz PDF…”, PDF file name `Raport kasowy MM-rrrr.pdf`.
- Test command: `./scripts/test.sh`. App build: `./scripts/build-app.sh`.

## Review Focus

1. Editing an older report when later ones exist: later carried-over balances update, and the warning names exactly the later report numbers.
2. An entry dated outside its report's month, or with both or neither of income/expense set: rejected, and nothing changes.
3. A negative running balance: it is saved and shown in parentheses in the PDF, and it counts as 0 in the overview and the family balance.
4. A long report of 60+ rows: the PDF has several pages, column headers repeat on each page, the summary appears only on the last page, and every page has a page number.
5. The cash register balance before the first report's month is `nil`, so no "Kasa" line appears. On a date inside a month, only entries up to that date count.

---

### Task 1: Cash report model and calculations

**Files:**
- Create: `Sources/MyWallet/CashReport.swift`
- Modify: `Sources/MyWallet/Budget.swift` (add `var cashReports: [CashReport]? = nil` to `BudgetDocument`)
- Test: `Tests/MyWalletTests/CashReportTests.swift`

**Interfaces:**
- Produces:
  - `struct CashReportEntry: Codable, Equatable, Identifiable { id, date, documentNumber, counterparty, description, costType: String; incomeCents, expenseCents: Int; var isValid(in month: String) -> Bool }`
  - `struct CashReport: Codable, Equatable, Identifiable { month: String; openingBalanceCents: Int?; entries: [CashReportEntry]; id = month; number -> "MM/yyyy"; periodTitle -> "01.MM.yyyy – dd.MM.yyyy" }`
  - `struct CashReportRow { lp: Int; entry: CashReportEntry; balanceCents: Int }`
  - `struct CashReportSummary { report: CashReport; carriedOverCents: Int; rows: [CashReportRow]; incomeCents: Int; expenseCents: Int; closingCents: Int; totalCents: Int /* carriedOver + income == expense + closing */ }`
  - `extension BudgetDocument`:
    - `allCashReports` (sorted by month)
    - `hasValidCashReports: Bool`
    - `cashReportSummary(month:) -> CashReportSummary?`
    - `nextCashReportMonth: String?` (nil when there are no reports)
    - `addCashReport(month:openingBalanceCents:) -> Bool`
    - `removeLastCashReport() -> Bool`
    - `upsertCashReportEntry(_:month:) -> Bool`
    - `removeCashReportEntry(id:month:) -> Bool`
    - `setCashOpeningBalance(_:) -> Bool`
    - `cashReportsAffected(byChangeIn month:) -> [CashReport]` (the reports after `month`)
    - `cashRegisterBalance(asOf date: String) -> Int?`
    - `cashCostTypes: [String]` (distinct, non-empty, sorted)

- [ ] **Step 1: Write the failing tests** in `CashReportTests.swift`:
  - `summaryMatchesTheSheetExample`: opening 12_345_67, one expense of 30_00 on 2026-11-16 → rows `[balance 12_315_67]`, incomeCents 0, expenseCents 30_00, closing 12_315_67, total 12_345_67, number "11/2026", periodTitle "01.11.2026 – 30.11.2026".
  - `carriedOverBalanceFollowsThePreviousReport`: reports 2026-10 (opening 100_00, income 50_00) and 2026-11 → the 2026-11 carried-over balance is 150_00. After editing the October entry to 70_00, the November carried-over balance is 170_00.
  - `rowsAreOrderedByDateThenInsertion`: two entries on the same day keep their insertion order, and lp runs 1…n.
  - `invalidEntriesAreRejected`: a date outside the month, both amounts > 0, both 0, or a negative amount → `upsert` returns false and the document is unchanged.
  - `reportsFormAGaplessSequence`:
    - `addCashReport` for a month other than `nextCashReportMonth` fails once a report exists;
    - an opening balance on a non-first report fails;
    - `removeLastCashReport` removes only the newest report.
  - `affectedReportsListLaterMonths`: with reports 10, 11 and 12, `cashReportsAffected(byChangeIn: "2026-10")` returns the numbers ["11/2026", "12/2026"].
  - `cashRegisterBalanceAsOfDate`:
    - nil before the first month;
    - on 2026-11-10 only entries dated ≤ 2026-11-10 count;
    - after the last report, the last closing balance.
  - `negativeBalanceIsAllowed`: an expense larger than the balance is saved, and the running balance is negative.
- [ ] **Step 2: Run** `./scripts/test.sh`. Expected: compile failure because `CashReport` is not defined.
- [ ] **Step 3: Implement** the types and the extension in `CashReport.swift`, and add the field in `Budget.swift`.
  - Validation: months use `TaxMonth.isValid`; dates are 10 characters, satisfy `PropertyPeriod.isValid`, and their prefix equals the month.
  - Report months are unique, consecutive and without gaps.
  - Only the first report has a non-nil `openingBalanceCents`.
  - Entry ids are unique within a report.
- [ ] **Step 4: Run** `./scripts/test.sh`. Expected: all tests pass.
- [ ] **Step 5: Commit** `feat(cash-report): model monthly cash reports and balances`.

### Task 2: Storage, company details and format 6

**Files:**
- Modify: `Sources/MyWallet/FinanceContext.swift`, `Sources/MyWallet/BudgetStore.swift` (`migrationBackupNames`)
- Create: `Sources/MyWallet/BudgetStore+CashReport.swift`
- Test: `Tests/MyWalletTests/ContextStorageTests.swift`, `Tests/MyWalletTests/FinanceContextTests.swift`

**Interfaces:**
- Consumes: Task 1, specifically `hasValidCashReports` and `allCashReports`.
- Produces:
  - `struct CompanyDetails: Codable, Equatable { legalName, address, taxID: String; isValid (legalName non-empty; taxID empty or 10 digits after removing spaces and dashes) }`
  - `FinanceContext.companyDetails: CompanyDetails?`
  - `MoneyMapFile.cashReportFormatVersion = 6`
  - `mutating func updateCashReports(contextID:_ change: (inout BudgetDocument) -> Bool) -> Bool`, which works only for `.limitedCompany`
  - `mutating func setCompanyDetails(_:contextID:) -> Bool`
  - `BudgetStore.changeCashReports(contextID: String? = nil, _:) -> Bool`
  - `BudgetStore.setCompanyDetails(_:contextID:) -> Bool`
  - Both store methods follow the `changeTaxes` pattern: `canChangeContexts` → `changeContexts` → `save()` → `!hasPendingSave`.

- [ ] **Step 1: Write the failing tests**:
  - `cashReportsRaiseTheFormatToSixAndRoundTrip`
  - `cashReportsOutsideACompanyAreRejected`, covering both the file decode and `updateCashReports` on a JDG context
  - `cashReportsInAnOlderFormatAreRejected`, with format 5 and reports present
  - `companyDetailsRoundTripAndRequireACompany`
  - `cashReportUpgradeKeepsPreviousFileInLocalBackup`, modelled on `taxesUpgradeKeepsPreviousCloudFileInLocalBackup`
  - Change the existing "newer format" tests from 6 to 7.
- [ ] **Step 2: Run** `./scripts/test.sh`. Expected: compile failure, then the assertion failures.
- [ ] **Step 3: Implement**:
  - decode guard: reports or details require version ≥ 6, `.limitedCompany`, and valid data;
  - the update methods raise `formatVersion` when data is present;
  - the backup name.
- [ ] **Step 4: Run** `./scripts/test.sh`. Expected: all tests pass.
- [ ] **Step 5: Commit** `feat(cash-report)!: store cash reports and company details in format 6`, with a `BREAKING CHANGE:` footer saying older app versions cannot open the file.

### Task 3: Cash register in Gotówka, overview and family balance

**Files:**
- Modify: `Sources/MyWallet/OverviewFinance.swift`, `Sources/MyWallet/Family.swift`, `Sources/MyWallet/CashViews.swift`
- Test: `Tests/MyWalletTests/CashReportTests.swift`, plus the existing overview and family test files as needed

**Interfaces:**
- Consumes: `cashRegisterBalance(asOf:)`, with the date formatted by `LoanDates.format`.
- Produces:
  - the overview "Gotówka" asset includes `max(0, balance)`;
  - the family item has id `"cash-register"`, name „PLN · Kasa (raport kasowy)”, and `valueCents` `max(0, balance)`; it is omitted when `nil`;
  - a read-only card in `CashViews` with the button „Otwórz raport kasowy”, which sets the section to `.cashReport` through the same navigation mechanism the tax icon uses.

- [ ] **Step 1: Write the failing tests**:
  - `overviewCashIncludesTheCashRegister`, where a 500_00 balance adds 500_00 to the "Gotówka" asset;
  - `negativeCashRegisterCountsAsZero`;
  - `familyBalanceListsTheCashRegister`.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.** In the overview, the "Gotówka" asset also appears when the only cash is the register.
- [ ] **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(cash-report): count the cash register as company cash`.

### Task 4: PDF export

**Files:**
- Create: `Sources/MyWallet/CashReportPDF.swift`
- Test: `Tests/MyWalletTests/CashReportPDFTests.swift`

**Interfaces:**
- Consumes: `CashReportSummary`, `CompanyDetails?`
- Produces:
  - `@MainActor enum CashReportPDF { static func data(summary: CashReportSummary, company: CompanyDetails?, companyName: String) -> Data; static func fileName(for report: CashReport) -> String /* "Raport kasowy 11-2026.pdf" */; static let rowsPerPage = 25 }`
  - `CashReportFormat.amount(_ cents: Int) -> String`: Polish grouping with a dot, a comma before the decimals and the " PLN" suffix ("12.345,67 PLN"); negative amounts in parentheses ("(30,00 PLN)").

- [ ] **Step 1: Write the failing tests**:
  - `amountsUseTheSheetFormat`
  - `pdfContainsHeaderRowsAndSummary`, which reads the PDF with `PDFDocument(data:)` and expects:
    - 1 page;
    - the text "Raport kasowy nr 11/2026", the company NIP, "Testpol", "z przeniesienia", "Razem obroty", "12.315,67 PLN".
  - `longReportsSpanPagesWithRepeatedHeader`, with 60 rows:
    - pageCount == 3;
    - every page has "Nr dokumentu" and "Strona n z 3";
    - only the last page has "Razem obroty".
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement** with A4 landscape (842×595 pt), rendering a SwiftUI page view per page with `ImageRenderer.render` into a `CGContext` PDF.
- [ ] **Step 4: Run.** Expected: PASS. If `ImageRenderer` text cannot be extracted by PDFKit, note a Ruling, keep the page-count assertions and check the text on screen.
- [ ] **Step 5: Commit** `feat(cash-report): export a cash report as PDF`.

### Task 5: Raport kasowy section, editors and company details

**Files:**
- Create: `Sources/MyWallet/CashReportViews.swift`
- Modify: `Sources/MyWallet/BudgetView.swift` (add `Section.cashReport = "Raport kasowy"` with symbol "banknote" and `usesMonth` false, placed after `.cash`; the sidebar shows it only when the active context is `.limitedCompany`, and `section` falls back to `.overview` when the context changes), `Sources/MyWallet/ContextViews.swift` (a „Dane spółki” button on company rows that opens a sheet with nazwa, adres and NIP)
- Test: covered by earlier tasks; the views are checked on screen.

**Interfaces:**
- Consumes: Tasks 1, 2 and 4.

- [ ] **Step 1: Build the workspace view.**
  - Empty state with „Utwórz pierwszy raport”, where you pick the month and the opening balance.
  - Report picker with the newest report as the default, plus „Nowy raport” for the next month.
  - Header with the number, the period and the company data, or a hint linking to the settings.
  - Table: Lp, Data, Nr dokumentu, Kontrahent, Opis, Rodzaj kosztu, Przychód, Rozchód, Stan kasy, an edit button, and the „z przeniesienia” row.
  - Summary block.
  - „Dodaj operację”.
  - „Zapisz PDF…” opens an `NSSavePanel` with the default file name and writes `CashReportPDF.data`.
  - „Usuń raport”, shown only on the last report, with a confirmation.
- [ ] **Step 2: Build the entry editor.**
  - Fields:
    - a date limited to the month;
    - text fields;
    - „Rodzaj kosztu” as a text field with a menu of `cashCostTypes`;
    - a segmented control for Przychód or Rozchód, plus the amount.
  - It shows a validation error.
  - When later reports exist, it shows the warning „Zmienią się stany w raportach: 12/2026, 01/2027.” and still saves.
  - It warns about a negative balance after saving.
  - Deleting an entry asks for confirmation.
- [ ] **Step 3: Run** `./scripts/test.sh` and `./scripts/build-app.sh`. Expected: tests pass and the build exits with 0.
- [ ] **Step 4: Check on screen** in the isolated app copy with synthetic data:
  - the section exists only in Spółka;
  - create a report and add an entry, and the balances match;
  - the Gotówka card and the overview cash are correct;
  - the warning appears when editing an older report;
  - save the PDF to the scratch folder and open it to look at it.
- [ ] **Step 5: Commit** `feat(cash-report): add the Raport kasowy section with PDF export`.

### Task 6: Documentation and final review

- [ ] **Step 1:** Add a README paragraph „Raport kasowy”: company only, cash payments only, kept separate from Wydatki, counted as cash, PDF export, format 6 and the `budget-before-cash-report.json` backup. Commit `docs(cash-report): describe the cash report and format 6`.
- [ ] **Step 2:** Run the whole-branch review with the `reviewer` subagent.
