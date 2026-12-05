import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'ffmpeg_locator.dart';

class MediaInfo {
  final int durationMs;
  final int width;
  final int height;
  final bool hasAudio;
  final bool isImage;
  const MediaInfo({
    required this.durationMs,
    required this.width,
    required this.height,
    required this.hasAudio,
    required this.isImage,
  });
}

const nativeChannel = MethodChannel('ipve/native');

const imageExtensions = {
  '.jpg',
  '.jpeg',
  '.png',
  '.webp',
  '.bmp',
  '.gif',
  '.heic',
};
const audioExtensions = {
  '.mp3',
  '.m4a',
  '.aac',
  '.wav',
  '.flac',
  '.ogg',
  '.opus',
};

bool isImagePath(String path) =>
    imageExtensions.contains(p.extension(path).toLowerCase());

/// Lectura de metadatos y miniaturas. En Android usa MediaMetadataRetriever;
/// en escritorio usa ffprobe/ffmpeg incluidos con la app.
class MediaTools {
  static Future<MediaInfo> probe(String path) async {
    if (Platform.isAndroid) {
      final r = await nativeChannel.invokeMapMethod<String, dynamic>('probe', {
        'path': path,
      });
      return MediaInfo(
        durationMs: (r?['durationMs'] ?? 0) as int,
        width: (r?['width'] ?? 0) as int,
        height: (r?['height'] ?? 0) as int,
        hasAudio: (r?['hasAudio'] ?? false) as bool,
        isImage: isImagePath(path),
      );
    }
    final isImg = isImagePath(path);
    final res = await Process.run(FfmpegLocator.ffprobe, [
      '-v',
      'error',
      '-print_format',
      'json',
      '-show_streams',
      '-show_format',
      path,
    ]);
    if (res.exitCode != 0) {
      throw Exception('No se pudo leer el archivo: ${res.stderr}');
    }
    final j = jsonDecode(res.stdout as String) as Map<String, dynamic>;
    final streams = (j['streams'] as List? ?? []).cast<Map<String, dynamic>>();
    final v = streams.where((s) => s['codec_type'] == 'video').firstOrNull;
    final hasAudio = streams.any((s) => s['codec_type'] == 'audio');
    var w = (v?['width'] ?? 0) as int;
    var h = (v?['height'] ?? 0) as int;
    // Rotación de metadatos (vídeos de móvil)
    final side = (v?['side_data_list'] as List?)?.cast<Map<String, dynamic>>();
    final rot = side
        ?.map((e) => e['rotation'])
        .whereType<num>()
        .map((e) => e.abs().round() % 180)
        .firstOrNull;
    if (rot == 90) {
      final t = w;
      w = h;
      h = t;
    }
    final dur = double.tryParse('${j['format']?['duration'] ?? 0}') ?? 0;
    return MediaInfo(
      durationMs: isImg ? 0 : (dur * 1000).round(),
      width: w,
      height: h,
      hasAudio: hasAudio,
      isImage: isImg,
    );
  }

  /// Genera una miniatura JPG; devuelve null si falla.
  static Future<String?> thumbnail(
    String path,
    String outPath, {
    int atMs = 0,
    int maxHeight = 240,
  }) async {
    try {
      if (Platform.isAndroid) {
        return await nativeChannel.invokeMethod<String>('thumbnail', {
          'path': path,
          'out': outPath,
          'atMs': atMs,
          'maxH': maxHeight,
        });
      }
      final res = await Process.run(FfmpegLocator.ffmpeg, [
        '-y',
        '-loglevel',
        'error',
        '-ss',
        (atMs / 1000).toStringAsFixed(3),
        '-i',
        path,
        '-frames:v',
        '1',
        if (maxHeight > 0) ...['-vf', 'scale=-2:$maxHeight'],
        outPath,
      ]);
      return res.exitCode == 0 && File(outPath).existsSync() ? outPath : null;
    } catch (_) {
      return null;
    }
  }

  /// Tira de [count] miniaturas repartidas por todo el vídeo.
  static Future<List<String>> strip(
    String path,
    String dir,
    String id,
    int durationMs,
    int count,
  ) async {
    try {
      if (Platform.isAndroid) {
        final r = await nativeChannel.invokeListMethod<String>('strip', {
          'path': path,
          'dir': dir,
          'id': id,
          'durationMs': durationMs,
          'count': count,
        });
        return r ?? [];
      }
      // Un fotograma por cada instante, con salto rápido (-ss antes de -i):
      // no decodifica el vídeo entero (antes consumía mucha CPU en grabaciones largas).
      final out = List<String?>.filled(count, null);
      Future<void> one(int k) async {
        final t = durationMs / 1000 * (k + 0.5) / count;
        final f = p.join(dir, '${id}_s${(k + 1).toString().padLeft(2, '0')}.jpg');
        final res = await Process.run(FfmpegLocator.ffmpeg, [
          '-y',
          '-loglevel',
          'error',
          '-ss',
          t.toStringAsFixed(3),
          '-i',
          path,
          '-frames:v',
          '1',
          '-vf',
          'scale=-2:96',
          '-q:v',
          '6',
          f,
        ]);
        if (res.exitCode == 0 && File(f).existsSync()) out[k] = f;
      }

      var next = 0;
      Future<void> worker() async {
        while (next < count) {
          await one(next++);
        }
      }

      await Future.wait([worker(), worker()]);
      final list = out.whereType<String>().toList();
      if (list.isEmpty) return [];
      // Huecos: se rellenan con el fotograma válido más cercano.
      return [
        for (var k = 0; k < count; k++)
          out[k] ?? list.reduce((x, y) => x),
      ];
    } catch (_) {
      return [];
    }
  }

  /// Imagen PNG con la forma de onda (solo escritorio por ahora).
  static Future<String?> waveform(String path, String outPath) async {
    if (Platform.isAndroid) return null;
    try {
      final res = await Process.run(FfmpegLocator.ffmpeg, [
        '-y',
        '-loglevel',
        'error',
        '-i',
        path,
        '-filter_complex',
        'aformat=channel_layouts=mono,showwavespic=s=1600x100:colors=0x9BFFE9,'
            'format=rgba,colorkey=0x000000:0.2:0.1',
        '-frames:v',
        '1',
        outPath,
      ]);
      return res.exitCode == 0 && File(outPath).existsSync() ? outPath : null;
    } catch (_) {
      return null;
    }
  }
}
