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

  /// Empaqueta el proyecto con todos sus medios en [destDir]/<nombre> (copia de
  /// seguridad portátil). Devuelve la carpeta creada.
  static Future<Directory> package(Project project, String destDir) async {
    final safe = project.name.replaceAll(RegExp(r'[^\w\- ]'), '_');
    var folder = Directory(p.join(destDir, '$safe.ipve'));
    for (var i = 2; await folder.exists(); i++) {
      folder = Directory(p.join(destDir, '$safe ($i).ipve'));
    }
    await Directory(p.join(folder.path, 'media')).create(recursive: true);
    final copy = Project.decode(project.encode());
    final done = <String, String>{};
    var n = 0;
    copy.mapPaths((path) {
      return done.putIfAbsent(path, () => 'media/${(n++).toString().padLeft(3, '0')}_${p.basename(path)}');
    });
    for (final e in done.entries) {
      final src = File(e.key);
      if (await src.exists()) await src.copy(p.join(folder.path, e.value));
    }
    copy.thumbnailsReset();
    await File(p.join(folder.path, 'project.json'))
        .writeAsString(copy.encode(), flush: true);
    return folder;
  }

  /// Importa un paquete (carpeta .ipve o su project.json). Los medios se copian
  /// a la carpeta de la app para que el proyecto no dependa del paquete.
  static Future<Project> importPackage(String jsonPath) async {
    final root = p.dirname(jsonPath);
    final proj = Project.decode(await File(jsonPath).readAsString());
    final d = await _dir();
    final mediaDir = await Directory(p.join(d.path, 'media_${newId()}')).create(recursive: true);
    proj.mapPaths((path) {
      if (p.isAbsolute(path) && !path.startsWith('media/')) return path;
      final src = p.join(root, path);
      final dst = p.join(mediaDir.path, p.basename(path));
      try {
        File(src).copySync(dst);
        return dst;
      } catch (_) {
        return src;
      }
    });
    final fresh = Project.decode(proj.encode().replaceAll(proj.id, newId()));
    await save(fresh);
    return fresh;
  }

  /// Busca en [folder] (recursivo) los medios perdidos por nombre de archivo.
  /// Devuelve cuántos se enlazaron de nuevo.
  static Future<int> relink(Project project, String folder) async {
    final index = <String, String>{};
    await for (final f in Directory(folder).list(recursive: true, followLinks: false)) {
      if (f is File) {
        final name = p.basename(f.path).toLowerCase();
        index.putIfAbsent(name, () => f.path);
        // Los paquetes numeran los medios (000_nombre.ext).
        index.putIfAbsent(name.replaceFirst(RegExp(r'^\d{3}_'), ''), () => f.path);
      }
    }
    var n = 0;
    project.mapPaths((path) {
      if (File(path).existsSync()) return path;
      final hit = index[p.basename(path.replaceAll('\\', '/')).toLowerCase()];
      if (hit != null) {
        n++;
        return hit;
      }
      return path;
    });
    return n;
  }
}
