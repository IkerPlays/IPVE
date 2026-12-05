import '../../models/project.dart';

enum VideoCodec { h264, hevc, av1 }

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

/// Contenedores de salida.
const containerLabels = <String, String>{
  'mp4': 'MP4 (vídeo)',
  'mkv': 'MKV (vídeo)',
  'mov': 'MOV (vídeo)',
  'webm': 'WebM (VP9 + Opus)',
  'gif': 'GIF animado',
  'mp3': 'Solo audio MP3',
  'm4a': 'Solo audio AAC (M4A)',
  'wav': 'Solo audio WAV',
};

/// Presets de exportación para redes sociales.
class ExportPreset {
  final String label;
  final int shortSide, fps;
  final VideoCodec codec;
  final Quality quality;
  final int targetMb;
  const ExportPreset(
    this.label,
    this.shortSide,
    this.fps,
    this.codec,
    this.quality, [
    this.targetMb = 0,
  ]);
}

const exportPresets = <ExportPreset>[
  ExportPreset('YouTube 1080p60', 1080, 60, VideoCodec.h264, Quality.high),
  ExportPreset('YouTube 4K', 2160, 60, VideoCodec.hevc, Quality.high),
  ExportPreset('TikTok / Reels', 1080, 30, VideoCodec.h264, Quality.high),
  ExportPreset('Instagram', 1080, 30, VideoCodec.h264, Quality.medium),
  ExportPreset('WhatsApp', 720, 30, VideoCodec.h264, Quality.low, 16),
  ExportPreset('Discord (8 MB)', 720, 30, VideoCodec.h264, Quality.low, 8),
];

class ExportSettings {
  int shortSide;
  int fps;
  VideoCodec codec;
  Quality quality;
  bool hardware;
  String container;
  int bitrateKbps; // 0 = automático
  int targetMb; // 0 = sin límite de tamaño
  int? rangeStartMs, rangeEndMs; // exportar solo un fragmento
  bool watermark;
  int threads; // 0 = automático

  /// FFmpeg ≥ 7 sustituyó `-filter_complex_script f` por `-/filter_complex f`.
  bool slashFilterFile;

  ExportSettings({
    this.shortSide = 1080,
    this.fps = 30,
    this.codec = VideoCodec.h264,
    this.quality = Quality.high,
    this.hardware = true,
    this.container = 'mp4',
    this.bitrateKbps = 0,
    this.targetMb = 0,
    this.rangeStartMs,
    this.rangeEndMs,
    this.watermark = true,
    this.threads = 0,
    this.slashFilterFile = false,
  });

  bool get audioOnly => const ['mp3', 'm4a', 'wav'].contains(container);
  bool get isGif => container == 'gif';

  /// Duración exportada (fragmento o total).
  int rangeMs(int totalMs) {
    final s = (rangeStartMs ?? 0).clamp(0, totalMs);
    final e = (rangeEndMs ?? totalMs).clamp(s, totalMs);
    return e - s;
  }

  void applyPreset(ExportPreset p) {
    shortSide = p.shortSide;
    fps = p.fps;
    codec = p.codec;
    quality = p.quality;
    targetMb = p.targetMb;
    bitrateKbps = 0;
  }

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
  int bitrate(int w, int h, VideoCodec c, {int durationMs = 0}) {
    if (bitrateKbps > 0) return bitrateKbps * 1000;
    if (targetMb > 0 && durationMs > 0) {
      final total = targetMb * 8 * 1000 * 1000 * 0.95;
      return (total / (durationMs / 1000) - 128000).clamp(100000, 180000000).round();
    }
    const bpp = {
      Quality.low: 0.05,
      Quality.medium: 0.09,
      Quality.high: 0.14,
      Quality.max: 0.22,
    };
    var b = w * h * fps * bpp[quality]!;
    if (c == VideoCodec.hevc) b *= 0.65;
    if (c == VideoCodec.av1) b *= 0.5;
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
