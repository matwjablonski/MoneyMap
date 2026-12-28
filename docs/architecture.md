# Architecture

Money Map is a single-window macOS app. All data is in one JSON file, held in memory by one store. There is no server and no database.

```txt
SwiftUI views  ->  BudgetStore  ->  MoneyMapFile  ->  budget.json
                       ^              contexts[]       (local folder or iCloud Drive)
                       |                document
                 quote clients
```

## Main parts

| Part | Where | Role |
|---|---|---|
| Views | `*Views.swift`, `*Editor.swift`, `BudgetView.swift` | Show data and call the store. A few older files, such as `OverviewFinance.swift`, hold both calculations and views. |
| Store | `BudgetStore.swift` and `BudgetStore+*.swift` | Loads, changes and saves the file; tracks the active context, refreshes and errors. Runs on the main actor. |
| File | `FinanceContext.swift` | `MoneyMapFile`: format version, contexts and their validation. |
| Document | `Budget.swift` | `BudgetDocument`: all data of one context. |
| Domain models | One file per area, such as `Tax.swift`, `Loan.swift`, `Stocks.swift` | Data types, validation and calculations. |
| File access | `BudgetStorage.swift` | Data folder, selected folder, reading, writing and backups. |

## Contexts

A file always has exactly one personal context and any number of sole proprietorships and limited companies. Each context has its own `BudgetDocument`. Shares, valuation, company details and cash reports belong only to limited companies. The active context is remembered on each Mac in `UserDefaults`, not in the file.

Item IDs are unique only within a context, so work that spans contexts uses `ContextScopedID`. A refresh writes to the context it started in. If the data changed during the download, its result is discarded.

## File format

| Version | Added |
|---|---|
| none | A single `BudgetDocument`, before contexts |
| 2 | Contexts |
| 3 | Family shares in companies |
| 4 | Company valuation |
| 5 | Taxes |
| 6 | Cash reports and company details |

A file without a version becomes version 2 when it is first opened. After that, the version rises only when the file starts to use newer data. The app refuses to open a version newer than it knows. Before each of these upgrades it copies the old file to the local data folder as `budget-before-<change>.json`; for contexts and later versions, no upgrade is written if that copy fails.

Smaller changes to the data are migrated on load without a new version.

## Saving

1. The change is made in memory and `save()` is called.
2. The file on disk is compared with the last version this app read or wrote. Differences in JSON formatting do not count.
3. If the file changed, it is not overwritten. The unsaved version is kept as `budget-conflict-<id>.json`, and the user can retry or load the version from disk.
4. Otherwise backups are updated and the file is replaced atomically.

Backups stay on the Mac, also for a selected folder:

- the previous version, replaced by user changes but not by automatic ones;
- one copy a day, for the newest 30 days. This one is best-effort and does not block saving.

For a selected folder, saves run one after another in the background with `NSFileCoordinator`. If the folder cannot be read at launch, editing is blocked. Simultaneous editing on several Macs has not been verified.

## Market data

| Data | Source |
|---|---|
| Stock and ETF prices, dividends, price history | Yahoo Finance |
| Exchange rates, gold, reference rate | NBP |
| Silver | gold-api.com, converted with the NBP rate |
| Crypto | Coinbase |
| Inflation | Eurostat |

Each client sits behind a protocol, so tests use stubs. Price alerts are checked in all contexts at launch, every 30 minutes and after the Mac wakes. Downloaded history is cached in `market-history.json` in the data folder and can be downloaded again.
