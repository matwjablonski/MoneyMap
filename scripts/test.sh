#!/bin/zsh
set -euo pipefail

cd "${0:A:h}/.."
mkdir -p .build/clang-cache

# Tests never touch the real ~/Library/Application Support/MyWallet: the app's data folder
# points to a fresh temporary folder that is removed afterwards.
app_support_dir="$(mktemp -d "${TMPDIR:-/tmp}/MyWalletTests.XXXXXX")"
trap 'rm -rf "$app_support_dir"' EXIT
export MYWALLET_APP_SUPPORT_DIR="$app_support_dir"

swiftui_plugin="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib"
testing_plugin="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"

CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache" swift test --disable-sandbox \
  -Xswiftc -load-plugin-library -Xswiftc "$swiftui_plugin" \
  -Xswiftc -load-plugin-library -Xswiftc "$testing_plugin"
