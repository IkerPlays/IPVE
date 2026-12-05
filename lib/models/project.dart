import 'dart:convert';

import 'package:uuid/uuid.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();

enum ClipKind { video, image }

enum FilterPreset { none, bw, sepia, vintage, cool, warm }

extension FilterPresetLabel on FilterPreset {
  String get label => switch (this) {
        FilterPreset.none => 'Original',
        FilterPreset.bw => 'B/N',
        FilterPreset.sepia => 'Sepia',
        FilterPreset.vintage => 'Vintage',
        FilterPreset.cool => 'Frío',
        FilterPreset.warm => 'Cálido',
      };
}

/// Valores de ajuste de color. Todos en rango [-1, 1] salvo [blur] (0..20).
class Adjustments {
  double brightness;
  double contrast;
  double saturation;
  double blur;
  FilterPreset preset;

  Adjustments({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.blur = 0,
    this.preset = FilterPreset.none,
  });

  bool get isNeutral =>
      brightness == 0 &&
      contrast == 0 &&
      saturation == 0 &&
      blur == 0 &&
      preset == FilterPreset.none;

  Adjustments copy() => Adjustments(
        brightness: brightness,
        contrast: contrast,
        saturation: saturation,
        blur: blur,
        preset: preset,
      );

  Map<String, dynamic> toJson() => {
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'blur': blur,
        'preset': preset.name,
      };

  factory Adjustments.fromJson(Map<String, dynamic> j) => Adjustments(
        brightness: (j['brightness'] ?? 0).toDouble(),
        contrast: (j['contrast'] ?? 0).toDouble(),
        saturation: (j['saturation'] ?? 0).toDouble(),
        blur: (j['blur'] ?? 0).toDouble(),
        preset: FilterPreset.values.firstWhere(
          (p) => p.name == j['preset'],
          orElse: () => FilterPreset.none,
        ),
      );
}

/// MediaClip de la pista principal de vídeo/imagen. Los clips se reproducen en
/// secuencia (pista magnética, como CapCut).
class MediaClip {
  final String id;
  String path;
  String name;
  ClipKind kind;
  int sourceDurationMs; // duración del archivo (imágenes: 0)
  int width;
  int height;
  bool hasAudio;
  int inMs; // recorte inicio dentro del archivo
  int outMs; // recorte fin dentro del archivo
  double speed;
  double volume; // 0..2
  int fadeInMs;
  int fadeOutMs;
  int rotation; // 0, 90, 180, 270
  bool flipH;
  bool flipV;
  bool fill; // true = rellenar (recorta), false = ajustar (barras negras)
  Adjustments adjust;
  String? thumbPath;

  MediaClip({
    String? id,
    required this.path,
    required this.name,
    required this.kind,
    required this.sourceDurationMs,
    required this.width,
    required this.height,
    required this.hasAudio,
    required this.inMs,
    required this.outMs,
    this.speed = 1,
    this.volume = 1,
    this.fadeInMs = 0,
    this.fadeOutMs = 0,
    this.rotation = 0,
    this.flipH = false,
    this.flipV = false,
    this.fill = false,
    Adjustments? adjust,
    this.thumbPath,
  })  : id = id ?? newId(),
        adjust = adjust ?? Adjustments();

  /// Duración en la línea de tiempo (tras aplicar la velocidad).
  int get durationMs => ((outMs - inMs) / speed).round().clamp(1, 1 << 31);

  MediaClip copy({bool newIdentity = false}) => MediaClip(
        id: newIdentity ? newId() : id,
        path: path,
        name: name,
        kind: kind,
        sourceDurationMs: sourceDurationMs,
        width: width,
        height: height,
        hasAudio: hasAudio,
        inMs: inMs,
        outMs: outMs,
        speed: speed,
        volume: volume,
        fadeInMs: fadeInMs,
        fadeOutMs: fadeOutMs,
        rotation: rotation,
        flipH: flipH,
        flipV: flipV,
        fill: fill,
        adjust: adjust.copy(),
        thumbPath: thumbPath,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'name': name,
        'kind': kind.name,
        'sourceDurationMs': sourceDurationMs,
        'width': width,
        'height': height,
        'hasAudio': hasAudio,
        'inMs': inMs,
        'outMs': outMs,
        'speed': speed,
        'volume': volume,
        'fadeInMs': fadeInMs,
        'fadeOutMs': fadeOutMs,
        'rotation': rotation,
        'flipH': flipH,
        'flipV': flipV,
        'fill': fill,
        'adjust': adjust.toJson(),
        'thumbPath': thumbPath,
      };

  factory MediaClip.fromJson(Map<String, dynamic> j) => MediaClip(
        id: j['id'],
        path: j['path'],
        name: j['name'] ?? '',
        kind: ClipKind.values.firstWhere((k) => k.name == j['kind'],
            orElse: () => ClipKind.video),
        sourceDurationMs: j['sourceDurationMs'] ?? 0,
        width: j['width'] ?? 0,
        height: j['height'] ?? 0,
        hasAudio: j['hasAudio'] ?? true,
        inMs: j['inMs'] ?? 0,
        outMs: j['outMs'] ?? 0,
        speed: (j['speed'] ?? 1).toDouble(),
        volume: (j['volume'] ?? 1).toDouble(),
        fadeInMs: j['fadeInMs'] ?? 0,
        fadeOutMs: j['fadeOutMs'] ?? 0,
        rotation: j['rotation'] ?? 0,
        flipH: j['flipH'] ?? false,
        flipV: j['flipV'] ?? false,
        fill: j['fill'] ?? false,
        adjust: j['adjust'] == null
            ? null
            : Adjustments.fromJson(Map<String, dynamic>.from(j['adjust'])),
        thumbPath: j['thumbPath'],
      );
}

