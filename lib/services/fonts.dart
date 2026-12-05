import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Catálogo de fuentes: clave → (nombre en pantalla, archivo de Windows).
const fontCatalog = <String, (String, String)>{
  'arial': ('Arial', 'arial.ttf'),
  'arialbd': ('Arial Negrita', 'arialbd.ttf'),
  'impact': ('Impact', 'impact.ttf'),
  'segoeui': ('Segoe UI', 'segoeui.ttf'),
  'segoeuib': ('Segoe UI Negrita', 'segoeuib.ttf'),
  'comic': ('Comic Sans MS', 'comic.ttf'),
  'times': ('Times New Roman', 'times.ttf'),
  'cour': ('Courier New', 'cour.ttf'),
  'georgia': ('Georgia', 'georgia.ttf'),
  'verdana': ('Verdana', 'verdana.ttf'),
  'trebuc': ('Trebuchet MS', 'trebuc.ttf'),
  'bahnschrift': ('Bahnschrift', 'bahnschrift.ttf'),
  'consola': ('Consolas', 'consola.ttf'),
};

String? _windowsFonts() {
  final win = Platform.environment['WINDIR'] ?? r'C:\Windows';
  return p.join(win, 'Fonts');
}

/// Ruta del archivo de fuente para exportar. [key] puede ser una clave del
/// catálogo o la ruta de una fuente importada (.ttf/.otf). null = predeterminada.
String? resolveFontFile(String key) {
  if (key.isEmpty) return null;
  final entry = fontCatalog[key];
  if (entry != null) {
    final f = p.join(_windowsFonts()!, entry.$2);
    return File(f).existsSync() ? f : null;
  }
  return File(key).existsSync() ? key : null;
}

/// Familia de Flutter para la vista previa.
String? previewFamily(String key) {
  if (key.isEmpty) return null;
  final entry = fontCatalog[key];
  if (entry != null) return entry.$1.replaceAll(' Negrita', '');
  return 'ipve_${key.hashCode.toUnsigned(31)}';
}

final _loaded = <String>{};

/// Registra una fuente importada para la vista previa.
Future<void> loadCustomFont(String path) async {
  if (_loaded.contains(path)) return;
  try {
    final bytes = await File(path).readAsBytes();
    final loader = FontLoader('ipve_${path.hashCode.toUnsigned(31)}')
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
    _loaded.add(path);
  } catch (_) {}
}
