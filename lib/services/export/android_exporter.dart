import 'dart:io';

import 'package:flutter/services.dart';

import '../../models/project.dart';
import '../media_tools.dart';
import 'export_models.dart';
import 'exporter.dart';

/// Exportación en Android con Media3 Transformer (MediaCodec por hardware +
/// efectos en GPU/OpenGL). La lógica nativa está en `ExportEngine.kt`.
class AndroidExporter implements Exporter {
  ProgressCallback? _onProgress;

  AndroidExporter() {
    nativeChannel.setMethodCallHandler((call) async {
      if (call.method == 'exportProgress') {
        _onProgress?.call(((call.arguments as num).toDouble()).clamp(0.0, 1.0));
      }
    });
  }

  @override
  Future<EncoderChoice> resolveEncoder(ExportSettings s) async => EncoderChoice(
    s.codec == VideoCodec.hevc ? 'hevc_mediacodec' : 'h264_mediacodec',
    'mediacodec',
    s.codec,
  );

  @override
  Future<String> export(
    Project project,
    ExportSettings settings, {
    required String outputPath,
    required ProgressCallback onProgress,
  }) async {
    if (project.clips.isEmpty)
      throw ExportFailure('El proyecto no tiene clips.');
    _onProgress = onProgress;
    final (w, h) = settings.dimensions(project);
    // Media3 no tiene transiciones: se convierten en fundidos a negro a ambos
    // lados del corte, manteniendo la misma duración total y los mismos tiempos.
    final clips = project.clips.map((c) => c.copy()).toList();
    for (var i = 0; i < clips.length - 1; i++) {
      final ov = project.overlapAfter(i);
      if (ov <= 0) continue;
      final half = ov ~/ 2;
      final a = clips[i];
      final b = clips[i + 1];
      a.outMs -= (half * a.speed).round();
      a.fadeOutMs = half;
      b.inMs += (ov - half > 0 ? ((ov - half) * b.speed).round() : 0);
      b.fadeInMs = ov - half;
    }
    final audios = project.audios
        .where(
          (a) =>
              !project.isHidden('a${a.track}') &&
              !project.isMuted('a${a.track}'),
        )
        .toList();
    final texts = project.isHidden('text') ? <TextItem>[] : project.texts;
    if (project.isMuted('v')) {
      for (final c in clips) {
        c.volume = 0;
      }
    }
    final plan = <String, dynamic>{
      'output': outputPath,
      'width': w,
      'height': h,
      'fps': settings.fps,
      'hevc': settings.codec == VideoCodec.hevc,
      'bitrate': settings.bitrate(w, h, settings.codec),
      'totalMs': project.totalMs,
      'clips': clips.map((c) => c.toJson()).toList(),
      'texts': texts.map((t) => t.toJson()).toList(),
      'audios': audios.map((a) => a.toJson()).toList(),
    };
    try {
      await nativeChannel.invokeMethod('export', plan);
    } on PlatformException catch (e) {
      if (e.code == 'cancelled') throw ExportCancelled();
      throw ExportFailure(e.message ?? e.code);
    }
    // Copia a la galería (Movies/IPVE) mediante MediaStore.
    final name = outputPath.split(Platform.pathSeparator).last;
    final saved = await nativeChannel.invokeMethod<String>('saveToGallery', {
      'path': outputPath,
      'name': name,
    });
    try {
      await File(outputPath).delete();
    } catch (_) {}
    return saved ?? 'Movies/IPVE/$name';
  }

  @override
  Future<void> cancel() async {
    await nativeChannel.invokeMethod('exportCancel');
  }
}
