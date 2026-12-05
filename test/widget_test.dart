import 'package:flutter_test/flutter_test.dart';
import 'package:ipve/models/project.dart';

void main() {
  test('Project JSON round-trip', () {
    final p = Project(name: 'x');
    p.clips.add(MediaClip(
      path: '/a.mp4',
      name: 'a.mp4',
      kind: ClipKind.video,
      sourceDurationMs: 10000,
      width: 1920,
      height: 1080,
      hasAudio: true,
      inMs: 1000,
      outMs: 5000,
      speed: 2,
    ));
    final q = Project.decode(p.encode());
    expect(q.clips.single.durationMs, 2000);
    expect(q.totalMs, 2000);
  });
}
