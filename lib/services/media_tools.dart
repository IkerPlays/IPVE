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

const imageExtensions = {'.jpg', '.jpeg', '.png', '.webp', '.bmp', '.gif', '.heic'};
const audioExtensions = {'.mp3', '.m4a', '.aac', '.wav', '.flac', '.ogg', '.opus'};

bool isImagePath(String path) =>
    imageExtensions.contains(p.extension(path).toLowerCase());

/// Lectura de metadatos y miniaturas. En Android usa MediaMetadataRetriever;
/// en escritorio usa ffprobe/ffmpeg incluidos con la app.
class MediaTools {
  static Future<MediaInfo> probe(String path) async {
    if (Platform.isAndroid) {
      final r = await nativeChannel
          .invokeMapMethod<String, dynamic>('probe', {'path': path});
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
      '-v', 'error',
      '-print_format', 'json',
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
  static Future<String?> thumbnail(String path, String outPath,
      {int atMs = 0}) async {
    try {
      if (Platform.isAndroid) {
        return await nativeChannel.invokeMethod<String>('thumbnail',
            {'path': path, 'out': outPath, 'atMs': atMs});
      }
      final res = await Process.run(FfmpegLocator.ffmpeg, [
        '-y', '-loglevel', 'error',
        '-ss', (atMs / 1000).toStringAsFixed(3),
        '-i', path,
        '-frames:v', '1',
        '-vf', 'scale=-2:240',
        outPath,
      ]);
      return res.exitCode == 0 && File(outPath).existsSync() ? outPath : null;
    } catch (_) {
      return null;
    }
  }
}
