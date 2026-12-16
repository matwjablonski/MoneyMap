# Finance Contexts (step 1: separation) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Split Money Map's single data scope into independent contexts (private/family, JDG, sp. z o.o.) stored in one `budget.json`, with a sidebar switcher; every existing view works only on the active context.

**Architecture:** A new `MoneyMapFile` (format 2) wraps a list of `FinanceContext`, each holding a full `BudgetDocument`. `BudgetStore` publishes the whole file and keeps `document` as a computed get/set view of the active context, so the ~117 view sites do not change. Async operations capture the context they started in and write back only there. Legacy files are wrapped into the private context, backed up locally and rewritten immediately.

**Tech Stack:** Swift 5 / SwiftUI, macOS 14+, Swift Package, Swift Testing (`./scripts/test.sh`).

**Spec:** `docs/superpowers/specs/2026-12-16-finance-contexts-design.md`

## Global Constraints

- One `budget.json`; local or in the selected iCloud Drive folder; existing coordinated write, conflict and load-blocking behavior unchanged.
- Exactly one context of kind `personal`, fixed id `"personal"`, default name `"Prywatny / rodzinny"`; cannot be removed or change kind; name editable.
- `MoneyMapFile`, `FinanceContext`, `FinanceContextKind` and their coding use Foundation only (contract for a future iOS app).
- New contexts start from an empty document built in code with the current month (`yyyy-MM`), never from `seed.json`.
- Legacy file → backup `budget-before-contexts.json` in `localBackupDirectory` (also for iCloud folder files) before the first format-2 write; write happens right after load.
- A result of an async operation started in context X is never written to context Y.
- Active context id remembered per Mac in `UserDefaults` key `MoneyMap.activeContextID`; fallback to `"personal"`.
- Price watches are checked in all contexts; with more than one context the alert title starts with `"<context name>: "`.
- Amounts in grosze (`Int`), ids `String`; UI copy in Polish; tests on synthetic data only (public repo).

## Review Focus

1. Opening an iCloud-folder legacy file (selected folder path, `loadSelectedBudget`, `useBudgetFolder`) must back up and migrate exactly like a local one — the existing code skips backups there. → Task 2 test `legacyFileInSelectedFolderIsBackedUpLocallyAndMigrated`.
2. A save that fails (conflict on disk) must roll back the whole file, including context add/rename/remove, not just the active document. → Task 3 test `failedSaveRollsBackContextChanges`.
3. Removing the active context, or a remembered id missing from the file, must land on the private context instead of an empty or crashing view. → Task 3 tests `removingActiveContextSwitchesToPersonal`, `unknownRememberedContextFallsBackToPersonal`.
4. A file with `formatVersion` newer than 2 (written later by a newer Mac/iOS build) must block editing, not be rewritten as format 2. → Task 1 test `newerFormatIsRejected`, Task 2 test `newerFormatBlocksEditingAndLeavesFileUntouched`.
5. Switching context while a price refresh is in flight must neither write into the new context nor show the old context's error in it. → Task 4 test `goldRefreshFinishingAfterSwitchUpdatesOnlyItsOwnContext`.

---

### Task 1: File model with legacy decoding

**Files:**
- Create: `Sources/MyWallet/FinanceContext.swift`
- Test: `Tests/MyWalletTests/FinanceContextTests.swift`
- Test helper: `Tests/MyWalletTests/TestFileHelpers.swift`

