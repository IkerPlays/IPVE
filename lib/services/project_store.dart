import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/project.dart';

/// Guarda cada proyecto como JSON en el directorio de documentos de la app.
class ProjectStore {
  static Future<Directory> _dir() async {
    final base = await getApplicationDocumentsDirectory();
    return Directory(p.join(base.path, 'IPVE', 'projects'))
        .create(recursive: true);
  }

  static Future<Directory> thumbsDir() async {
    final base = await getApplicationSupportDirectory();
    return Directory(p.join(base.path, 'thumbs')).create(recursive: true);
  }

  static Future<List<Project>> list() async {
    final d = await _dir();
    final out = <Project>[];
    await for (final f in d.list()) {
      if (f is File && f.path.endsWith('.json')) {
        try {
          out.add(Project.decode(await f.readAsString()));
        } catch (_) {}
      }
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  static Future<void> save(Project project) async {
    final d = await _dir();
    project.updatedAt = DateTime.now();
    final tmp = File(p.join(d.path, '${project.id}.json.tmp'));
    await tmp.writeAsString(project.encode(), flush: true);
    await tmp.rename(p.join(d.path, '${project.id}.json'));
  }

  static Future<void> delete(Project project) async {
    final d = await _dir();
    final f = File(p.join(d.path, '${project.id}.json'));
    if (await f.exists()) await f.delete();
  }
}
