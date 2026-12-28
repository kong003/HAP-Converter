#!/bin/bash
# Baut build/HAP Converter.app samt FFmpeg. Anderes FFmpeg: FFMPEG=/pfad/ffmpeg scripts/build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."
FFMPEG="${FFMPEG:-$(command -v ffmpeg || true)}"
[ -x "$FFMPEG" ] || { echo "FFmpeg nicht gefunden. Pfad mit FFMPEG=… angeben." >&2; exit 1; }
"$FFMPEG" -hide_banner -h encoder=hap 2>/dev/null | grep -q hap_q || { echo "Dieses FFmpeg kann kein HAP kodieren (libsnappy fehlt)." >&2; exit 1; }
if otool -L "$FFMPEG" | tail -n +2 | grep -qvE '^\s+(/usr/lib|/System)/'; then
  echo "Dieses FFmpeg hängt von weiteren Bibliotheken ab und lässt sich nicht einpacken. Nötig ist ein statischer Build." >&2; exit 1
fi

swift build -c release --product HAPConverter
APP="build/HAP Converter.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/HAPConverter "$APP/Contents/MacOS/"
cp -L "$FFMPEG" "$APP/Contents/Resources/ffmpeg"
chmod 755 "$APP/Contents/Resources/ffmpeg"
if [ ! -f build/AppIcon.icns ] || [ scripts/make-icon.swift -nt build/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
  rm -r build/AppIcon.iconset
fi
cp build/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.hap-converter.app</string>
<key>CFBundleName</key><string>HAP Converter</string>
<key>CFBundleExecutable</key><string>HAPConverter</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>de</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.video</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Video</string><key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>None</string>
<key>LSItemContentTypes</key><array><string>public.movie</string><string>public.image</string><string>public.folder</string></array>
</dict></array>
</dict></plist>
P
codesign --force --sign - "$APP/Contents/Resources/ffmpeg"
codesign --force --sign - "$APP"
echo "Fertig: $APP"
