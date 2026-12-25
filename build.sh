#!/bin/zsh
# Builds "build/Focus Timer.app". Extra arguments go to swift build,
# e.g. ./build.sh --arch arm64 --arch x86_64 for a universal app.
set -euo pipefail
cd "${0:A:h}"

swift build -c release --product FocusTimer "$@"
app="build/Focus Timer.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release "$@" --show-bin-path)/FocusTimer" "$app/Contents/MacOS/"

icons="$(mktemp -d)/AppIcon.iconset"
mkdir "$icons"
swift scripts/make-icon.swift "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.focustimer</string>
<key>CFBundleName</key><string>Focus Timer</string>
<key>CFBundleExecutable</key><string>FocusTimer</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1.1</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
</dict></plist>
PLIST

codesign --force --sign - "$app"
echo "Built $PWD/$app"
