import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ipve/models/project.dart';
import 'package:ipve/services/project_store.dart';
import 'package:path/path.dart' as p;

void main() {
  test('empaquetar proyecto, detectar medios perdidos y reenlazar', () async {
    final tmp = Directory.systemTemp.createTempSync('ipve_ps');
    final media = File(p.join(tmp.path, 'clip.mp4'))..writeAsStringSync('video');
    final snd = File(p.join(tmp.path, 'musica.mp3'))..writeAsStringSync('audio');
    final project = Project(name: 'Mi proyecto', clips: [
      MediaClip(path: media.path, name: 'c', kind: ClipKind.video, sourceDurationMs: 1000, width: 10, height: 10, hasAudio: true, inMs: 0, outMs: 1000),
    ]);
    project.audios.add(AudioItem(path: snd.path, name: 'm', sourceDurationMs: 1000, startMs: 0, inMs: 0, outMs: 1000));
    expect(project.missingMedia(), isEmpty);

    final out = Directory(p.join(tmp.path, 'backup'))..createSync();
    final pkg = await ProjectStore.package(project, out.path);
    expect(File(p.join(pkg.path, 'project.json')).existsSync(), isTrue);
    expect(Directory(p.join(pkg.path, 'media')).listSync().length, 2);
    final copy = Project.decode(File(p.join(pkg.path, 'project.json')).readAsStringSync());
    expect(copy.clips.first.path, startsWith('media/'));

    // El original se mueve: faltan archivos y se reenlazan buscando por nombre.
    media.deleteSync();
    snd.deleteSync();
    expect(project.missingMedia().length, 2);
    final n = await ProjectStore.relink(project, pkg.path);
    expect(n, 2);
    expect(project.missingMedia(), isEmpty);
    tmp.deleteSync(recursive: true);
  });
}
