#!/bin/bash
# Compila y ensambla CuySim.app. No publica ni notariza nada.
set -euo pipefail
cd "$(dirname "$0")"

# Otra carpeta: DESTINO=dist/CuySim.app ./build-app.sh
DESTINO="${DESTINO:-CuySim.app}"
mkdir -p "$(dirname "$DESTINO")"
# Se ensambla aparte y se cambia al final: así no se toca una CuySim abierta hasta tener la nueva lista.
TEMPORAL="$(mktemp -d)"
APP="$TEMPORAL/CuySim.app"
VERSION="$(cat VERSION)"
COMPILACION="$(date +%Y%m%d%H%M)"

# Universal por defecto. Para probar más rápido solo en este Mac: RAPIDO=1 ./build-app.sh
ARCOS=(--arch arm64 --arch x86_64)
[ -n "${RAPIDO:-}" ] && ARCOS=(--arch "$(uname -m)")
swift build -c release "${ARCOS[@]}"
BIN="$(swift build -c release "${ARCOS[@]}" --show-bin-path)"

# El CLI va en Helpers: en MacOS, «cuysim» y «CuySim» serían el mismo archivo.
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"/{es,en}.lproj
cp "$BIN/CuySimApp" "$APP/Contents/MacOS/CuySim"
cp "$BIN/cuysim-cli" "$APP/Contents/Helpers/cuysim"
cp LICENSE "$APP/Contents/Resources/"

# Sin símbolos de depuración: guardan las rutas del Mac donde se compiló.
strip -S -x "$APP/Contents/MacOS/CuySim" "$APP/Contents/Helpers/cuysim"

ICONOS="$TEMPORAL/AppIcon.iconset"
swift tools/crear-icono.swift Design/icono-cuy.webp "$ICONOS"
iconutil -c icns "$ICONOS" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>               <string>CuySim</string>
  <key>CFBundleDisplayName</key>        <string>CuySim</string>
  <key>CFBundleIdentifier</key>         <string>com.cuycoders.cuysim</string>
  <key>CFBundleDevelopmentRegion</key>  <string>en</string>
  <key>CFBundleLocalizations</key>      <array><string>es</string><string>en</string></array>
  <key>CFBundleVersion</key>            <string>$COMPILACION</string>
  <key>CFBundleShortVersionString</key> <string>$VERSION</string>
  <key>CFBundleExecutable</key>         <string>CuySim</string>
  <key>CFBundlePackageType</key>        <string>APPL</string>
  <key>CFBundleIconFile</key>           <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key>     <string>14.0</string>
  <key>LSApplicationCategoryType</key>  <string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key>    <true/>
</dict>
</plist>
PLIST

# Firma ad hoc por defecto: vale para este Mac. Para distribuir: ./crear-descarga.sh
if [ -n "${IDENTIDAD:-}" ]; then
  FIRMA=(--force --options runtime --timestamp --sign "$IDENTIDAD")
else
  FIRMA=(--force --sign -)
fi
codesign "${FIRMA[@]}" "$APP/Contents/Helpers/cuysim"
codesign "${FIRMA[@]}" "$APP"
codesign --verify --strict --deep "$APP"

# La versión anterior se aparta entera: si está abierta, sigue funcionando hasta que se cierre.
[ -e "$DESTINO" ] && mv "$DESTINO" "$TEMPORAL/anterior.app"
mv "$APP" "$DESTINO"
if pgrep -f "$(pwd)/$DESTINO/Contents/MacOS/CuySim" >/dev/null; then
  echo "aviso: CuySim está abierta; ciérrala y ábrela para usar la nueva"
else
  rm -rf "$TEMPORAL"
fi

echo "listo -> $(pwd)/$DESTINO (versión $VERSION, compilación $COMPILACION)"
