#!/bin/sh
# Empacota o SkillManager como .app SEM Xcode: build release do SwiftPM + Info.plist + assinatura ad-hoc.
# Saida: build/SkillManager.app (pasta build/ e ignorada pelo git). Rodar da raiz do repo: Scripts/package_app.sh
# ponytail: assinatura ad-hoc (roda nesta maquina); para distribuir, Developer ID + notarizacao (macos-spm-app-packaging/references/release.md).
set -eu
cd "$(dirname "$0")/.."

swift build -c release --product SkillManager
BIN="$(swift build -c release --product SkillManager --show-bin-path)/SkillManager"

APP="build/SkillManager.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SkillManager"
# sem simbolos de depuracao: eles trazem os caminhos da maquina de quem compilou (/Users/<nome>/...)
strip -S -x "$APP/Contents/MacOS/SkillManager"

# Icone: desenhado em codigo (scripts/make_icon.swift) e convertido pelo iconutil do sistema.
rm -rf build/AppIcon.iconset
swift scripts/make_icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Skill Manager</string>
  <key>CFBundleDisplayName</key><string>Skill Manager</string>
  <key>CFBundleIdentifier</key><string>dev.menon.skillmanager</string>
  <key>CFBundleExecutable</key><string>SkillManager</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.9</string>
  <key>CFBundleVersion</key><string>11</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleIconFile</key><string>AppIcon</string>
</dict></plist>
PLIST

codesign --force --sign - "$APP"
codesign --verify --verbose=2 "$APP"
echo "pronto: $APP"
