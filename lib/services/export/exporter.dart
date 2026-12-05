import 'dart:io';

import '../../models/project.dart';
import 'android_exporter.dart';
import 'desktop_exporter.dart';
import 'export_models.dart';

abstract class Exporter {
  /// Encoder que se usará para [settings] (con detección de hardware).
  Future<EncoderChoice> resolveEncoder(ExportSettings settings);

  /// Exporta y devuelve la ruta final del archivo.
  Future<String> export(
    Project project,
    ExportSettings settings, {
    required String outputPath,
    required ProgressCallback onProgress,
  });

  Future<void> cancel();

  static Exporter create() =>
      Platform.isAndroid ? AndroidExporter() : DesktopExporter();
}
