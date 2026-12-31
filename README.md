# Money Map

Money Map is a local macOS 14+ finance application built with SwiftUI. It tracks a household budget, assets, liabilities, insurance, and net worth. Data is stored on the user's computer in `~/Library/Application Support/MyWallet/budget.json`. The data folder and the bundle identifier keep the older name `MyWallet` so that existing installations find their data and settings.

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

## Backups

Backups are kept on this Mac in `~/Library/Application Support/MyWallet`, also when the budget is in iCloud Drive:

- `budget-previous.json` (`budget-icloud-previous.json` for a selected folder) holds the budget from before your last change. Automatic price updates do not replace it.
- `backups/budget-YYYY-MM-DD.json` (`backups/budget-icloud-YYYY-MM-DD.json`) holds the budget from before the first save of that day. The newest 30 of each kind are kept.

Before some updates made while opening a local budget, such as importing a data file, the app also saves the previous file next to it as `budget-before-<change>.json`. If that copy fails, the app does not open the budget and shows the reason; fix the cause (for example a full disk) and choose **Ponów odczyt**.

To restore one, quit Money Map, copy the current `budget.json` somewhere safe, and replace it with the chosen backup renamed to `budget.json`. With a selected folder, the file to replace is the one in that folder. Backups can still contain data you have removed from the app, including removed contexts.

## Unreadable dates

If a date in `budget.json` or an imported file cannot be read, the forms for loans, metals, crypto, stocks, movables and insurance show the original text and ask you to choose a date before saving. They do not replace it with today's date. If the contract of an investment policy has such a date, the policy form asks you to correct the contract terms, and its yearly schedule cannot be edited until then. A contract left over in a policy of another type stays in the file unchanged and does not block saving. A file with an unreadable date in taxes or cash reports is not opened at all.

## Finance contexts

The menu at the top of the sidebar switches between finance contexts: the private/family one and any added sole proprietorships (JDG) or limited companies (sp. z o.o.). Each context has its own data; all of them are stored in the same `budget.json`, which uses file format 2 or newer and cannot be opened by versions of the app without contexts. The format rises only when a feature needs it: 3 for family shares in companies, 4 for company valuation, 5 for taxes and 6 for cash reports. On the first launch of a version with contexts, the app saves the previous file as `budget-before-contexts.json` in the local backup folder (`~/Library/Application Support/MyWallet`). Contexts can be renamed or removed in **Ustawienia → Konteksty**; the private context cannot be removed.

## Taxes

The **Podatki** section records the taxes and contributions each context pays (for example PIT, CIT, VAT, ZUS or property tax), each with its own frequency and due-date rule. Default deadlines follow Polish rules, and a deadline on a Saturday, Sunday or public holiday moves to the next business day; both can be changed in the tax settings (in Podatki or **Ustawienia → Konteksty**). Amounts are entered by hand or imported from a tax spreadsheet (CSV, with Polish amounts such as `1.234,56`; the preview lists cells it could not read); Money Map does not calculate taxes. Each payment appears in **Wydatki** in the month of its due date, and marking it paid in either place updates both. Saving taxes upgrades `budget.json` to file format 5, which older versions of the app cannot open; the app first keeps the previous file as `budget-before-taxes.json` in the local backup folder.

## Cash report

A limited company context has a **Raport kasowy** section: a monthly cash report of the company's cash payments only. The first report starts from an opening balance you enter; each next report carries over the previous closing balance, and editing an older report updates the later ones (the editor names them first). Operations do not create entries in **Wydatki**; the current cash balance appears read-only as **Kasa (raport kasowy)** in **Gotówka** and counts towards the company's cash. **Zapisz PDF…** saves the chosen report as an A4 PDF for the accountant, with the company name, address and NIP set in **Ustawienia → Konteksty → Dane spółki**. Saving a cash report or company details upgrades `budget.json` to file format 6, which older versions of the app cannot open; the app first keeps the previous file as `budget-before-cash-report.json` in the local backup folder.

## Repository contents

- `Sources/MoneyMap/`: SwiftUI app, grouped into `App/`, `Core/` (model, storage, store) and `Features/<Area>/`, plus public brand assets.
- `Tests/MoneyMapTests/`: tests using synthetic examples, in matching folders.
- `docs/`: the [architecture](docs/architecture.md) of the current app, feature designs and plans, and an archived proposal for a web version.
- `AGENTS.md`: rules for coding agents, also useful to other contributors.

The app has no user accounts or built-in cloud service. When a folder in iCloud Drive is selected, macOS synchronizes its files through the user's iCloud account. Market quotes come from external public APIs: when requested, when some sections open (such as gold or crypto), and in the background if price alerts are set.
