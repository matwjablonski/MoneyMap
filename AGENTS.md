# Money Map

Local macOS 14+ finance app in SwiftUI, built with Swift Package Manager and no external dependencies. The data folder (`~/Library/Application Support/MyWallet`) and the bundle identifier (`pl.mateuszjablonski.mywallet.poc`) keep the older name `MyWallet`; do not rename them without a migration, because existing installations would lose their data folder and settings. How the app works: `docs/architecture.md`.

## Commands

- `./scripts/test.sh` runs all tests. To run some of them, use `swift test --filter <name>` with the flags from that script.
- `./scripts/build-app.sh` builds `dist/Money Map.app`.

Both need Xcode in `/Applications/Xcode.app`; the tests also need the Command Line Tools. Use the scripts rather than bare `swift build` or `swift test`: they load the macro plugins from their installed paths.

## Private data

The repository is public and the app holds real financial records.

- Never read, change or copy the user's data: `~/Library/Application Support/MyWallet`, or `budget.json` in a folder they selected (such as iCloud Drive).
- Do not launch the app without asking the user. `MONEYMAP_APP_SUPPORT_DIR` (or the older `MYWALLET_APP_SUPPORT_DIR`) moves the data folder, but a remembered iCloud folder is still opened, and saves go there.
- Use only synthetic data in tests, screenshots, commits, issues and pull requests. `seed.json` stays empty.

## Rules for changes

- **Money:** store amounts as `Int` in grosze (`...Cents`), and prices, rates and quantities as scaled `Int` (`...TenThousandths`, `...HundredMillionth...`, `...Units`, `...BasisPoints`). Never store an amount as `Double`. In new code calculate amounts with `Decimal`; `Double` is for formatting, charts, ratios and performance statistics. Some older calculations (such as loans, savings and gold) use `Double` and round to `Int`; do not rewrite them as a side effect. Parse user input with the existing parsers (`Money.parse` and its siblings).
- **Unreadable input:** report it to the user; never guess a value.
- **File format:** older files must still open. New optional fields must decode when missing. Data that older app versions would lose or misread needs a new format version in `MoneyMapFile` (also update `currentFormatVersion`), raised only when such data is first saved, as `updateTaxes` does, and never just by opening a file. It also needs validation in `decode`, a backup in `migrationBackupNames`, a test like the existing ones in `ContextStorageTests.swift`, and an entry in `README.md` and `docs/architecture.md`.
- **Saving:** change data through `BudgetStore` and call `save()`. Use `save(rotatesBackup: false)` when the app, not the user, made the change. Do not write `budget.json` any other way: that skips conflict checks and backups.
- **Contexts:** asynchronous work captures its context ID at the start and writes only there with `updateDocument(in:)`. The user may switch contexts during a download, so do not write its result through `document`.
- **Network:** put each source behind a `...Fetching` protocol and use a stub in tests. Tests never call the network.
- **Structure:** put calculations in model files, not in views, and test them with Swift Testing (`import Testing`). Put new files in the matching `Features/<Area>/` folder, and code shared by the whole app in `Core/`; `BudgetStore+*.swift` files always go in `Core/Store/`, even for one area. Tests use the same areas. Do not add files directly to `Sources/MoneyMap/`.
- **Language:** interface text and error messages are in Polish. Code, comments, commits and `README.md` are in English.
- **Formatting:** match the surrounding code. Do not run `swift format` on existing files.

## Finishing work

- Run the tests and the build before opening a pull request, and state what was not checked, such as the running app or iCloud sync.
- Work on a branch and merge through a pull request. Use Conventional Commits with a feature scope, such as `fix(taxes): ...`.
- Update `README.md` when behavior visible to the user changes, and this file or `docs/architecture.md` when a rule or structure described there changes.
- `docs/archive/` describes an abandoned web version; do not build from it. Do not start work on issues labeled `needs-product-decision` until the user has decided their scope.
