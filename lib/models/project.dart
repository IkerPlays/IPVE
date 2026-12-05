import 'dart:convert';
import 'dart:io';

import 'package:uuid/uuid.dart';

import 'audio_fx.dart';
import 'keyframes.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();

enum ClipKind { video, image }

enum FilterPreset { none, bw, sepia, vintage, cool, warm, cine, neon, retro, anime, tonemap }

extension FilterPresetLabel on FilterPreset {
  String get label => switch (this) {
    FilterPreset.none => 'Original',
    FilterPreset.bw => 'B/N',
    FilterPreset.sepia => 'Sepia',
    FilterPreset.vintage => 'Vintage',
    FilterPreset.cool => 'Frío',
    FilterPreset.warm => 'Cálido',
    FilterPreset.cine => 'Cine',
    FilterPreset.neon => 'Neón',
    FilterPreset.retro => 'Retro',
    FilterPreset.anime => 'Anime',
    FilterPreset.tonemap => 'HDR→SDR',
  };
}

/// Valores de ajuste de color. Todos en rango [-1, 1] salvo [blur] (0..20).
class Adjustments {
  double brightness;
  double contrast;
  double saturation;
  double blur;
  FilterPreset preset;

  /// Ajustes avanzados (tanda 3): temp, tint, exposure, highlights, shadows,
  /// whites, blacks, vignette, grain, sharpen, aberration, intensity (0..1,
  /// por defecto 1) y la rueda de color lift/gamma/gain (lr, lg, lb, gr, gg,
  /// gb, hr, hg, hb).
  Map<String, double> v;
  String? lut; // ruta de un .cube
  String lens; // 'none' | 'fisheye' | 'glitch' | 'vhs'
  bool auto; // autocorrección de color

  Adjustments({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.blur = 0,
    this.preset = FilterPreset.none,
    Map<String, double>? v,
    this.lut,
    this.lens = 'none',
    this.auto = false,
  }) : v = v ?? {};

  double get(String k, [double def = 0]) => v[k] ?? def;
  void put(String k, double x, [double def = 0]) {
    if (x == def) {
      v.remove(k);
    } else {
      v[k] = x;
    }
  }

  bool get isNeutral =>
      brightness == 0 &&
      contrast == 0 &&
      saturation == 0 &&
      blur == 0 &&
      preset == FilterPreset.none &&
      v.isEmpty &&
      lut == null &&
      lens == 'none' &&
      !auto;

  Adjustments copy() => Adjustments(
    brightness: brightness,
    contrast: contrast,
    saturation: saturation,
    blur: blur,
    preset: preset,
    v: Map.of(v),
    lut: lut,
    lens: lens,
    auto: auto,
  );

  Map<String, dynamic> toJson() => {
    'brightness': brightness,
    'contrast': contrast,
    'saturation': saturation,
    'blur': blur,
    'preset': preset.name,
    'v': v,
    'lut': lut,
    'lens': lens,
    'auto': auto,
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
    v: {
      for (final e in (j['v'] as Map? ?? {}).entries)
        e.key as String: (e.value as num).toDouble(),
    },
    lut: j['lut'],
    lens: j['lens'] ?? 'none',
    auto: j['auto'] ?? false,
  );
}

/// Movimiento y efectos de vídeo por clip (tanda 2).
class ClipFx {
  bool reverse;
  double angle; // rotación libre en grados (-180..180)
  double zoom0, zoom1; // 1..4 (Ken Burns de inicio a fin)
  double px0, py0, px1, py1; // desplazamiento -1..1
  double opacity; // 0..1
  String bg; // 'black' | 'blur' | 'color'
  int bgColor; // RGB
  double border; // grosor relativo al alto (0..0.05)
  int borderColor;
  double pixelate; // 0..1
  String cropAspect; // '' = sin recorte, o '1:1', '9:16'...
  String maskShape; // 'none' | 'circle' | 'rect'
  double maskSize, maskFeather, maskRound;
  bool ramp; // rampa de velocidad lineal (c.speed = media)
  double rampFrom, rampTo;
  bool stabilize;
  int grid; // 1 = normal, 2..4 = cuadrícula NxN del mismo clip
  bool smooth; // cámara lenta con interpolación de fotogramas
  bool chroma;
  int chromaColor;
  double chromaSim, chromaBlend;