**Interfaces:**
- Produces:
  - `enum FinanceContextKind: String, Codable, CaseIterable { case personal, soleProprietorship, limitedCompany }` with `var title: String` (`"Prywatny / rodzinny"`, `"JDG"`, `"Spółka z o.o."`) and `var symbol: String` (`"house"`, `"briefcase"`, `"building.2"`).
  - `struct FinanceContext: Identifiable, Codable { var id: String; var name: String; var kind: FinanceContextKind; var document: BudgetDocument }`; `static let personalID = "personal"`.
  - `struct MoneyMapFile: Codable { static let currentFormatVersion = 2; var formatVersion: Int; var contexts: [FinanceContext] }`
  - `static func MoneyMapFile.decode(from data: Data) throws -> (file: MoneyMapFile, wasLegacy: Bool)` — format 2 if top-level `formatVersion` exists, else legacy `BudgetDocument` wrapped as personal; throws `MoneyMapFileError.unsupportedFormat(Int)` when `formatVersion > 2`, `MoneyMapFileError.invalidContexts` when not exactly one `personal` or duplicate ids.
  - `init(personal: BudgetDocument)`; `var personal: BudgetDocument { get set }`; `func context(id:) -> FinanceContext?`; `subscript(document id: String) -> BudgetDocument?` (get/set).
  - `mutating func addContext(name: String, kind: FinanceContextKind, month: String) -> String?` (nil for `.personal` or blank name after trimming; returns new UUID id); `mutating func renameContext(id: String, to name: String) -> Bool` (false for blank); `mutating func removeContext(id: String) -> Bool` (false for personal/unknown).
  - `static func emptyDocument(month: String) -> BudgetDocument`.
  - Test helper `func decodedFile(_ data: Data) throws -> MoneyMapFile` and `func decodedPersonal(_ data: Data) throws -> BudgetDocument`.

- [ ] **Step 1: Write failing tests** in `FinanceContextTests.swift`:
  - `legacyDocumentIsWrappedAsPersonalWithoutChange`: encode a sample `BudgetDocument` (months `["2026-12"]`, reserve `["2026-12": 100]`, one entry) → `decode` gives `wasLegacy == true`, one context, id `"personal"`, kind `.personal`, name `"Prywatny / rodzinny"`, and `JSONEncoder` output of `file.personal` equals output of the original.
  - `formatTwoRoundTripsAllContexts`: personal + JDG + company with different reserves → encode → decode gives `wasLegacy == false`, same ids, names, kinds, reserves, same order.
  - `newerFormatIsRejected`: JSON `{"formatVersion":3,"contexts":[]}` throws `.unsupportedFormat(3)`.
  - `fileWithoutPersonalOrWithDuplicateIdsIsRejected`.
  - `addRenameRemoveRules`: add JDG returns id, new doc `months == ["2027-01"]` and no entries; add `.personal` → nil; add `"  "` → nil; rename personal works; rename to blank fails; remove personal fails; remove JDG succeeds.
- [ ] **Step 2: Run** `./scripts/test.sh 2>&1 | grep -E "FinanceContext|error:"` — Expected: compile errors (types not defined).
- [ ] **Step 3: Implement** `FinanceContext.swift` (Foundation only). Detect format with a probe `struct { var formatVersion: Int? }`.
- [ ] **Step 4: Run** `./scripts/test.sh 2>&1 | tail -3` — Expected: all tests pass (329 + new).
- [ ] **Step 5: Commit** — `feat(contexts): model finance contexts in a versioned budget file`

### Task 2: Store loads and saves the context file

**Files:**
- Modify: `Sources/MyWallet/BudgetStore.swift` (state, `init`, `useBudgetFolder`, `adopt`, `loadSelectedBudget`, `save`, `persistRemote`, `retryPendingSave`, `reloadCurrentBudget`, `retryLoad`)
- Modify: tests that decode saved files as `BudgetDocument` (15 files listed by `grep -rln 'decode(BudgetDocument' Tests`) → use `decodedPersonal`.
- Test: `Tests/MyWalletTests/ContextStorageTests.swift`

**Interfaces:**
- Consumes: Task 1.
- Produces:
  - `@Published private(set) var file: MoneyMapFile` (its `didSet` bumps `documentRevision`; remove that from `document`).
  - `@Published private(set) var activeContextID: String` (always an id present in `file`; `"personal"` in this task).
  - `var document: BudgetDocument { get set }` — computed, reads/writes `file[document: activeContextID]`. Use `_modify`-free get/set; performance is fine at this data size.
  - `lastSavedDocument`/`pendingDocument` become `lastSavedFile: MoneyMapFile?` / `pendingFile: MoneyMapFile?`; rollback, recovery copies and conflict files use the whole file encoded as format 2.

