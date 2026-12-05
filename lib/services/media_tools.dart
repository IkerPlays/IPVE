import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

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
  // ---- Análisis automático (escritorio, con FFmpeg) --------------------------

  /// Instantes (ms del archivo) donde cambia la escena.
  static Future<List<int>> detectScenes(String path, int inMs, int outMs,
      {double threshold = 0.35}) async {
    final r = await Process.run(FfmpegLocator.ffmpeg, [
      '-hide_banner', '-nostdin', '-ss', '${inMs / 1000}', '-t', '${(outMs - inMs) / 1000}',
      '-i', path, '-vf', "select='gt(scene,$threshold)',showinfo", '-an', '-f', 'null', '-',
    ]);
    final out = <int>[];
    for (final m in RegExp(r'pts_time:([0-9.]+)').allMatches('${r.stderr}')) {
      out.add(inMs + (double.parse(m[1]!) * 1000).round());
    }
    return out;
  }

  /// Tramos de silencio (ms del archivo).
  static Future<List<(int, int)>> detectSilence(String path, int inMs, int outMs,
      {double noiseDb = -35, double minSec = 0.5}) async {
    final r = await Process.run(FfmpegLocator.ffmpeg, [
      '-hide_banner', '-nostdin', '-ss', '${inMs / 1000}', '-t', '${(outMs - inMs) / 1000}',
      '-i', path, '-vn', '-af', 'silencedetect=noise=${noiseDb}dB:d=$minSec', '-f', 'null', '-',
    ]);
    final text = '${r.stderr}';
    final starts = RegExp(r'silence_start: (-?[0-9.]+)').allMatches(text).map((m) => double.parse(m[1]!)).toList();
    final ends = RegExp(r'silence_end: ([0-9.]+)').allMatches(text).map((m) => double.parse(m[1]!)).toList();
    final res = <(int, int)>[];
    for (var i = 0; i < starts.length; i++) {
      final s = (starts[i].clamp(0, double.infinity) * 1000).round();
      final e = i < ends.length ? (ends[i] * 1000).round() : outMs - inMs;
      res.add((inMs + s, inMs + e));
    }
    return res;
  }

  /// Golpes de ritmo aproximados (ms desde el inicio del recorte) por picos de energía.
  static Future<List<int>> detectBeats(String path, int inMs, int outMs) async {
    final r = await Process.run(FfmpegLocator.ffmpeg, [
      '-hide_banner', '-nostdin', '-ss', '${inMs / 1000}', '-t', '${(outMs - inMs) / 1000}',
      '-i', path, '-vn', '-ac', '1', '-af',
      'asetnsamples=n=2205,astats=metadata=1:reset=1,ametadata=print:key=lavfi.astats.Overall.RMS_level:file=-',
      '-f', 'null', '-',
    ]);
    final times = <double>[];
    final levels = <double>[];
    double? t;
    for (final line in '${r.stdout}'.split('\n')) {
      final mt = RegExp(r'pts_time:([0-9.]+)').firstMatch(line);
      if (mt != null) t = double.parse(mt[1]!);
      final ml = RegExp(r'RMS_level=(-?[0-9.]+|-inf)').firstMatch(line);
      if (ml != null && t != null) {
        times.add(t);
        levels.add(ml[1] == '-inf' ? -90 : double.parse(ml[1]!));
      }
    }
    if (levels.length < 5) return [];
    final mean = levels.reduce((a, b) => a + b) / levels.length;
    final beats = <int>[];
    var last = -1.0;
    for (var i = 2; i < levels.length - 2; i++) {
      final v = levels[i];
      final isPeak = v > mean + 3 &&
          v >= levels[i - 1] && v > levels[i + 1] &&
          v >= levels[i - 2] && v >= levels[i + 2];
      if (isPeak && times[i] - last >= 0.28) {
        beats.add((times[i] * 1000).round());
        last = times[i];
      }
    }
    return beats;
  }

  /// Locución con la voz de Windows (SAPI). Devuelve la ruta del WAV o null.
  static Future<String?> textToSpeech(String text, String out) async {
    if (!Platform.isWindows) return null;
    final tmp = '$out.txt';
    await File(tmp).writeAsString(text);
    final script =
        "Add-Type -AssemblyName System.Speech; "
        "\$s = New-Object System.Speech.Synthesis.SpeechSynthesizer; "
        "\$s.SetOutputToWaveFile('${out.replaceAll("'", "''")}'); "
        "\$s.Speak([IO.File]::ReadAllText('${tmp.replaceAll("'", "''")}')); \$s.Dispose()";
    final r = await Process.run('powershell', ['-NoProfile', '-NonInteractive', '-Command', script]);
    try {
      await File(tmp).delete();
    } catch (_) {}
    return r.exitCode == 0 && File(out).existsSync() ? out : null;
  }

  /// Proxy de vista previa: [height] px, fotograma clave cada 10, poca CPU.
  static Future<bool> makeProxy(String path, String out, int height) async {
    try {
      final tmp = '$out.part.mp4';
      final r = await Process.run(FfmpegLocator.ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error', '-nostdin',
        '-i', path,
        '-vf', "scale=-2:'min($height,ih)'",
        '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '27',
        '-g', '10', '-keyint_min', '10', '-pix_fmt', 'yuv420p',
        '-threads', '${(Platform.numberOfProcessors / 3).ceil().clamp(1, 4)}',
        '-c:a', 'aac', '-b:a', '128k',
        '-movflags', '+faststart',
        tmp,
      ]);
      if (r.exitCode != 0) return false;
      await File(tmp).rename(out);
      return true;
    } catch (_) {
      return false;
    }
  }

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
        final t = (durationMs / 1000 * (k + 0.5) / count).clamp(0.0, math.max(0.0, durationMs / 1000 - 0.25));
        final f = p.join(dir, '${id}_t${(k + 1).toString().padLeft(2, '0')}.jpg');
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
      // Huecos (p. ej. duración mal informada): el fotograma válido anterior
      // o, si no lo hay, el siguiente — no siempre el primero.
      String? prev;
      final filled = <String?>[];
      for (final f in out) {
        prev = f ?? prev;
        filled.add(prev);
      }
      String? after;
      for (var k = count - 1; k >= 0; k--) {
        after = out[k] ?? after;
        filled[k] ??= after;
      }
      return filled.whereType<String>().toList();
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