  ClipFx({
    this.cropAspect = '',
    this.maskShape = 'none',
    this.maskSize = 0.9,
    this.maskFeather = 0,
    this.maskRound = 0.25,
    this.smooth = false,
    this.stabilize = false,
    this.grid = 1,
    this.ramp = false,
    this.rampFrom = 1,
    this.rampTo = 2,
    this.chroma = false,
    this.chromaColor = 0x00FF00,
    this.chromaSim = 0.3,
    this.chromaBlend = 0.1,
    this.reverse = false,
    this.angle = 0,
    this.zoom0 = 1,
    this.zoom1 = 1,
    this.px0 = 0,
    this.py0 = 0,
    this.px1 = 0,
    this.py1 = 0,
    this.opacity = 1,
    this.bg = 'black',
    this.bgColor = 0x1E3A8A,
    this.border = 0,
    this.borderColor = 0xFFFFFF,
    this.pixelate = 0,
  });

  bool get animated =>
      zoom0 != zoom1 || px0 != px1 || py0 != py1;
  bool get hasZoom => zoom0 != 1 || zoom1 != 1 || px0 != 0 || py0 != 0 || px1 != 0 || py1 != 0;
  bool get isNeutral =>
      !reverse &&
      angle == 0 &&
      !hasZoom &&
      opacity == 1 &&
      bg == 'black' &&
      border == 0 &&
      pixelate == 0 &&
      cropAspect.isEmpty &&
      maskShape == 'none' &&
      !smooth &&
      !stabilize &&
      grid == 1 &&
      !ramp &&
      !chroma;

  ClipFx copy() => ClipFx.fromJson(toJson());

  Map<String, dynamic> toJson() => {
    'reverse': reverse,
    'angle': angle,
    'zoom0': zoom0,
    'zoom1': zoom1,
    'px0': px0,
    'py0': py0,
    'px1': px1,
    'py1': py1,
    'opacity': opacity,
    'bg': bg,
    'bgColor': bgColor,
    'border': border,
    'borderColor': borderColor,
    'pixelate': pixelate,
    'cropAspect': cropAspect,
    'maskShape': maskShape,
    'maskSize': maskSize,
    'maskFeather': maskFeather,
    'maskRound': maskRound,
    'smooth': smooth,
    'stabilize': stabilize,
    'grid': grid,
    'ramp': ramp,
    'rampFrom': rampFrom,
    'rampTo': rampTo,
    'chroma': chroma,
    'chromaColor': chromaColor,
    'chromaSim': chromaSim,
    'chromaBlend': chromaBlend,
  };

