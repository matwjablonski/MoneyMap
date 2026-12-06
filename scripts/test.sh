#!/bin/zsh
set -euo pipefail

cd "${0:A:h}/.."
mkdir -p .build/clang-cache

swiftui_plugin="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib"
testing_plugin="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"

CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache" swift test --disable-sandbox \
  -Xswiftc -load-plugin-library -Xswiftc "$swiftui_plugin" \
  -Xswiftc -load-plugin-library -Xswiftc "$testing_plugin"
