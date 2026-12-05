#!/usr/bin/env bash
# Genera la clave de firma de IPVE para Android (hazlo UNA sola vez).
#
# IMPORTANTE: guarda el archivo .jks y las contraseñas en un lugar seguro
# (gestor de contraseñas). Si pierdes esta clave, los usuarios no podrán
# actualizar la app: Android exige que todas las versiones usen la misma firma.
# No subas el .jks al repositorio.
set -euo pipefail

OUT="${1:-ipve-release.jks}"
ALIAS="${2:-ipve}"

if [ -e "$OUT" ]; then echo "$OUT ya existe; no se sobrescribe."; exit 1; fi

read -r -s -p "Contraseña para la clave (mín. 6 caracteres): " PASS; echo
read -r -s -p "Repite la contraseña: " PASS2; echo
[ "$PASS" = "$PASS2" ] || { echo "No coinciden."; exit 1; }

keytool -genkeypair -v -keystore "$OUT" -alias "$ALIAS" \
  -keyalg RSA -keysize 4096 -validity 36500 \
  -storepass "$PASS" -keypass "$PASS" \
  -dname "CN=IPVE, O=IkerPlays, C=ES"

B64=$(base64 -w0 "$OUT" 2>/dev/null || base64 "$OUT" | tr -d '\n')
cat <<MSG

Listo: $OUT creado.

Ahora, en GitHub: Settings > Secrets and variables > Actions > New repository secret
y crea estos 4 secrets:

  ANDROID_KEYSTORE_BASE64    = (el contenido de $OUT.b64 generado abajo)
  ANDROID_KEYSTORE_PASSWORD  = la contraseña que acabas de escribir
  ANDROID_KEY_ALIAS          = $ALIAS
  ANDROID_KEY_PASSWORD       = la misma contraseña

MSG
echo "$B64" > "$OUT.b64"
echo "Base64 guardado en $OUT.b64 (cópialo al secret y bórralo después)."
