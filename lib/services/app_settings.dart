import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// Ajustes de rendimiento de la aplicación.
class AppSettings {
  /// Altura de los proxys de la vista previa (0 = desactivados).
  static int proxyHeight = 480;

  /// Porcentaje de núcleos de CPU que se pueden usar (25..100).
  static int cpuPercent = 100;

  static Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      proxyHeight = sp.getInt('proxyHeight') ?? 480;
      cpuPercent = sp.getInt('cpuPercent') ?? 100;
    } catch (_) {}
  }

  static Future<void> save() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt('proxyHeight', proxyHeight);
      await sp.setInt('cpuPercent', cpuPercent);
    } catch (_) {}
  }

  /// Hilos permitidos según el límite de CPU.
  static int get threads =>
      (Platform.numberOfProcessors * cpuPercent / 100).round().clamp(1, 256);

  /// Recomendación según el equipo.
  static String get recommendation {
    final c = Platform.numberOfProcessors;
    if (c <= 4) return 'Equipo modesto ($c núcleos): usa proxys de 360p y límite de CPU 75%.';
    if (c <= 8) return 'Equipo medio ($c núcleos): proxys de 480p recomendados.';
    return 'Equipo potente ($c núcleos): proxys de 720p o sin proxys.';
  }
}
