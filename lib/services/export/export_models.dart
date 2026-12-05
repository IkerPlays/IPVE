import '../../models/project.dart';

enum VideoCodec { h264, hevc }

enum Quality { low, medium, high, max }

extension QualityLabel on Quality {
  String get label => switch (this) {
        Quality.low => 'Baja',
        Quality.medium => 'Media',
        Quality.high => 'Alta',
        Quality.max => 'Máxima',
      };
}

class ResolutionPreset {
  final String label;
  final int shortSide;
  const ResolutionPreset(this.label, this.shortSide);
}

const resolutionPresets = <ResolutionPreset>[
  ResolutionPreset('480p', 480),
  ResolutionPreset('720p HD', 720),
  ResolutionPreset('1080p Full HD', 1080),
  ResolutionPreset('1440p 2K', 1440),
  ResolutionPreset('2160p 4K', 2160),
  ResolutionPreset('4320p 8K', 4320),
];

const fpsPresets = <int>[24, 25, 30, 50, 60, 90, 120];

class ExportSettings {
  int shortSide;
  int fps;
  VideoCodec codec;
  Quality quality;
  bool hardware;

  ExportSettings({
    this.shortSide = 1080,
    this.fps = 30,
    this.codec = VideoCodec.h264,
    this.quality = Quality.high,
    this.hardware = true,
  });

  /// Dimensiones de salida (siempre pares) para el aspecto del proyecto.
  (int, int) dimensions(Project p) {
    int even(num v) {
      final r = v.round();
      return r.isOdd ? r + 1 : r;
    }

    if (p.aspect >= 1) {
      return (even(shortSide * p.aspect), shortSide);
    }
    return (shortSide, even(shortSide / p.aspect));
  }

  /// Bitrate objetivo en bits/s según resolución, fps, códec y calidad.
  int bitrate(int w, int h, VideoCodec c) {
    const bpp = {
      Quality.low: 0.05,
      Quality.medium: 0.09,
      Quality.high: 0.14,
      Quality.max: 0.22,
    };
    var b = w * h * fps * bpp[quality]!;
    if (c == VideoCodec.hevc) b *= 0.65;
    return b.clamp(1500000, 180000000).round();
  }
}

/// Resultado de la detección de encoders disponibles.
class EncoderChoice {
  final String name; // p.ej. h264_nvenc, libx264
  final String family; // nvenc | qsv | amf | cpu
  final VideoCodec codec;
  const EncoderChoice(this.name, this.family, this.codec);

  bool get isHardware => family != 'cpu';
  String get label => switch (family) {
        'nvenc' => 'GPU NVIDIA (NVENC)',
        'qsv' => 'GPU Intel (QuickSync)',
        'amf' => 'GPU AMD (AMF)',
        'mediacodec' => 'Hardware del dispositivo (MediaCodec)',
        _ => 'CPU (software)',
      };
}

typedef ProgressCallback = void Function(double progress);

class ExportCancelled implements Exception {
  @override
  String toString() => 'Exportación cancelada';
}

class ExportFailure implements Exception {
  final String message;
  ExportFailure(this.message);
  @override
  String toString() => message;
}
