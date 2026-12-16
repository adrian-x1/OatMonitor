#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
bin=$(swift build -c release --show-bin-path)
app="$PWD/dist/糯米监视器.app"
icons="$PWD/.build/Nuomi.iconset"
mkdir -p "$icons" "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
swift Packaging/Icon.swift "$icons"
iconutil --convert icns --output "$app/Contents/Resources/Nuomi.icns" "$icons"
cp Packaging/Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
sips --resampleWidth 576 Artwork/Bunny.png --out "$app/Contents/Resources/Bunny.png" >/dev/null
install -m 755 "$bin/OatMonitor" "$app/Contents/MacOS/OatMonitor"
helper="$app/Contents/Helpers/NuomiFanService"
install -m 755 "$bin/NuomiFanService" "$helper"
codesign --force --options runtime --identifier local.nuomi.OatMonitor.FanService --sign - "$helper"
digest=$(/usr/bin/openssl dgst -sha256 -r "$helper" | /usr/bin/cut -d ' ' -f 1)
/usr/bin/plutil -insert NuomiFanSHA256 -string "$digest" "$app/Contents/Info.plist"
codesign --force --options runtime --sign - "$app"
codesign --verify --strict "$helper"
codesign --verify --strict --verbose=2 "$app"
echo "$app"
