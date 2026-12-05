# IPVE — Iker's Professional Video Editor

Editor de vídeo para **Windows** y **Android** (Flutter), con exportación de hasta **8K** y **120 fps**,
codificación acelerada por GPU y **auto-actualizador** integrado. Hecho por Iker´s Studio.

## Funciones

- Proyectos con formato 16:9, 9:16, 1:1, 4:5, 4:3, 21:9.
- Línea de tiempo con pista de vídeo/foto, textos y audio; zoom con pellizco/slider, deshacer/rehacer, autoguardado.
- Dividir, recortar (tiradores), duplicar, reordenar, velocidad (0.1×–8×), volumen, rotar, espejo, ajustar/rellenar.
- Color: brillo, contraste, saturación, desenfoque y filtros (B/N, sepia, vintage, frío, cálido); fundidos.
- Textos con color, tamaño, posición y fondo; música/audio con volumen, recorte y posición libre.
- **Tanda 1 (edición y línea de tiempo)**: transiciones (xfade), capas PiP con **keyframes y curvas**, varias pistas de audio/capa con bloquear/silenciar/ocultar, marcadores, imán (snap), arrastrar para reordenar, ripple, congelar fotograma, reemplazar clip, copiar/pegar ajustes, selección múltiple, **clips compuestos**, slip/roll, miniaturas y forma de onda, timecode con fotogramas, atajos configurables, papelera e historial.
- **Tanda 2 (vídeo y movimiento)**: reversa, rampa de velocidad, cámara lenta con interpolación, estabilización, recorte por proporción, rotación libre, Ken Burns, opacidad, máscaras (círculo/rectángulo redondeado con borde difuminado), croma, fondo desenfocado/de color, bordes, mosaico y cuadrícula N×N (solo exportación Windows; las funciones de IA/seguimiento pasan a la tanda de IA).
- **Tanda 3 (color)**: exposición, luces/sombras/blancos/negros, temperatura y tinte, rueda lift/gamma/gain, LUT `.cube`, viñeta, grano, nitidez, aberración, glitch/VHS/ojo de pez, filtros Cine/Neón/Retro/Anime con intensidad, HDR→SDR.
- **Tanda 4 (texto)**: fuentes (catálogo + importar .ttf/.otf), contorno, sombra, alineación, rotación, animaciones (fundido, deslizar, máquina de escribir, créditos), contador, barra de progreso, tercio inferior, arrastrar/pellizcar en la vista previa, importar/exportar .srt/.vtt.
- **Tanda 5 (audio)**: ecualizador, reducción de ruido, compresor/limitador, normalizar LUFS, tono, voces (robot, teléfono, radio, eco), reverb, panorama/mono, ducking, volumen animado, separar audio.
- **Tanda 6 (exportación)**: presets (YouTube, TikTok, WhatsApp, Discord…), MP4/MKV/MOV/WebM/GIF/MP3/M4A/WAV, AV1, bitrate manual o tamaño máximo, fragmento, marca de agua, estimación de tamaño y tiempo.
- **Tanda 7 (rendimiento)**: proxys para la vista previa, límite de CPU, velocidad de codificación en vivo.
- **Tanda 8 (automatización)**: cortar por escenas, quitar silencios, marcar el ritmo, texto a voz (Windows), fotograma a PNG, limpieza de ruido de vídeo.
- **Tanda 9 (proyecto)**: copia de seguridad con medios, importar proyecto, reenlazar medios perdidos, ayuda y diagnóstico.
- Vista previa en GPU (libmpv vía `media_kit`).
- **Exportación** 480p → 8K, 24–120 fps, H.264 / HEVC, 4 niveles de calidad.
  - **Windows**: FFmpeg incluido; detecta y usa **NVENC (NVIDIA) / QuickSync (Intel) / AMF (AMD)** y cae a CPU (x264/x265) si no hay GPU compatible o si el encoder falla.
  - **Android**: Media3 Transformer → MediaCodec por hardware + efectos en OpenGL (GPU).

## Actualizaciones (Windows y Android)

*Ajustes → icono de actualizaciones* en la pantalla de inicio:

- Canal **Stable** (`vX.Y.Z`) o **Dev** (builds `dev-N`).
- Instala la última versión o **cualquier versión publicada** (nueva o anterior).
- Windows: con el instalador (`*-setup.exe`) se actualiza en silencio y reabre la app; con el zip portable, un script reemplaza los archivos.
- Android: descarga el APK firmado y abre el instalador del sistema (hay que permitir "instalar apps desconocidas" la primera vez).
  - ⚠️ Android **no permite bajar de versión** sin desinstalar: para volver a una versión anterior la app guarda el APK en *Descargas* y abre el desinstalador.

## Releases y CI (GitHub Actions)

El workflow [`build.yml`](.github/workflows/build.yml) compila Windows y Android en cada push a `main`:

| Cómo se dispara | Resultado |
|---|---|
| `git push` a `main` | Release **dev** (prerelease) `dev-<n>`, versión `X.Y.Z-dev.<n>` |
| Commit con `[stable]` en el mensaje, o *Run workflow → stable* | Release **stable** `vX.Y.Z` (versión de `pubspec.yaml`) |

Para una stable: sube `version:` en `pubspec.yaml` (p. ej. `1.1.0+1`) y haz el commit con `[stable]`.
Se conservan las últimas 40 builds dev.

Los nombres de los assets son `IPVE_<versión>_b<build>_<plataforma>` y el updater depende de ese formato.

### Firma del APK (una sola vez)

```bash
./tools/generate-keystore.sh
```

Crea los 4 *secrets* en `Settings → Secrets and variables → Actions`:
`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`.
**Guarda el `.jks` y las contraseñas**: si se pierden, nadie podrá actualizar la app Android.

## Desarrollo

```bash
flutter pub get
flutter test          # incluye una exportación real con ffmpeg (si está en el PATH)
flutter run -d windows
flutter run -d android
```

En escritorio la app busca `ffmpeg`/`ffprobe` en la carpeta `tools/` junto al ejecutable y, si no están, en el `PATH`.

## Licencias

El zip/instalador de Windows incluye un build GPL de [FFmpeg](https://ffmpeg.org) de
[BtbN/FFmpeg-Builds](https://github.com/BtbN/FFmpeg-Builds) como ejecutable independiente.
La reproducción usa libmpv mediante [media_kit](https://github.com/media-kit/media-kit).