  factory ClipFx.fromJson(Map<String, dynamic> j) {
    double d(String k, double def) => (j[k] ?? def).toDouble();
    return ClipFx(
      reverse: j['reverse'] ?? false,
      angle: d('angle', 0),
      zoom0: d('zoom0', 1),
      zoom1: d('zoom1', 1),
      px0: d('px0', 0),
      py0: d('py0', 0),
      px1: d('px1', 0),
      py1: d('py1', 0),
      opacity: d('opacity', 1),
      bg: j['bg'] ?? 'black',
      bgColor: j['bgColor'] ?? 0x1E3A8A,
      border: d('border', 0),
      borderColor: j['borderColor'] ?? 0xFFFFFF,
      pixelate: d('pixelate', 0),
      cropAspect: j['cropAspect'] ?? '',
      maskShape: j['maskShape'] ?? 'none',
      maskSize: d('maskSize', 0.9),
      maskFeather: d('maskFeather', 0),
      maskRound: d('maskRound', 0.25),
      smooth: j['smooth'] ?? false,
      stabilize: j['stabilize'] ?? false,
      grid: j['grid'] ?? 1,
      ramp: j['ramp'] ?? false,
      rampFrom: d('rampFrom', 1),
      rampTo: d('rampTo', 2),
      chroma: j['chroma'] ?? false,
      chromaColor: j['chromaColor'] ?? 0x00FF00,
      chromaSim: d('chromaSim', 0.3),
      chromaBlend: d('chromaBlend', 0.1),
    );
  }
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
  ClipFx fx;
  AudioFx afx;
  String? proxyPath; // copia ligera para la vista previa
  String? thumbPath;
  List<String> strip; // miniaturas repartidas por el clip original
  String transition; // transición hacia el clip siguiente
  int transitionMs;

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
    ClipFx? fx,
    AudioFx? afx,
    this.proxyPath,
    this.thumbPath,
    List<String>? strip,
    this.transition = 'none',
    this.transitionMs = 600,
  }) : id = id ?? newId(),
       strip = strip ?? [],
       fx = fx ?? ClipFx(),
       afx = afx ?? AudioFx(),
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
    fx: fx.copy(),
    afx: afx.copy(),
    proxyPath: proxyPath,
    thumbPath: thumbPath,
    strip: List.of(strip),
    transition: transition,
    transitionMs: transitionMs,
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
    'fx': fx.toJson(),
    'afx': afx.toJson(),
    'proxyPath': proxyPath,
    'thumbPath': thumbPath,
    'strip': strip,
    'transition': transition,
    'transitionMs': transitionMs,
  };

  factory MediaClip.fromJson(Map<String, dynamic> j) => MediaClip(
    id: j['id'],
    path: j['path'],
    name: j['name'] ?? '',
    kind: ClipKind.values.firstWhere(
      (k) => k.name == j['kind'],
      orElse: () => ClipKind.video,
    ),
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
    fx: j['fx'] == null
        ? null
        : ClipFx.fromJson(Map<String, dynamic>.from(j['fx'])),
    afx: j['afx'] == null
        ? null
        : AudioFx.fromJson(Map<String, dynamic>.from(j['afx'])),
    proxyPath: j['proxyPath'],
    thumbPath: j['thumbPath'],
    strip: (j['strip'] as List?)?.cast<String>(),
    transition: j['transition'] ?? 'none',
    transitionMs: j['transitionMs'] ?? 600,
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
  String kind; // 'text' | 'counter' | 'bar'
  String font; // '' = por defecto, clave de fuente o ruta .ttf/.otf
  int align; // 0 izquierda, 1 centro, 2 derecha
  double lineSpacing; // espacio extra entre líneas (relativo al tamaño)
  double outline; // grosor del contorno (relativo al tamaño)
  int outlineColor;
  bool shadow;
  double rotation; // grados
  String animIn; // 'none' | 'fade' | 'slide' | 'type' | 'scroll'
  String animOut; // 'none' | 'fade' | 'slide'
  int animMs;
  double barW, barH; // para kind 'bar' (relativos al encuadre)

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
    this.kind = 'text',
    this.font = '',
    this.align = 1,
    this.lineSpacing = 0,
    this.outline = 0,
    this.outlineColor = 0xFF000000,
    this.shadow = true,
    this.rotation = 0,
    this.animIn = 'none',
    this.animOut = 'none',
    this.animMs = 500,
    this.barW = 0.6,
    this.barH = 0.02,
  }) : id = id ?? newId();

  TextItem copy({bool newIdentity = false}) => TextItem.fromJson(
    {...toJson(), if (newIdentity) 'id': newId()},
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
    'kind': kind,
    'font': font,
    'align': align,
    'lineSpacing': lineSpacing,
    'outline': outline,
    'outlineColor': outlineColor,
    'shadow': shadow,
    'rotation': rotation,
    'animIn': animIn,
    'animOut': animOut,
    'animMs': animMs,
    'barW': barW,
    'barH': barH,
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
    kind: j['kind'] ?? 'text',
    font: j['font'] ?? '',
    align: j['align'] ?? 1,
    lineSpacing: (j['lineSpacing'] ?? 0).toDouble(),
    outline: (j['outline'] ?? 0).toDouble(),
    outlineColor: j['outlineColor'] ?? 0xFF000000,
    shadow: j['shadow'] ?? true,
    rotation: (j['rotation'] ?? 0).toDouble(),
    animIn: j['animIn'] ?? 'none',
    animOut: j['animOut'] ?? 'none',
    animMs: j['animMs'] ?? 500,
    barW: (j['barW'] ?? 0.6).toDouble(),
    barH: (j['barH'] ?? 0.02).toDouble(),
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
  int track;
  String? wavePath;
  AudioFx fx;
  bool duck; // baja la música cuando suena el audio del vídeo
  List<Keyframe> volKeys; // volumen animado (opacity = volumen)

  AudioItem({
    String? id,
    required this.path,
    required this.name,
    required this.sourceDurationMs,
    required this.startMs,
    required this.inMs,
    required this.outMs,
    this.volume = 1,
    this.track = 0,
    this.wavePath,
    AudioFx? fx,
    this.duck = false,
    List<Keyframe>? volKeys,
  }) : fx = fx ?? AudioFx(),
       volKeys = volKeys ?? [],
       id = id ?? newId();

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
    track: track,
    wavePath: wavePath,
    fx: fx.copy(),
    duck: duck,
    volKeys: volKeys.map((k) => k.copy()).toList(),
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
    'track': track,
    'wavePath': wavePath,
    'fx': fx.toJson(),
    'duck': duck,
    'volKeys': volKeys.map((k) => k.toJson()).toList(),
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
    track: j['track'] ?? 0,
    wavePath: j['wavePath'],
    fx: j['fx'] == null ? null : AudioFx.fromJson(Map<String, dynamic>.from(j['fx'])),
    duck: j['duck'] ?? false,
    volKeys: [
      for (final k in (j['volKeys'] as List? ?? []))
        Keyframe.fromJson(Map<String, dynamic>.from(k)),
    ],
  );
}

