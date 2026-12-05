import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/project.dart';
import '../ffmpeg_locator.dart';
import 'export_models.dart';
import 'exporter.dart';
import 'ffmpeg_builder.dart';

/// Exportación en escritorio con FFmpeg. Detecta y usa el encoder por hardware
/// (NVENC / QuickSync / AMF) y cae a CPU (x264/x265) si no hay ninguno.
class DesktopExporter implements Exporter {
  Process? _proc;
  bool _cancelled = false;

  /// Última velocidad de codificación (p.ej. 2.3×) y fps reportados por FFmpeg.
  static String liveStats = '';
  String _fps = '0';
  static final Map<VideoCodec, List<EncoderChoice>> _available = {};

  Future<bool> _works(String encoder) async {
    try {
      final r = await Process.run(FfmpegLocator.ffmpeg, [
        '-hide_banner',
        '-loglevel',
        'error',
        '-nostdin',
        '-f',
        'lavfi',
        '-i',
        'color=c=black:s=640x360:r=30:d=0.5',
        '-c:v',
        encoder,
        '-pix_fmt',
        'yuv420p',
        '-f',
        'null',
        '-',
      ]).timeout(const Duration(seconds: 20));
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<List<EncoderChoice>> _detect(VideoCodec codec) async {
    final cached = _available[codec];
    if (cached != null) return cached;
    final base = switch (codec) {
      VideoCodec.h264 => 'h264',
      VideoCodec.hevc => 'hevc',
      VideoCodec.av1 => 'av1',
    };
    final cpu = switch (codec) {
      VideoCodec.h264 => 'libx264',
      VideoCodec.hevc => 'libx265',
      VideoCodec.av1 => 'libsvtav1',
    };
    final result = <EncoderChoice>[];
    for (final fam in ['nvenc', 'qsv', 'amf']) {
      final name = '${base}_$fam';
      if (await _works(name)) result.add(EncoderChoice(name, fam, codec));
    }
    result.add(EncoderChoice(cpu, 'cpu', codec));
    return _available[codec] = result;
  }

  static bool? _slash;

  /// FFmpeg 7+ ya no acepta `-filter_complex_script`; usa `-/filter_complex`.
  static Future<bool> _useSlash() async {
    if (_slash != null) return _slash!;
    try {
      final r = await Process.run(FfmpegLocator.ffmpeg, ['-hide_banner', '-version']);
      final m = RegExp(r'version\s+n?(\d+)\.').firstMatch('${r.stdout}');
      _slash = m == null ? true : int.parse(m[1]!) >= 7;
    } catch (_) {
      _slash = true;
    }
    return _slash!;
  }

  @override
  Future<EncoderChoice> resolveEncoder(ExportSettings s) async {
    final list = await _detect(s.codec);
    if (s.hardware) return list.first;
    return list.last;
  }

  @override
  Future<String> export(
    Project project,
    ExportSettings settings, {
    required String outputPath,
    required ProgressCallback onProgress,
  }) async {
    _cancelled = false;
    settings.slashFilterFile = await _useSlash();
    var enc = await resolveEncoder(settings);
    final (w, h) = settings.dimensions(project);
    // NVENC/QSV/AMF H.264 no soportan > 4096 px: se fuerza HEVC o CPU.
    if (settings.codec == VideoCodec.h264 &&
        (w > 4096 || h > 4096) &&
        enc.isHardware) {
      final cpu = (await _detect(VideoCodec.h264)).last;
      enc = cpu;
    }

    final work = await Directory(
      p.join(
        (await getTemporaryDirectory()).path,
        'ipve_export_${DateTime.now().millisecondsSinceEpoch}',
      ),
    ).create(recursive: true);

    try {
      Future<String> attempt(EncoderChoice e) async {
        final job = buildFfmpegJob(
          project: project,
          settings: settings,
          encoder: e,
          outputPath: outputPath,
          fontFile: FfmpegLocator.fontFile,
          workDir: work.path.replaceAll('\\', '/'),
        );
        await File(p.join(work.path, 'graph.txt'))
            .writeAsString(job.filterScript);
        for (final entry in job.textFiles.entries) {
          await File(entry.key).writeAsString(entry.value);
        }
        final proc = await Process.start(FfmpegLocator.ffmpeg, job.args);
        _proc = proc;
        final err = StringBuffer();
        proc.stderr.transform(utf8.decoder).listen((s) => err.write(s));
        proc.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              if (line.startsWith('fps=')) _fps = line.substring(4);
              if (line.startsWith('speed=')) {
                liveStats = 'Velocidad ${line.substring(6).trim()} · $_fps fps';
              }
              if (line.startsWith('out_time_us=')) {
                final us = int.tryParse(line.substring(12));
                if (us != null && job.totalMs > 0) {
                  onProgress((us / 1000 / job.totalMs).clamp(0.0, 1.0));
                }
              }
            });
        final code = await proc.exitCode;
        _proc = null;
        if (_cancelled) throw ExportCancelled();
        if (code != 0) {
          throw ExportFailure(
            'FFmpeg falló (código $code) con ${e.name}:\n$err',
          );
        }
        return outputPath;
      }

      Future<String> attemptAuto(EncoderChoice e) async {
        try {
          return await attempt(e);
        } on ExportFailure catch (err) {
          // Opción de script de filtros no reconocida: se prueba la otra sintaxis.
          if (err.message.contains('Unrecognized option') ||
              err.message.contains('Option not found')) {
            settings.slashFilterFile = !settings.slashFilterFile;
            _slash = settings.slashFilterFile;
            return await attempt(e);
          }
          rethrow;
        }
      }

      try {
        return await attemptAuto(enc);
      } on ExportFailure {
        // Si falla el hardware, se reintenta con CPU automáticamente.
        if (!enc.isHardware) rethrow;
        final cpu = (await _detect(settings.codec)).last;
        onProgress(0);
        return await attemptAuto(cpu);
      }
    } finally {
      try {
        await work.delete(recursive: true);
      } catch (_) {}
    }
  }

  @override
  Future<void> cancel() async {
    _cancelled = true;
    _proc?.kill();
  }
}
