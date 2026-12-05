import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ipve/services/media_tools.dart';

void main() {
  var hasFfmpeg = false;
  try {
    hasFfmpeg = Process.runSync('ffmpeg', ['-version']).exitCode == 0;
  } catch (_) {}

  test('detecta escenas, silencios y ritmo', () async {
    if (!hasFfmpeg) return;
    final dir = Directory.systemTemp.createTempSync('ipve_an');
    final f = '${dir.path}/s.mp4';
    // 3 s rojo → 3 s azul; audio: tono 2 s, silencio 2 s, golpes 2 s.
    final r = Process.runSync('ffmpeg', [
      '-y', '-loglevel', 'error',
      '-f', 'lavfi', '-i', 'color=c=red:s=320x180:r=25:d=3',
      '-f', 'lavfi', '-i', 'color=c=blue:s=320x180:r=25:d=3',
      '-f', 'lavfi', '-i', 'sine=f=440:d=2',
      '-f', 'lavfi', '-i', 'anullsrc=r=44100:cl=mono:d=2',
      '-f', 'lavfi', '-i', "aevalsrc='if(lt(mod(t,0.5),0.08),0.9*sin(2*PI*200*t),0)':d=2:s=44100",
      '-filter_complex',
      '[0:v][1:v]concat=n=2:v=1:a=0[v];[2:a][3:a][4:a]concat=n=3:v=0:a=1,aformat=sample_rates=44100:channel_layouts=mono[a]',
      '-map', '[v]', '-map', '[a]', '-c:v', 'libx264', '-c:a', 'aac', f,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final scenes = await MediaTools.detectScenes(f, 0, 6000);
    expect(scenes.length, 1);
    expect(scenes.first, closeTo(3000, 200));
    final sil = await MediaTools.detectSilence(f, 0, 6000);
    expect(sil, isNotEmpty);
    expect(sil.first.$1, closeTo(2000, 300));
    final beats = await MediaTools.detectBeats(f, 4000, 6000);
    expect(beats.length, inInclusiveRange(2, 6));
    dir.deleteSync(recursive: true);
  });
}
