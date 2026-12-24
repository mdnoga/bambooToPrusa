#!/bin/zsh
# Builds the app and installs it to ~/Applications.
set -eu
cd "${0:a:h}/.."
swift build -c release --scratch-path .build-release --product MakerWorldToPrusa
APP=.build-release/MakerWorldToPrusa.app; rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build-release/release/MakerWorldToPrusa "$APP/Contents/MacOS/"
SET=.build-release/AppIcon.iconset; rm -rf "$SET"; mkdir -p "$SET"; swift scripts/icon.swift .build-release/icon.png
for s in 16 32 128 256 512; do
  sips -z $s $s .build-release/icon.png --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) .build-release/icon.png --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>MakerWorld to Prusa</string>
<key>CFBundleDisplayName</key><string>MakerWorld to Prusa</string>
<key>CFBundleIdentifier</key><string>local.makerworld-to-prusa</string>
<key>CFBundleExecutable</key><string>MakerWorldToPrusa</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>Open in Bambu Studio links</string>
<key>CFBundleURLSchemes</key><array><string>bambustudioopen</string><string>bambustudio</string></array>
</dict></array>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>3MF</string>
<key>CFBundleTypeExtensions</key><array><string>3mf</string></array>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
</dict></array>
</dict></plist>
P
codesign --force --sign - "$APP"
DEST="$HOME/Applications/MakerWorld to Prusa.app"; mkdir -p "$HOME/Applications"
rm -rf "$DEST"; cp -R "$APP" "$DEST"; rm -rf "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
echo "Installed: $DEST"