- [ ] **Step 1: Write failing tests** in `ContextStorageTests.swift`:
  - `legacyLocalFileIsBackedUpAndRewrittenAsContexts`: write legacy JSON to a temp `budget.json`; `BudgetStore(fileURL:)` → `budget-before-contexts.json` next to it equals the original bytes; the file now decodes with `wasLegacy == false`; `store.document.reserve` equals original.
  - `legacyFileInSelectedFolderIsBackedUpLocallyAndMigrated`: legacy file in `cloud/`; `useBudgetFolder(cloud, rememberSelection: false)` with explicit `localBackupDirectory` → backup exists in the local backup directory (not in `cloud/`), remote file is format 2 after `waitForRemoteSaves()`.
  - `formatTwoFileIsNotBackedUpAgain`: second store on the same file creates no new backup and leaves bytes unchanged.
  - `savingWritesEveryContext`: file with personal + JDG; change `store.document.reserve` (personal active) and `save()` → reloaded file still has JDG unchanged and personal updated.
  - `newerFormatBlocksEditingAndLeavesFileUntouched`: `formatVersion: 3` file → `isLoadBlocked == true`, bytes unchanged.
- [ ] **Step 2: Run** `./scripts/test.sh 2>&1 | grep -E "ContextStorage|error:"` — Expected: failures/compile errors.
- [ ] **Step 3: Implement.** Replace every `JSONDecoder().decode(BudgetDocument.self, …)` / `JSONEncoder().encode(document|snapshot|pendingDocument)` in the store with `MoneyMapFile`. Existing migrations/imports in `init` run on `file.personal` only. Add `wasLegacy` as a migration flag with backup name `budget-before-contexts.json`; backups for this flag go to `localBackupDirectory` in both local and selected-folder modes (create the directory; existing flags keep their current behavior). In selected-folder mode copy the original data (`originalData`) rather than the coordinated file. `useBudgetFolder` validates with `MoneyMapFile.decode`. `persistRemote` takes a `MoneyMapFile` snapshot.
- [ ] **Step 4: Update existing tests** to decode with `decodedPersonal`. Where a test asserted the original fixture bytes stayed unchanged after merely opening a legacy fixture, encode the fixture as format 2 (`MoneyMapFile(personal:)`) instead, so the test keeps its intent. Do not delete assertions.
- [ ] **Step 5: Run** `./scripts/test.sh 2>&1 | tail -3` — Expected: all pass.
- [ ] **Step 6: Commit** — `feat(contexts): store the budget as a file of contexts with a local migration backup`

### Task 3: Switching and managing contexts in the store

**Files:**
- Create: `Sources/MyWallet/BudgetStore+Contexts.swift`
- Modify: `Sources/MyWallet/BudgetStore.swift` (init parameter, `adopt` keeps a valid active id)
- Test: `Tests/MyWalletTests/ContextSwitchingTests.swift`

**Interfaces:**
- Consumes: Tasks 1–2.
- Produces:
  - `BudgetStore.init(..., preferences: UserDefaults = .standard)`; passed to every internal `BudgetStore(...)` reload.
  - `var contexts: [FinanceContext] { file.contexts }`, `var activeContext: FinanceContext`.
  - `var canChangeContexts: Bool` — false when `isLoading || isLoadBlocked || hasPendingSave`.
  - `@discardableResult func switchContext(to id: String) -> Bool` — persists id under `MoneyMap.activeContextID`; clears `goldPriceError`, `silverPriceError`, `cryptoPriceErrors`, `stockPriceErrors`, `stockPriceProgress`, `investmentIncomeRateErrors`; resets `attemptedAutomaticGoldPrice`, `attemptedAutomaticSilverPrice`, `attemptedAutomaticCryptoIDs`.
  - `@discardableResult func addContext(name: String, kind: FinanceContextKind) -> String?` — adds, saves, switches to it.
  - `@discardableResult func renameContext(id: String, to name: String) -> Bool`, `@discardableResult func removeContext(id: String) -> Bool` — save; removing the active one switches to personal.
  - `var monthProvider: () -> String` (defaults to current `yyyy-MM`) for deterministic tests.

