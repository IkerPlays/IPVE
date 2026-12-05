import 'dart:io';

import 'package:path/path.dart' as p;

/// Localiza ffmpeg/ffprobe en escritorio. En Windows se distribuyen dentro de
/// la carpeta `tools` junto al ejecutable; si no están, se usa el PATH.
class FfmpegLocator {
  static String _find(String name) {
    final exe = Platform.isWindows ? '$name.exe' : name;
    final dir = p.dirname(Platform.resolvedExecutable);
    for (final candidate in [
      p.join(dir, 'tools', exe),
      p.join(dir, exe),
    ]) {
      if (File(candidate).existsSync()) return candidate;
    }
    return name;
  }

  static final String ffmpeg = _find('ffmpeg');
  static final String ffprobe = _find('ffprobe');

  /// Fuente para drawtext.
  static String get fontFile {
    if (Platform.isWindows) {
      final win = Platform.environment['WINDIR'] ?? r'C:\Windows';
      for (final f in ['segoeui.ttf', 'arial.ttf']) {
        final path = p.join(win, 'Fonts', f);
        if (File(path).existsSync()) return path;
      }
      return p.join(win, 'Fonts', 'arial.ttf');
    }
    for (final f in [
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      '/usr/share/fonts/dejavu/DejaVuSans.ttf',
      '/Library/Fonts/Arial.ttf',
    ]) {
      if (File(f).existsSync()) return f;
    }
    return '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf';
  }
}
