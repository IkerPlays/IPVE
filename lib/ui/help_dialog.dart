import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/app_settings.dart';
import '../services/ffmpeg_locator.dart';
import '../services/update/update_service.dart';
import 'theme.dart';

const _tips = <(IconData, String, String)>[
  (Icons.video_library_outlined, 'Importa y ordena', 'Añade vídeos y fotos con "Medios". Mantén pulsado un clip y arrástralo para reordenarlo.'),
  (Icons.touch_app_outlined, 'Toca un elemento', 'Al seleccionar un clip, texto o audio, la barra de abajo cambia a sus herramientas (botón "Atrás" para volver).'),
  (Icons.swipe, 'Mueve el cabezal', 'Arrastra el palo blanco o la regla: el vídeo se ve en tiempo real. Ctrl + rueda (o pellizco) hace zoom en la línea de tiempo.'),
  (Icons.animation, 'Movimiento y efectos', 'En un clip: "Movimiento" (Ken Burns, máscaras, croma, reversa) y "Color pro" (LUT, rueda de color).'),
  (Icons.title, 'Texto animado', 'Arrastra y pellizca el texto directamente sobre la vista previa. "Más texto" tiene títulos, créditos y subtítulos .srt.'),
  (Icons.ios_share, 'Exporta', 'Hasta 8K y 120 fps. Presets para YouTube, TikTok, WhatsApp o Discord, y tamaño máximo en MB.'),
  (Icons.keyboard, 'Atajos (Windows)', 'Espacio = reproducir, S = dividir, Ctrl+Z / Ctrl+Y = deshacer / rehacer. Se pueden cambiar en el menú ⋮.'),
];

Future<String> buildReport() async {
  final sb = StringBuffer();
  try {
    final v = await UpdateService.currentVersion();
    sb.writeln('IPVE ${v.label}');
  } catch (_) {}
  sb
    ..writeln('Sistema: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}')
    ..writeln('Núcleos: ${Platform.numberOfProcessors}')
    ..writeln('Proxys: ${AppSettings.proxyHeight}p · CPU ${AppSettings.cpuPercent}%');
  if (!Platform.isAndroid) {
    try {
      final r = await Process.run(FfmpegLocator.ffmpeg, ['-hide_banner', '-version']);
      sb.writeln('FFmpeg: ${'${r.stdout}'.split('\n').first}');
      final e = await Process.run(FfmpegLocator.ffmpeg, ['-hide_banner', '-encoders']);
      final enc = RegExp(r'(h264|hevc|av1)_(nvenc|qsv|amf)|libsvtav1|libx26[45]')
          .allMatches('${e.stdout}')
          .map((m) => m[0])
          .toSet();
      sb.writeln('Encoders: ${enc.join(', ')}');
    } catch (e) {
      sb.writeln('FFmpeg: no disponible ($e)');
    }
  }
  return sb.toString();
}

Future<void> showHelpDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Ayuda y diagnóstico'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final t in _tips)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(t.$1, color: kAccent),
                title: Text(t.$2, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(t.$3, style: const TextStyle(fontSize: 12)),
              ),
            const Divider(),
            FutureBuilder<String>(
              future: buildReport(),
              builder: (_, snap) => SelectableText(
                snap.data ?? 'Recopilando información…',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: await buildReport()));
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(content: Text('Informe copiado: pégalo al reportar un fallo')),
              );
            }
          },
          child: const Text('Copiar informe'),
        ),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar')),
      ],
    ),
  );
}

/// Muestra los consejos la primera vez que se abre la app.
Future<void> showFirstRunTips(BuildContext context) async {
  final sp = await SharedPreferences.getInstance();
  if (sp.getBool('tipsSeen') == true) return;
  await sp.setBool('tipsSeen', true);
  if (context.mounted) await showHelpDialog(context);
}