- [ ] **Step 1: Write failing tests** (each with its own `UserDefaults(suiteName: UUID().uuidString)!`):
  - `dataEnteredInCompanyStaysInCompany`: add company, set `store.document.reserve["2026-12"] = 900` and add an expense entry, save; switch to personal → reserve and entries equal the originals; switch back → 900 present.
  - `activeContextIsRememberedPerMac`: add JDG; new store on same file + same defaults → `activeContextID` is the JDG id.
  - `unknownRememberedContextFallsBackToPersonal`.
  - `removingActiveContextSwitchesToPersonal`; `personalCannotBeRemoved`.
  - `failedSaveRollsBackContextChanges`: change the file on disk behind the store, then `addContext` → `hasPendingSave == true` and `contexts.count` back to the last saved value.
  - `cannotSwitchWhileSaveIsPending`.
- [ ] **Step 2: Run** — Expected: compile errors.
- [ ] **Step 3: Implement** in `BudgetStore+Contexts.swift`; on init/adopt resolve the remembered id against the file.
- [ ] **Step 4: Run** `./scripts/test.sh 2>&1 | tail -3` — Expected: all pass.
- [ ] **Step 5: Commit** — `feat(contexts): switch, add, rename and remove contexts`

### Task 4: Async results land in their own context

**Files:**
- Modify: `Sources/MyWallet/BudgetStore+Quotes.swift` (`refreshInvestmentIncomeRate`, `refreshGoldPrice`, `refreshSilverPrice`, `refreshStockPrices`, `refreshStockPrice`, `refreshDividendsIfNeeded`/`startDividendRefresh`, `refreshCryptoPrice`), `Sources/MyWallet/BudgetStore+Contexts.swift`
- Test: `Tests/MyWalletTests/ContextIsolationTests.swift`

**Interfaces:**
- Consumes: Task 3.
- Produces:
  - `func document(in contextID: String) -> BudgetDocument?` and `@discardableResult func updateDocument(in contextID: String, _ change: (inout BudgetDocument) -> Bool) -> Bool` (no-op returning false for an unknown id).
  - Each refresh function gains a trailing `in contextID: String? = nil` (nil → `activeContextID` captured at call start) and returns `@discardableResult String?` — the error message, nil on success. All reads after `await` and all writes go through `document(in:)` / `updateDocument(in:)`. Published UI state (`isRefreshing*`, `*Error(s)`, `stockPriceProgress`) is updated only when `contextID == activeContextID` at the moment of the update. Saves still call `save()` (whole file).

- [ ] **Step 1: Write failing tests** with a gated fake client (an `actor`/continuation the test resumes after switching):
  - `goldRefreshFinishingAfterSwitchUpdatesOnlyItsOwnContext`: personal has gold; start `refreshGoldPrice()` as a `Task`, switch to a JDG that also has gold, release the client → personal gold has the new quote, JDG gold unchanged, `goldPriceError == nil` in JDG view.
  - `cryptoRefreshForAssetRemovedByContextSwitchWritesNothing`: crypto asset only in personal; refresh started, switch to company, release → company document unchanged, personal updated.
  - `stockRefreshAfterSwitchKeepsCompanyCatalogUntouched`.
- [ ] **Step 2: Run** — Expected: the new tests fail (results written to the active context).
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `./scripts/test.sh 2>&1 | tail -3` — Expected: all pass, including existing quote/dividend tests.
- [ ] **Step 5: Commit** — `fix(contexts): keep async price results in the context that requested them`

### Task 5: Price watches across all contexts