/// Marcador con nombre y color sobre la línea de tiempo.
class Marker {
  final String id;
  int ms;
  String name;
  int color;
  Marker({
    String? id,
    required this.ms,
    this.name = '',
    this.color = 0xFFFFD60A,
  }) : id = id ?? newId();
  Map<String, dynamic> toJson() => {
    'id': id,
    'ms': ms,
    'name': name,
    'color': color,
  };
  factory Marker.fromJson(Map<String, dynamic> j) => Marker(
    id: j['id'],
    ms: j['ms'] ?? 0,
    name: j['name'] ?? '',
    color: j['color'] ?? 0xFFFFD60A,
  );
}

/// Vídeo/foto superpuesto (picture-in-picture) con posición y opacidad.
class OverlayItem {
  final String id;
  String path;
  String name;
  ClipKind kind;
  int sourceDurationMs;
  bool hasAudio;
  int startMs;
  int inMs;
  int outMs;
  double x; // centro 0..1
  double y;
  double scale; // ancho relativo al encuadre 0.05..1.5
  double opacity;
  double volume;
  int track; // pista de capa (0 = más baja)
  String? thumbPath;
  List<Keyframe> keys; // tiempos relativos al inicio de la capa

  OverlayItem({
    String? id,
    required this.path,
    required this.name,
    required this.kind,
    required this.sourceDurationMs,
    required this.hasAudio,
    required this.startMs,
    required this.inMs,
    required this.outMs,
    this.x = 0.75,
    this.y = 0.25,
    this.scale = 0.35,
    this.opacity = 1,
    this.volume = 1,
    this.track = 0,
    this.thumbPath,
    List<Keyframe>? keys,
  }) : keys = keys ?? [],
       id = id ?? newId();

  /// Valor animado en el instante absoluto [absMs] de la línea de tiempo.
  double valueAt(KeyProp p, int absMs) =>
      evalKeyframes(keys, absMs - startMs, p) ??
      switch (p) {
        KeyProp.x => x,
        KeyProp.y => y,
        KeyProp.scale => scale,
        KeyProp.opacity => opacity,
      };

