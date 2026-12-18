# Money Map

Money Map is a local macOS 14+ finance application built with SwiftUI. It tracks a household budget, assets, liabilities, insurance, and net worth. Data is stored on the user's computer in `~/Library/Application Support/MyWallet/budget.json`. The internal `MyWallet` module and storage directory are retained for compatibility with existing installations.

## Build

Install Xcode, then run:

```sh
./scripts/build-app.sh
open 'dist/Money Map.app'
```

Run the public test suite with `./scripts/test.sh`.

The repository contains only an empty public `seed.json` and brand graphics. Financial records, historical import files, local builds, and app bundles are excluded from Git. The build script checks that no non-seed JSON enters the app bundle. Keep a backup of your local budget before changing or migrating its format.

## iCloud Drive folder

In **Ustawienia → Miejsce przechowywania danych**, choose a folder in iCloud Drive. Money Map stores `budget.json` there and remembers the folder on this Mac. If the folder has no budget file, the app copies the current budget into it; it never deletes the local original. If the folder already has a budget, the app opens that file and leaves the local one unchanged. On another Mac, choose the same folder to open its budget. If the selected folder is unavailable on launch, the app blocks editing until it can read that file or you select another folder. Switching back to local data is available in settings.

## Finance contexts

The menu at the top of the sidebar switches between finance contexts: the private/family one and any added sole proprietorships (JDG) or limited companies (sp. z o.o.). Each context has its own data; all of them are stored in the same `budget.json`, which now uses file format 2 and cannot be opened by older versions of the app. On the first launch of a version with contexts, the app saves the previous file as `budget-before-contexts.json` in the local backup folder (`~/Library/Application Support/MyWallet`). Contexts can be renamed or removed in **Ustawienia → Konteksty**; the private context cannot be removed.

## Taxes

The **Podatki** section records the taxes and contributions each context pays (for example PIT, CIT, VAT, ZUS or property tax), each with its own frequency and due-date rule. Default deadlines follow Polish rules, and a deadline on a Saturday, Sunday or public holiday moves to the next business day; both can be changed in the tax settings (in Podatki or **Ustawienia → Konteksty**). Amounts are entered by hand or imported from a tax spreadsheet (CSV); Money Map does not calculate taxes. Each payment appears in **Wydatki** in the month of its due date, and marking it paid in either place updates both. Saving taxes upgrades `budget.json` to file format 5, which older versions of the app cannot open; the app first keeps the previous file as `budget-before-taxes.json` in the local backup folder.

## Repository contents

- `Sources/MyWallet/`: SwiftUI app, domain models, storage, and public brand assets.
- `Tests/MyWalletTests/`: tests using synthetic examples.
- `docs/`: earlier product and web-platform blueprints. They describe proposed future work, not the current SwiftUI architecture.

The app has no user accounts or built-in cloud service. When a folder in iCloud Drive is selected, macOS synchronizes its files through the user's iCloud account. Market quotes use external public APIs when requested.