**Files:**
- Modify: `Sources/MyWallet/BudgetStore+PriceWatch.swift` (`checkPriceWatches`, `refreshPrice(for:)`), `Sources/MyWallet/PriceAlertNotifier.swift` (`PriceAlertText`)
- Test: `Tests/MyWalletTests/PriceWatchMonitorTests.swift` (add cases)

**Interfaces:**
- Consumes: Task 4 (`refresh…(in:) -> String?`, `document(in:)`, `updateDocument(in:)`).
- Produces: `PriceAlertText.title(for alert: PriceAlert, contextName: String?) -> String` — `"\(contextName): \(old title)"` when non-nil. `checkPriceWatches` iterates `file.contexts`; it passes a context name only when `file.contexts.count > 1`. `refreshPrice(for:in:)` uses the returned error instead of reading published error state. `priceWatchErrors` stays keyed by watch id.

- [ ] **Step 1: Write failing tests:**
  - `watchesInPersonalAreCheckedWhileCompanyIsActive`: BTC watch in personal, switch to a new company context, two cycles crossing below average → one alert whose title starts with `"Prywatny / rodzinny: "` and contains `"BTC"`; company document unchanged; personal watch history has the alert.
  - `singleContextAlertTitleHasNoPrefix`: existing scenario → title starts with `"BTC"`.
- [ ] **Step 2: Run** — Expected: fail.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `./scripts/test.sh 2>&1 | tail -3` — Expected: all pass.
- [ ] **Step 5: Commit** — `feat(price-watch): check watches in every context and name the context in alerts`

### Task 6: Context switcher and management UI

**Files:**
- Create: `Sources/MyWallet/ContextViews.swift` (`ContextSwitcher`, `AddContextSheet`, `ManageContextsView`)
- Modify: `Sources/MyWallet/BudgetView.swift` (switcher above the section list), settings view used for `.settings` (add a „Konteksty” group with `ManageContextsView`), `README.md` (one paragraph: contexts; format 2 is not readable by older versions; backup name)

**Interfaces:**
- Consumes: Task 3 store API only.

- [ ] **Step 1: Implement `ContextSwitcher`** — a `Menu` at the top of the sidebar showing the active context's `kind.symbol` + name; items: every context (checkmark on active), divider, „Dodaj kontekst…”, „Zarządzaj kontekstami…”. Disabled when `!store.canChangeContexts`. `accessibilityLabel("Kontekst: \(name)")`. Section selection is kept across switches (`@State section` untouched); per-view selections that reference ids from the old context must fall back gracefully (check views using a `selected…ID` — e.g. liabilities — show the first item or empty state).
- [ ] **Step 2: Implement `AddContextSheet`** — name `TextField`, kind `Picker` with `.soleProprietorship` / `.limitedCompany`, „Dodaj” disabled for blank name; calls `store.addContext`.
- [ ] **Step 3: Implement `ManageContextsView`** — list with inline rename; „Usuń” (not for personal) behind `confirmationDialog("Usunąć kontekst „\(name)”?")` with message „Wszystkie dane tego kontekstu zostaną usunięte bezpowrotnie.” and a destructive button.
- [ ] **Step 4: Build** `./scripts/build-app.sh` — Expected: succeeds, `dist/Money Map.app` produced.
- [ ] **Step 5: Verify in the running app.** The app always opens the real budget (`~/Library/Application Support/MyWallet/budget.json` or the remembered iCloud folder), and launching this build migrates it to format 2. Stop and ask the user before launching; do not launch it on your own. With consent, use the `run` skill and check: switcher shows „Prywatny / rodzinny”; add „Test JDG” (JDG) → empty overview, current month; add an expense, switch back → private data unchanged; rename; delete with confirmation; keyboard: Tab reaches the switcher and the menu opens with Space. Screenshot each state.
- [ ] **Step 6: Run** `./scripts/test.sh 2>&1 | tail -3` — Expected: all pass.
- [ ] **Step 7: Commit** — `feat(contexts): add the context switcher and context management`
