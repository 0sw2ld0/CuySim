#!/bin/bash
# Prepara la descarga para otros Mac: compila, firma, notariza con Apple, grapa y comprueba.
# Deja dist/CuySim-<versión>.dmg y su SHA-256. No publica nada.
#
# Requisitos, una sola vez:
#   1. Un certificado «Developer ID Application» en el llavero.
#   2. Una credencial de notarización, que se queda en el llavero:
#        xcrun notarytool store-credentials "MI_PERFIL" --apple-id "MI_CORREO" --team-id "MI_EQUIPO"
#
# Uso:  PERFIL=MI_PERFIL ./crear-descarga.sh
#       IDENTIDAD="Developer ID Application: …"   solo si tienes más de un certificado
set -euo pipefail
cd "$(dirname "$0")"

fallo() { echo "✗ $*" >&2; exit 1; }

[ -n "${PERFIL:-}" ] || fallo "Indica la credencial de notarización: PERFIL=MI_PERFIL ./crear-descarga.sh"
if [ -z "${IDENTIDAD:-}" ]; then
  CERTIFICADOS="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | sort -u)"
  [ -n "$CERTIFICADOS" ] || fallo "No hay ningún certificado «Developer ID Application» en el llavero."
  [ "$(wc -l <<<"$CERTIFICADOS")" -eq 1 ] || fallo "Hay varios certificados: elige uno con IDENTIDAD=…"
  IDENTIDAD="$CERTIFICADOS"
fi
xcrun notarytool history --keychain-profile "$PERFIL" >/dev/null 2>&1 \
  || fallo "La credencial «$PERFIL» no está en el llavero o Apple no la acepta."

VERSION="$(cat VERSION)"
APP="dist/CuySim.app"
DMG="dist/CuySim-$VERSION.dmg"
TEMPORAL="$(mktemp -d)"
trap 'rm -rf "$TEMPORAL"' EXIT

# Apple puede tardar minutos. Si rechaza el archivo, enseña el motivo.
notarizar() {
  local respuesta="$TEMPORAL/notarizacion.json" estado id
  echo "Notarizando $(basename "$1")…"
  xcrun notarytool submit "$1" --keychain-profile "$PERFIL" --wait --output-format json >"$respuesta" || true
  estado="$(plutil -extract status raw "$respuesta" 2>/dev/null || true)"
  id="$(plutil -extract id raw "$respuesta" 2>/dev/null || true)"
  if [ "$estado" != "Accepted" ]; then
    cat "$respuesta" >&2
    [ -z "$id" ] || xcrun notarytool log "$id" --keychain-profile "$PERFIL" >&2 || true
    fallo "Apple no aceptó $(basename "$1")."
  fi
  echo "  aceptado ($id)"
}

# 1. Compilar y firmar
IDENTIDAD="$IDENTIDAD" DESTINO="$APP" RAPIDO= ./build-app.sh
for binario in "$APP/Contents/MacOS/CuySim" "$APP/Contents/Helpers/cuysim"; do
  [ "$(lipo -archs "$binario" | wc -w)" -eq 2 ] || fallo "$binario no es universal."
  # El nombre de tu carpeta de usuario no debe viajar en la descarga.
  ! grep -aq "$HOME" "$binario" || fallo "$binario contiene rutas de este Mac."
done

# 2. La app lleva su propio ticket: así se abre sin conexión aunque se saque del DMG.
/usr/bin/ditto -c -k --keepParent "$APP" "$TEMPORAL/CuySim.zip"
notarizar "$TEMPORAL/CuySim.zip"
xcrun stapler staple -q "$APP"

# 3. El DMG, también firmado, notarizado y grapado
mkdir "$TEMPORAL/dmg"
/usr/bin/ditto "$APP" "$TEMPORAL/dmg/CuySim.app"
ln -s /Applications "$TEMPORAL/dmg/Applications"
rm -f "$DMG" "$DMG.sha256"
hdiutil create -quiet -volname "CuySim $VERSION" -srcfolder "$TEMPORAL/dmg" -format UDZO "$DMG"
codesign --force --timestamp --sign "$IDENTIDAD" "$DMG"
notarizar "$DMG"
xcrun stapler staple -q "$DMG"

# 4. Comprobar como lo haría el Mac de otra persona
codesign --verify --deep --strict "$APP"
xcrun stapler validate -q "$APP"
xcrun stapler validate -q "$DMG"
spctl --assess --type execute -vv "$APP"
spctl --assess --type open --context context:primary-signature -vv "$DMG"

(cd dist && shasum -a 256 "$(basename "$DMG")" | tee "$(basename "$DMG").sha256")
echo "listo -> $(pwd)/$DMG. No se ha publicado nada."
