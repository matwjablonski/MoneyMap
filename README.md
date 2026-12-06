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

## Repository contents

- `Sources/MyWallet/`: SwiftUI app, domain models, storage, and public brand assets.
- `Tests/MyWalletTests/`: tests using synthetic examples.
- `docs/`: earlier product and web-platform blueprints. They describe proposed future work, not the current SwiftUI architecture.

The app has no user accounts or cloud synchronization. Market quotes use external public APIs when requested; financial records remain local.