  int get durationMs => (outMs - inMs).clamp(1, 1 << 31);
  int get endMs => startMs + durationMs;

  OverlayItem copy({bool newIdentity = false}) => OverlayItem(
    id: newIdentity ? newId() : id,
    path: path,
    name: name,
    kind: kind,
    sourceDurationMs: sourceDurationMs,
    hasAudio: hasAudio,
    startMs: startMs,
    inMs: inMs,
    outMs: outMs,
    x: x,
    y: y,
    scale: scale,
    opacity: opacity,
    volume: volume,
    track: track,
    thumbPath: thumbPath,
    keys: keys.map((k) => k.copy()).toList(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'path': path,
    'name': name,
    'kind': kind.name,
    'sourceDurationMs': sourceDurationMs,
    'hasAudio': hasAudio,
    'startMs': startMs,
    'inMs': inMs,
    'outMs': outMs,
    'x': x,
    'y': y,
    'scale': scale,
    'opacity': opacity,
    'volume': volume,
    'track': track,
    'thumbPath': thumbPath,
    'keys': keys.map((k) => k.toJson()).toList(),
  };

  factory OverlayItem.fromJson(Map<String, dynamic> j) => OverlayItem(
    id: j['id'],
    path: j['path'],
    name: j['name'] ?? '',
    kind: ClipKind.values.firstWhere(
      (k) => k.name == j['kind'],
      orElse: () => ClipKind.video,
    ),
    sourceDurationMs: j['sourceDurationMs'] ?? 0,
    hasAudio: j['hasAudio'] ?? false,
    startMs: j['startMs'] ?? 0,
    inMs: j['inMs'] ?? 0,
    outMs: j['outMs'] ?? 0,
    x: (j['x'] ?? 0.75).toDouble(),
    y: (j['y'] ?? 0.25).toDouble(),
    scale: (j['scale'] ?? 0.35).toDouble(),
    opacity: (j['opacity'] ?? 1).toDouble(),
    volume: (j['volume'] ?? 1).toDouble(),
    track: j['track'] ?? 0,
    thumbPath: j['thumbPath'],
    keys: [
      for (final k in (j['keys'] as List? ?? []))
        Keyframe.fromJson(Map<String, dynamic>.from(k)),
    ],
  );
}

/// Transiciones disponibles (nombre de FFmpeg `xfade` → etiqueta).
const transitionLabels = <String, String>{
  'none': 'Corte',
  'fade': 'Fundido',
  'fadeblack': 'Fundido a negro',
  'fadewhite': 'Fundido a blanco',
  'dissolve': 'Disolver',
  'wipeleft': 'Cortinilla ←',
  'wiperight': 'Cortinilla →',
  'slideleft': 'Deslizar ←',
  'slideright': 'Deslizar →',
  'slideup': 'Deslizar ↑',
  'slidedown': 'Deslizar ↓',
  'circleopen': 'Círculo abre',
  'circleclose': 'Círculo cierra',
  'radial': 'Radial',
  'zoomin': 'Zoom',
  'pixelize': 'Pixelar',
  'hlslice': 'Glitch',
  'hblur': 'Desenfoque',
  'squeezeh': 'Comprimir',
};

/// Elemento enviado a la papelera (se guarda su JSON para restaurarlo).
class TrashEntry {
  final String type; // clip | text | audio | overlay
  final Map<String, dynamic> data;
  final DateTime deletedAt;
  TrashEntry(this.type, this.data, [DateTime? at])
    : deletedAt = at ?? DateTime.now();
  Map<String, dynamic> toJson() => {
    'type': type,
    'data': data,
    'at': deletedAt.toIso8601String(),
  };
  factory TrashEntry.fromJson(Map<String, dynamic> j) => TrashEntry(
    j['type'],
    Map<String, dynamic>.from(j['data']),
    DateTime.tryParse(j['at'] ?? ''),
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
  int fps; // para el timecode y el paso de fotograma
  bool ripple; // al borrar un clip, cierra el hueco también en las demás pistas
  List<MediaClip> clips;
  List<TextItem> texts;
  List<AudioItem> audios;
  List<OverlayItem> overlays;
  List<Marker> markers;
  List<String> tags;
  String? watermark; // ruta de la imagen de marca de agua
  double wmScale; // ancho relativo
  double wmOpacity;
  int wmCorner; // 0 sup-izq, 1 sup-der, 2 inf-izq, 3 inf-der
  List<TrashEntry> trash;
  Map<String, String> trackNames;
  Set<String> mutedTracks;
  Set<String> lockedTracks;
  Set<String> hiddenTracks;
  DateTime updatedAt;

  Project({
    String? id,
    required this.name,
    this.aspectW = 16,
    this.aspectH = 9,
    this.fps = 30,
    this.ripple = true,
    List<MediaClip>? clips,
    List<TextItem>? texts,
    List<AudioItem>? audios,
    List<OverlayItem>? overlays,
    List<Marker>? markers,
    List<String>? tags,
    this.watermark,
    this.wmScale = 0.15,
    this.wmOpacity = 0.7,
    this.wmCorner = 3,
    List<TrashEntry>? trash,
    Map<String, String>? trackNames,
    Set<String>? mutedTracks,
    Set<String>? lockedTracks,
    Set<String>? hiddenTracks,
    DateTime? updatedAt,
  }) : id = id ?? newId(),
       clips = clips ?? [],
       texts = texts ?? [],
       audios = audios ?? [],
       overlays = overlays ?? [],
       markers = markers ?? [],
       tags = tags ?? [],
       trash = trash ?? [],
       trackNames = trackNames ?? {},
       mutedTracks = mutedTracks ?? {},
       lockedTracks = lockedTracks ?? {},
       hiddenTracks = hiddenTracks ?? {},
       updatedAt = updatedAt ?? DateTime.now();

  double get aspect => aspectW / aspectH;

  // ---- Pistas -----------------------------------------------------------
  // ids: 'text', 'v' (principal), 'o0'.. (capas), 'a0'.. (audio)
  int get audioTrackCount => audios
      .fold<int>(0, (m, a) => a.track + 1 > m ? a.track + 1 : m)
      .clamp(1, 99);
  int get overlayTrackCount => overlays
      .fold<int>(0, (m, a) => a.track + 1 > m ? a.track + 1 : m)
      .clamp(1, 99);

  String trackName(String id) {
    final n = trackNames[id];
    if (n != null && n.isNotEmpty) return n;
    if (id == 'text') return 'Texto';
    if (id == 'v') return 'Vídeo';
    if (id.startsWith('o')) return 'Capa ${int.parse(id.substring(1)) + 1}';
    return 'Audio ${int.parse(id.substring(1)) + 1}';
  }

  bool isMuted(String id) => mutedTracks.contains(id);
  bool isLocked(String id) => lockedTracks.contains(id);
  bool isHidden(String id) => hiddenTracks.contains(id);

  // ---- Línea de tiempo con transiciones ----------------------------------

  /// Solapamiento real (ms) entre el clip [i] y el siguiente.
  int overlapAfter(int i) {
    if (i < 0 || i >= clips.length - 1) return 0;
    final c = clips[i];
    if (c.transition == 'none') return 0;
    final maxOv = (c.durationMs ~/ 2) < (clips[i + 1].durationMs ~/ 2)
        ? c.durationMs ~/ 2
        : clips[i + 1].durationMs ~/ 2;
    return c.transitionMs < maxOv ? c.transitionMs : maxOv;
  }

  int get totalMs {
    if (clips.isEmpty) return 0;
    return clipStart(clips.length - 1) + clips.last.durationMs;
  }

  /// Inicio de cada clip en la línea de tiempo (descontando solapes).
  int clipStart(int index) {
    var t = 0;
    for (var i = 0; i < index; i++) {
      t += clips[i].durationMs - overlapAfter(i);
    }
    return t;
  }

  Map<String, dynamic> toJson() => {
    'version': 2,
    'id': id,
    'name': name,
    'aspectW': aspectW,
    'aspectH': aspectH,
    'fps': fps,
    'ripple': ripple,
    'clips': clips.map((c) => c.toJson()).toList(),
    'texts': texts.map((t) => t.toJson()).toList(),
    'audios': audios.map((a) => a.toJson()).toList(),
    'overlays': overlays.map((o) => o.toJson()).toList(),
    'markers': markers.map((m) => m.toJson()).toList(),
    'tags': tags,
    'watermark': watermark,
    'wmScale': wmScale,
    'wmOpacity': wmOpacity,
    'wmCorner': wmCorner,
    'trash': trash.map((t) => t.toJson()).toList(),
    'trackNames': trackNames,
    'mutedTracks': mutedTracks.toList(),
    'lockedTracks': lockedTracks.toList(),
    'hiddenTracks': hiddenTracks.toList(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  /// Aplica [f] a todas las rutas de medios del proyecto.
  void mapPaths(String Function(String) f) {
    for (final c in clips) {
      c.path = f(c.path);
      c.proxyPath = null;
      if (c.adjust.lut != null) c.adjust.lut = f(c.adjust.lut!);
    }
    for (final a in audios) {
      a.path = f(a.path);
    }
    for (final o in overlays) {
      o.path = f(o.path);
    }
    if (watermark != null) watermark = f(watermark!);
  }

  /// Quita miniaturas, ondas y proxys (se regeneran al abrir el proyecto).
  void thumbnailsReset() {
    for (final c in clips) {
      c.thumbPath = null;
      c.strip = [];
      c.proxyPath = null;
    }
    for (final a in audios) {
      a.wavePath = null;
    }
    for (final o in overlays) {
      o.thumbPath = null;
    }
  }

  /// Rutas de medios que ya no existen en disco.
  List<String> missingMedia() {
    final all = <String>{
      for (final c in clips) c.path,
      for (final a in audios) a.path,
      for (final o in overlays) o.path,
      ?watermark,
    };
    return all.where((x) => !File(x).existsSync()).toList();
  }

  String encode() => jsonEncode(toJson());

  factory Project.fromJson(Map<String, dynamic> j) {
    List<T> list<T>(String k, T Function(Map<String, dynamic>) f) =>
        (j[k] as List? ?? [])
            .map((e) => f(Map<String, dynamic>.from(e)))
            .toList();
    return Project(
      id: j['id'],
      name: j['name'] ?? 'Proyecto',
      aspectW: j['aspectW'] ?? 16,
      aspectH: j['aspectH'] ?? 9,
      fps: j['fps'] ?? 30,
      ripple: j['ripple'] ?? true,
      clips: list('clips', MediaClip.fromJson),
      texts: list('texts', TextItem.fromJson),
      audios: list('audios', AudioItem.fromJson),
      overlays: list('overlays', OverlayItem.fromJson),
      markers: list('markers', Marker.fromJson),
      tags: (j['tags'] as List?)?.cast<String>(),
      watermark: j['watermark'],
      wmScale: (j['wmScale'] ?? 0.15).toDouble(),
      wmOpacity: (j['wmOpacity'] ?? 0.7).toDouble(),
      wmCorner: j['wmCorner'] ?? 3,
      trash: list('trash', TrashEntry.fromJson),
      trackNames: (j['trackNames'] as Map?)?.cast<String, String>(),
      mutedTracks: (j['mutedTracks'] as List?)?.cast<String>().toSet(),
      lockedTracks: (j['lockedTracks'] as List?)?.cast<String>().toSet(),
      hiddenTracks: (j['hiddenTracks'] as List?)?.cast<String>().toSet(),
      updatedAt: DateTime.tryParse(j['updatedAt'] ?? '') ?? DateTime.now(),
    );
  }

  factory Project.decode(String s) =>
      Project.fromJson(Map<String, dynamic>.from(jsonDecode(s)));
}