/// Texto superpuesto con tiempos absolutos en la línea de tiempo.
class TextItem {
  final String id;
  String text;
  int startMs;
  int endMs;
  double x; // centro, 0..1
  double y; // centro, 0..1
  double size; // altura de fuente relativa al alto del vídeo (0.02..0.2)
  int color; // ARGB
  bool box; // fondo semitransparente

  TextItem({
    String? id,
    required this.text,
    required this.startMs,
    required this.endMs,
    this.x = 0.5,
    this.y = 0.5,
    this.size = 0.07,
    this.color = 0xFFFFFFFF,
    this.box = false,
  }) : id = id ?? newId();

  TextItem copy({bool newIdentity = false}) => TextItem(
        id: newIdentity ? newId() : id,
        text: text,
        startMs: startMs,
        endMs: endMs,
        x: x,
        y: y,
        size: size,
        color: color,
        box: box,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'startMs': startMs,
        'endMs': endMs,
        'x': x,
        'y': y,
        'size': size,
        'color': color,
        'box': box,
      };

  factory TextItem.fromJson(Map<String, dynamic> j) => TextItem(
        id: j['id'],
        text: j['text'] ?? '',
        startMs: j['startMs'] ?? 0,
        endMs: j['endMs'] ?? 2000,
        x: (j['x'] ?? 0.5).toDouble(),
        y: (j['y'] ?? 0.5).toDouble(),
        size: (j['size'] ?? 0.07).toDouble(),
        color: j['color'] ?? 0xFFFFFFFF,
        box: j['box'] ?? false,
      );
}

/// Audio extra (música, locuciones) colocado libremente en la línea de tiempo.
class AudioItem {
  final String id;
  String path;
  String name;
  int sourceDurationMs;
  int startMs; // posición en la línea de tiempo
  int inMs;
  int outMs;
  double volume;

  AudioItem({
    String? id,
    required this.path,
    required this.name,
    required this.sourceDurationMs,
    required this.startMs,
    required this.inMs,
    required this.outMs,
    this.volume = 1,
  }) : id = id ?? newId();

  int get durationMs => (outMs - inMs).clamp(1, 1 << 31);
  int get endMs => startMs + durationMs;

  AudioItem copy({bool newIdentity = false}) => AudioItem(
        id: newIdentity ? newId() : id,
        path: path,
        name: name,
        sourceDurationMs: sourceDurationMs,
        startMs: startMs,
        inMs: inMs,
        outMs: outMs,
        volume: volume,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'name': name,
        'sourceDurationMs': sourceDurationMs,
        'startMs': startMs,
        'inMs': inMs,
        'outMs': outMs,
        'volume': volume,
      };

  factory AudioItem.fromJson(Map<String, dynamic> j) => AudioItem(
        id: j['id'],
        path: j['path'],
        name: j['name'] ?? '',
        sourceDurationMs: j['sourceDurationMs'] ?? 0,
        startMs: j['startMs'] ?? 0,
        inMs: j['inMs'] ?? 0,
        outMs: j['outMs'] ?? 0,
        volume: (j['volume'] ?? 1).toDouble(),
      );
}

class AspectPreset {
  final String label;
  final int w;
  final int h;
  const AspectPreset(this.label, this.w, this.h);
  double get ratio => w / h;
}

const aspectPresets = <AspectPreset>[
  AspectPreset('16:9', 16, 9),
  AspectPreset('9:16', 9, 16),
  AspectPreset('1:1', 1, 1),
  AspectPreset('4:5', 4, 5),
  AspectPreset('4:3', 4, 3),
  AspectPreset('21:9', 21, 9),
];

class Project {
  final String id;
  String name;
  int aspectW;
  int aspectH;
  List<MediaClip> clips;
  List<TextItem> texts;
  List<AudioItem> audios;
  DateTime updatedAt;

  Project({
    String? id,
    required this.name,
    this.aspectW = 16,
    this.aspectH = 9,
    List<MediaClip>? clips,
    List<TextItem>? texts,
    List<AudioItem>? audios,
    DateTime? updatedAt,
  })  : id = id ?? newId(),
        clips = clips ?? [],
        texts = texts ?? [],
        audios = audios ?? [],
        updatedAt = updatedAt ?? DateTime.now();

  double get aspect => aspectW / aspectH;

  int get totalMs => clips.fold(0, (s, c) => s + c.durationMs);

  /// Inicio de cada clip en la línea de tiempo.
  int clipStart(int index) {
    var t = 0;
    for (var i = 0; i < index; i++) {
      t += clips[i].durationMs;
    }
    return t;
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'id': id,
        'name': name,
        'aspectW': aspectW,
        'aspectH': aspectH,
        'clips': clips.map((c) => c.toJson()).toList(),
        'texts': texts.map((t) => t.toJson()).toList(),
        'audios': audios.map((a) => a.toJson()).toList(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  String encode() => jsonEncode(toJson());

  factory Project.fromJson(Map<String, dynamic> j) => Project(
        id: j['id'],
        name: j['name'] ?? 'Proyecto',
        aspectW: j['aspectW'] ?? 16,
        aspectH: j['aspectH'] ?? 9,
        clips: (j['clips'] as List? ?? [])
            .map((e) => MediaClip.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        texts: (j['texts'] as List? ?? [])
            .map((e) => TextItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        audios: (j['audios'] as List? ?? [])
            .map((e) => AudioItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        updatedAt: DateTime.tryParse(j['updatedAt'] ?? '') ?? DateTime.now(),
      );

  factory Project.decode(String s) =>
      Project.fromJson(Map<String, dynamic>.from(jsonDecode(s)));
}
