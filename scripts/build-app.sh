#!/bin/zsh
set -euo pipefail

cd "${0:A:h}/.."
mkdir -p .build/clang-cache dist

swiftui_plugin="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib"
if [[ ! -f "$swiftui_plugin" ]]; then
  print -u2 "Brak modułu SwiftUI z Xcode. Zainstaluj Xcode i uruchom skrypt ponownie."
  exit 1
fi

CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache" swift build --disable-sandbox \
  -Xswiftc -load-plugin-library -Xswiftc "$swiftui_plugin"

app="$PWD/dist/Money Map.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/debug/MoneyMap "$app/Contents/MacOS/MoneyMap"
cp -R .build/debug/MoneyMap_MoneyMap.bundle "$app/Contents/Resources/"

cp "$PWD/Sources/MoneyMap/PublicResources/Brand/MoneyMap.icns" "$app/Contents/Resources/MoneyMap.icns"

if find "$app/Contents/Resources" -type f -name '*.json' ! -name 'seed.json' | grep -q .; then
  print -u2 "Paczka zawiera niepubliczne dane JSON; przerwano budowanie."
  exit 1
fi
# CFBundleIdentifier keeps the old name: macOS ties the remembered budget folder, the active
# context and the notification permission to it.
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Money Map</string>
  <key>CFBundleDisplayName</key><string>Money Map</string>
  <key>CFBundleIconFile</key><string>MoneyMap.icns</string>
  <key>CFBundleIdentifier</key><string>pl.mateuszjablonski.mywallet.poc</string>
  <key>CFBundleExecutable</key><string>MoneyMap</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force --deep --sign - "$app"
rm -rf "$PWD/dist/MyWallet.app"
print "Gotowe: $app"
