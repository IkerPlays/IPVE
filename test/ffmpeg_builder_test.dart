import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ipve/models/audio_fx.dart';
import 'package:ipve/models/keyframes.dart';
import 'package:ipve/models/project.dart';
import 'package:ipve/services/export/export_models.dart';
import 'package:ipve/services/export/ffmpeg_builder.dart';

/// FFmpeg ≥ 7 usa `-/filter_complex` en vez de `-filter_complex_script`.
final bool _slash = () {
  try {
    final out = Process.runSync('ffmpeg', ['-version']).stdout as String;
    final m = RegExp(r'version\s+n?(\d+)\.').firstMatch(out);
    return m == null ? true : int.parse(m[1]!) >= 7;
  } catch (_) {
    return false;
  }
}();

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
        track: 1,
        keys: [
          Keyframe(ms: 0, x: 0.2, y: 0.8, scale: 0.2, opacity: 0.2),
          Keyframe(ms: 1500, x: 0.8, y: 0.3, scale: 0.4, opacity: 1, curve: 'easeIn'),
          Keyframe(ms: 2500, x: 0.5, y: 0.5, scale: 0.3, opacity: 0.6),
        ]));
    project.texts.add(TextItem(
        text: "Hola: 'mundo'\n100% ñandú",
        startMs: 500,
        endMs: 4000,
        box: true,
        color: 0xFFFFD60A));
    project.texts.addAll([
      TextItem(text: 'Fade\nDos líneas', startMs: 200, endMs: 3000, animIn: 'fade', animOut: 'fade', align: 0, outline: 0.06, lineSpacing: 0.2),
      TextItem(text: 'Slide', startMs: 300, endMs: 3000, animIn: 'slide', animOut: 'slide', y: 0.2),
      TextItem(text: 'Escribiendo...', startMs: 400, endMs: 3500, animIn: 'type', y: 0.8),
      TextItem(text: 'Girado', startMs: 500, endMs: 3000, rotation: 15, x: 0.3, y: 0.3, box: true),
      TextItem(text: 'Créditos\nlínea 2\nlínea 3', startMs: 0, endMs: 4000, animIn: 'scroll', x: 0.8),
      TextItem(text: '', startMs: 100, endMs: 3000, kind: 'counter', x: 0.1, y: 0.1),
      TextItem(text: '', startMs: 100, endMs: 3000, kind: 'bar', y: 0.95),
    ]);
    project.audios.add(AudioItem(
        path: m,
        name: 'm',
        sourceDurationMs: 6000,
        startMs: 1000,
        inMs: 0,
        outMs: 5000,
        volume: 0.5,
        duck: true,
        fx: AudioFx(bass: 4, treble: 2, denoise: 0.5, compress: true, pitch: 2, reverb: 0.4, pan: -0.3, normalize: true, speed: 1.2),
        volKeys: [Keyframe(ms: 0, opacity: 0.2), Keyframe(ms: 2000, opacity: 1)]));
    project.audios.add(AudioItem(
        path: m, name: 'v', sourceDurationMs: 6000, startMs: 0, inMs: 0, outMs: 3000,
        track: 1, fx: AudioFx(voice: 'robot', mono: true)));
    c1.afx = AudioFx(voice: 'telephone', mid: 3);

    final out = '${dir.path}/out.mp4';
    final settings = ExportSettings(slashFilterFile: _slash, shortSide: 720, fps: 30, quality: Quality.low);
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
    final s = ExportSettings(slashFilterFile: _slash, shortSide: 4320, fps: 60, codec: VideoCodec.hevc);
    final p = Project(name: 'x');
    expect(s.dimensions(p), (7680, 4320));
    final v = Project(name: 'v', aspectW: 9, aspectH: 16);
    expect(s.dimensions(v), (4320, 7680));
    expect(s.bitrate(7680, 4320, VideoCodec.hevc), lessThanOrEqualTo(180000000));
  });

  test('efectos de movimiento por clip (tanda 2)', () async {
    if (!hasFfmpeg) return;
    final dir = Directory.systemTemp.createTempSync('ipve_fx');
    final a = '${dir.path}/a.mp4';
    final g = Process.runSync('ffmpeg', [
      '-y', '-loglevel', 'error',
      '-f', 'lavfi', '-i', 'testsrc2=s=640x360:r=30:d=2',
      '-f', 'lavfi', '-i', 'sine=f=440:d=2',
      '-c:v', 'libx264', '-c:a', 'aac', '-shortest', a,
    ]);
    expect(g.exitCode, 0, reason: '${g.stderr}');
    MediaClip mk(ClipFx fx, {bool fill = false}) => MediaClip(
      path: a, name: 'x', kind: ClipKind.video, sourceDurationMs: 2000,
      width: 640, height: 360, hasAudio: true, inMs: 0, outMs: 2000,
      fill: fill, fx: fx,
    );
    final clips = [
      mk(ClipFx(reverse: true, angle: 20)),
      mk(ClipFx(bg: 'blur', pixelate: 0.5, border: 0.01)),
      mk(ClipFx(zoom0: 1, zoom1: 1.8, px0: -0.5, px1: 0.5, opacity: 0.6, bg: 'color')),
      mk(ClipFx(zoom0: 1.5, zoom1: 1), fill: true),
      mk(ClipFx(cropAspect: '1:1', maskShape: 'circle', maskFeather: 0.3, bg: 'color')),
      mk(ClipFx(maskShape: 'rect', maskRound: 0.5, chroma: true, border: 0.01), fill: true),
    ];
    clips[3].fx
      ..ramp = true
      ..rampFrom = 0.5
      ..rampTo = 2;
    clips[3].speed = 1.25;
    clips[0].adjust = Adjustments(
      preset: FilterPreset.vintage,
      v: {
        'exposure': 0.3, 'highlights': -0.3, 'shadows': 0.4, 'whites': 0.2,
        'blacks': -0.2, 'temp': 0.4, 'tint': -0.2, 'lr': 0.1, 'hb': -0.1,
        'vignette': 0.5, 'grain': 0.4, 'sharpen': 0.5, 'aberration': 0.5,
        'intensity': 0.6,
      },
      lens: 'glitch',
      auto: true,
    );
    clips[2].adjust = Adjustments(lens: 'vhs', preset: FilterPreset.sepia);
    clips[3].adjust = Adjustments(lens: 'fisheye', preset: FilterPreset.bw);
    final cube = '${dir.path}/id.cube';
    File(cube).writeAsStringSync(
        'LUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n');
    clips[1].adjust = Adjustments(lut: cube, saturation: 0.2);
    clips[4].adjust = Adjustments(preset: FilterPreset.cine, v: {'intensity': 0.8});
    clips[5].adjust = Adjustments(preset: FilterPreset.tonemap);
    clips[0].fx.stabilize = true;
    clips[1].fx.grid = 2;
    clips[4].speed = 0.5;
    clips[4].fx.smooth = true;
    clips[4].outMs = 1000;
    final project = Project(name: 'fx', clips: clips);
    final out = '${dir.path}/out.mp4';
    final job = buildFfmpegJob(
      project: project,
      settings: ExportSettings(slashFilterFile: _slash, shortSide: 360, fps: 30, quality: Quality.low),
      encoder: const EncoderChoice('libx264', 'cpu', VideoCodec.h264),
      outputPath: out,
      fontFile: '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      workDir: dir.path,
    );
    File('${dir.path}/graph.txt').writeAsStringSync(job.filterScript);
    final r = await Process.run('ffmpeg', job.args);
    expect(r.exitCode, 0, reason: '${r.stderr}\n${job.filterScript}');
    final probe = Process.runSync('ffprobe', [
      '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', out,
    ]);
    expect(double.parse((probe.stdout as String).trim()), closeTo(11.6, 0.4));
    dir.deleteSync(recursive: true);
  });

  test('contenedores, rango, marca de agua y tamaño objetivo', () async {
    if (!hasFfmpeg) return;
    final dir = Directory.systemTemp.createTempSync('ipve_ct');
    final a = '${dir.path}/a.mp4';
    final img = '${dir.path}/w.png';
    expect(Process.runSync('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'lavfi', '-i', 'testsrc2=s=640x360:r=30:d=3', '-f', 'lavfi', '-i', 'sine=f=440:d=3', '-c:v', 'libx264', '-c:a', 'aac', '-shortest', a]).exitCode, 0);
    expect(Process.runSync('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'lavfi', '-i', 'color=c=red:s=200x100', '-frames:v', '1', img]).exitCode, 0);
    final project = Project(name: 'c', clips: [
      MediaClip(path: a, name: 'x', kind: ClipKind.video, sourceDurationMs: 3000, width: 640, height: 360, hasAudio: true, inMs: 0, outMs: 3000),
    ], watermark: img, wmCorner: 1);
    Future<double> run(String container, {int? start, int? end, int mb = 0, bool wm = true}) async {
      final out = '${dir.path}/o_$container.$container';
      final st = ExportSettings(slashFilterFile: _slash, shortSide: 360, fps: 30, quality: Quality.low, container: container, rangeStartMs: start, rangeEndMs: end, targetMb: mb, watermark: wm);
      final enc = container == 'webm' ? const EncoderChoice('libx264', 'cpu', VideoCodec.h264) : const EncoderChoice('libx264', 'cpu', VideoCodec.h264);
      final job = buildFfmpegJob(project: project, settings: st, encoder: enc, outputPath: out, fontFile: '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf', workDir: dir.path);
      File('${dir.path}/graph.txt').writeAsStringSync(job.filterScript);
      final r = await Process.run('ffmpeg', job.args);
      expect(r.exitCode, 0, reason: '$container ${r.stderr}\n${job.filterScript}');
      final pr = Process.runSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', out]);
      return double.parse((pr.stdout as String).trim());
    }
    expect(await run('mp4'), closeTo(3, 0.3));
    expect(await run('mkv', start: 500, end: 2500), closeTo(2, 0.3));
    expect(await run('mov', mb: 1), closeTo(3, 0.3));
    expect(await run('webm'), closeTo(3, 0.3));
    expect(await run('gif'), closeTo(3, 0.4));
    expect(await run('mp3', wm: false), closeTo(3, 0.3));
    expect(await run('wav'), closeTo(3, 0.3));
    expect(await run('m4a'), closeTo(3, 0.3));
    dir.deleteSync(recursive: true);
  });

  test('interpolación de keyframes y curvas', () {
    final ks = [
      Keyframe(ms: 0, x: 0, curve: 'linear'),
      Keyframe(ms: 1000, x: 1, curve: 'hold'),
      Keyframe(ms: 2000, x: 0.5),
    ];
    expect(evalKeyframes(ks, -100, KeyProp.x), 0);
    expect(evalKeyframes(ks, 500, KeyProp.x), closeTo(0.5, 1e-9));
    expect(evalKeyframes(ks, 1500, KeyProp.x), 1); // hold
    expect(evalKeyframes(ks, 5000, KeyProp.x), 0.5);
    expect(evalKeyframes([], 0, KeyProp.x), isNull);
    expect(applyCurve('easeIn', 0.5), 0.25);
    expect(applyCurve('easeInOut', 0.5), closeTo(0.5, 1e-9));
    final back = Keyframe.fromJson(ks[1].toJson());
    expect(back.curve, 'hold');
  });
}
