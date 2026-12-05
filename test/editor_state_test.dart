import 'package:flutter_test/flutter_test.dart';
import 'package:ipve/models/project.dart';
import 'package:ipve/state/editor_state.dart';

MediaClip clip(String n, int dur) => MediaClip(
      path: '/$n.mp4',
      name: n,
      kind: ClipKind.video,
      sourceDurationMs: dur * 2,
      width: 1920,
      height: 1080,
      hasAudio: true,
      inMs: 0,
      outMs: dur,
    );

EditorState make() {
  final p = Project(name: 't', clips: [clip('a', 4000), clip('b', 3000), clip('c', 2000)]);
  return EditorState(p);
}

void main() {
  test('transiciones solapan clips y acortan el total', () {
    final ed = make();
    expect(ed.totalMs, 9000);
    ed.project.clips[0]
      ..transition = 'fade'
      ..transitionMs = 1000;
    expect(ed.project.clipStart(1), 3000);
    expect(ed.totalMs, 8000);
    expect(ed.clipIndexAt(2999), 0);
    expect(ed.clipIndexAt(3000), 1);
  });

  test('dividir, deshacer y rehacer', () {
    final ed = make();
    ed.seek(1000);
    ed.splitAtPlayhead();
    expect(ed.project.clips.length, 4);
    expect(ed.totalMs, 9000);
    ed.undo();
    expect(ed.project.clips.length, 3);
    ed.redo();
    expect(ed.project.clips.length, 4);
    expect(ed.historyLabels.last, 'Dividir clip');
  });

  test('ripple al borrar, papelera y restaurar', () {
    final ed = make();
    ed.project.texts.add(TextItem(text: 'x', startMs: 5000, endMs: 6000));
    ed.project.markers.add(Marker(ms: 8000));
    ed.select(SelectionType.clip, ed.project.clips[1].id); // b: 4000..7000
    ed.deleteSelected();
    expect(ed.project.clips.length, 2);
    expect(ed.project.texts.single.startMs, 4000); // estaba dentro: pasa al corte
    expect(ed.project.markers.single.ms, 5000);
    expect(ed.project.trash.length, 1);
    ed.restoreFromTrash(ed.project.trash.first);
    expect(ed.project.clips.length, 3);
    expect(ed.project.trash, isEmpty);
  });

  test('slip y roll mantienen la duración', () {
    final ed = make();
    ed.select(SelectionType.clip, ed.project.clips[0].id);
    ed.slipSelected(500);
    expect(ed.project.clips[0].inMs, 500);
    expect(ed.project.clips[0].durationMs, 4000);
    ed.project.clips[0]
      ..inMs = 0
      ..outMs = 4000;
    ed.rollWithNext(300);
    expect(ed.project.clips[0].outMs, 4300);
    expect(ed.project.clips[1].inMs, 300);
    expect(ed.totalMs, 9000);
  });

  test('recortar al cabezal, reordenar, bloqueo y copiar ajustes', () {
    final ed = make();
    ed.select(SelectionType.clip, ed.project.clips[0].id);
    ed.seek(1000);
    ed.trimStartToPlayhead();
    expect(ed.project.clips[0].inMs, 1000);
    ed.reorderClip(0, 2);
    expect(ed.project.clips.last.name, 'a');
    ed.project.lockedTracks.add('v');
    ed.reorderClip(0, 1);
    expect(ed.project.clips.last.name, 'a'); // bloqueada: no cambia

    ed.project.lockedTracks.clear();
    ed.project.clips[0].adjust.brightness = 0.4;
    ed.select(SelectionType.clip, ed.project.clips[0].id);
    ed.copyAdjust();
    ed.select(SelectionType.clip, ed.project.clips[1].id);
    ed.pasteAdjust();
    expect(ed.project.clips[1].adjust.brightness, 0.4);
  });

  test('imán engancha al cabezal y a los cortes', () {
    final ed = make();
    ed.pxPerSecond = 100; // 8 px = 80 ms
    ed.seek(2000);
    expect(ed.snap(2050), 2000);
    expect(ed.snap(3500), 3500);
    expect(ed.snap(4040), 4000); // corte entre a y b
    ed.snapEnabled = false;
    expect(ed.snap(2050), 2050);
  });

  test('proyecto con capas, marcadores y pistas viaja por JSON', () {
    final p = Project(name: 'x', tags: ['a'], fps: 60);
    p.markers.add(Marker(ms: 10, name: 'm'));
    p.overlays.add(OverlayItem(
        path: '/o.mp4', name: 'o', kind: ClipKind.video, sourceDurationMs: 100,
        hasAudio: true, startMs: 0, inMs: 0, outMs: 100, track: 2));
    p.mutedTracks.add('a0');
    final q = Project.decode(p.encode());
    expect(q.fps, 60);
    expect(q.markers.single.name, 'm');
    expect(q.overlayTrackCount, 3);
    expect(q.isMuted('a0'), isTrue);
  });

  test('subtítulos SRT: importar y exportar', () {
    final ed = make();
    const srt = '1\n00:00:01,000 --> 00:00:02,500\nHola\n\n2\n00:00:03,000 --> 00:00:04,000\n<i>Adiós</i>\nlínea 2\n';
    expect(ed.importSubtitles(srt), 2);
    expect(ed.project.texts[0].startMs, 1000);
    expect(ed.project.texts[0].endMs, 2500);
    expect(ed.project.texts[1].text, 'Adiós\nlínea 2');
    expect(ed.exportSrt(), contains('00:00:03,000 --> 00:00:04,000'));
    // Ida y vuelta JSON conserva el estilo.
    final t = TextItem(text: 'x', startMs: 0, endMs: 1, animIn: 'type', rotation: 12, font: 'impact');
    final back = TextItem.fromJson(t.toJson());
    expect(back.animIn, 'type');
    expect(back.rotation, 12);
    expect(back.font, 'impact');
  });
}
