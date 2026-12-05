import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ipve/models/project.dart';
import 'package:ipve/services/export/export_models.dart';
import 'package:ipve/services/export/ffmpeg_builder.dart';

/// Genera medios sintéticos y ejecuta FFmpeg real con la orden construida.
/// Se omite si ffmpeg no está instalado.
void main() {
  var hasFfmpeg = false;
  try {
    hasFfmpeg = Process.runSync('ffmpeg', ['-version']).exitCode == 0;
  } catch (_) {}

  test('exporta una línea de tiempo completa con FFmpeg', () async {
    final dir = Directory.systemTemp.createTempSync('ipve_t');
    String gen(String name, List<String> a) {
      final out = '${dir.path}/$name';
      final r = Process.runSync(
          'ffmpeg', ['-y', '-loglevel', 'error', ...a, out]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      return out;
    }

    final a = gen('a.mp4', [
      '-f', 'lavfi', '-i', 'testsrc2=s=1280x720:r=30:d=4',
      '-f', 'lavfi', '-i', 'sine=f=440:d=4',
      '-c:v', 'libx264', '-c:a', 'aac', '-shortest',
    ]);
    final b = gen('b.mp4', [
      '-f', 'lavfi', '-i', 'testsrc=s=720x1280:r=25:d=3',
      '-c:v', 'libx264',
    ]);
    final m = gen('m.mp3', ['-f', 'lavfi', '-i', 'sine=f=880:d=6']);
    final img = gen('i.png', [
      '-f', 'lavfi', '-i', 'color=c=red:s=640x480', '-frames:v', '1',
    ]);

    MediaClip mk(String path, ClipKind k, int dur, int inMs, int outMs,
            {bool audio = true}) =>
        MediaClip(
          path: path,
          name: 'x',
          kind: k,
          sourceDurationMs: dur,
          width: 0,
          height: 0,
          hasAudio: audio,
          inMs: inMs,
          outMs: outMs,
        );

    final c1 = mk(a, ClipKind.video, 4000, 500, 3500)
      ..speed = 1.5
      ..fadeInMs = 300
      ..fadeOutMs = 300
      ..adjust = Adjustments(
          brightness: 0.1, contrast: 0.2, saturation: -0.2, blur: 2,
          preset: FilterPreset.sepia);
    final c2 = mk(b, ClipKind.video, 3000, 0, 3000, audio: false)
      ..fill = true
      ..rotation = 90
      ..flipH = true
      ..adjust = Adjustments(preset: FilterPreset.vintage);
    final c3 = mk(img, ClipKind.image, 0, 0, 2000)..speed = 1;

    c1.transition = 'fade';
    c1.transitionMs = 500;
    c2.transition = 'slideleft';
    c2.transitionMs = 400;
    final project = Project(name: 't', clips: [c1, c2, c3]);
    project.overlays.add(OverlayItem(
        path: a,
        name: 'pip',
        kind: ClipKind.video,
        sourceDurationMs: 4000,
        hasAudio: true,
        startMs: 800,
        inMs: 0,
        outMs: 2500,
        opacity: 0.8));
    project.overlays.add(OverlayItem(
        path: img,
        name: 'logo',
        kind: ClipKind.image,
        sourceDurationMs: 0,
        hasAudio: false,
        startMs: 0,
        inMs: 0,
        outMs: 3000,
        x: 0.2,
        y: 0.8,
        track: 1));
    project.texts.add(TextItem(
        text: "Hola: 'mundo'\n100% ñandú",
        startMs: 500,
        endMs: 4000,
        box: true,
        color: 0xFFFFD60A));
    project.audios.add(AudioItem(
        path: m,
        name: 'm',
        sourceDurationMs: 6000,
        startMs: 1000,
        inMs: 0,
        outMs: 5000,
        volume: 0.5));

    final out = '${dir.path}/out.mp4';
    final settings = ExportSettings(shortSide: 720, fps: 30, quality: Quality.low);
    final job = buildFfmpegJob(
      project: project,
      settings: settings,
      encoder: const EncoderChoice('libx264', 'cpu', VideoCodec.h264),
      outputPath: out,
      fontFile: '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      workDir: dir.path,
    );
    File('${dir.path}/graph.txt').writeAsStringSync(job.filterScript);
    job.textFiles.forEach((k, v) => File(k).writeAsStringSync(v));

    final r = await Process.run('ffmpeg', job.args);
    expect(r.exitCode, 0, reason: '${r.stderr}\n${job.filterScript}');

    final probe = Process.runSync('ffprobe', [
      '-v', 'error', '-print_format', 'json', '-show_streams', '-show_format', out,
    ]);
    final j = jsonDecode(probe.stdout as String) as Map<String, dynamic>;
    final dur = double.parse(j['format']['duration'] as String);
    // 3000/1.5=2000 + 3000 + 2000 - 500 - 400 de solape
    expect(project.totalMs, 2000 + 3000 + 2000 - 500 - 400);
    expect(dur, closeTo(project.totalMs / 1000, 0.25));
    final streams = (j['streams'] as List).cast<Map>();
    final v = streams.firstWhere((s) => s['codec_type'] == 'video');
    expect(v['width'], 1280);
    expect(v['height'], 720);
    expect(streams.any((s) => s['codec_type'] == 'audio'), isTrue);
    dir.deleteSync(recursive: true);
  }, skip: hasFfmpeg ? false : 'ffmpeg no disponible');

  test('dimensiones y bitrate', () {
    final s = ExportSettings(shortSide: 4320, fps: 60, codec: VideoCodec.hevc);
    final p = Project(name: 'x');
    expect(s.dimensions(p), (7680, 4320));
    final v = Project(name: 'v', aspectW: 9, aspectH: 16);
    expect(s.dimensions(v), (4320, 7680));
    expect(s.bitrate(7680, 4320, VideoCodec.hevc), lessThanOrEqualTo(180000000));
  });
}
