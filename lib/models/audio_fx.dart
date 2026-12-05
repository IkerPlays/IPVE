import 'dart:math' as math;

import 'keyframes.dart';

/// Efectos de audio (ecualizador, ruido, compresor, voz, reverberación...).
class AudioFx {
  double bass, mid, treble; // dB -12..12
  double denoise; // 0..1
  bool compress;
  bool normalize; // LUFS -16
  double pitch; // semitonos -12..12
  String voice; // none | robot | telephone | radio | echo
  double reverb; // 0..1
  double pan; // -1..1
  bool mono;
  double speed; // velocidad independiente del vídeo (solo audio extra)

  AudioFx({
    this.bass = 0,
    this.mid = 0,
    this.treble = 0,
    this.denoise = 0,
    this.compress = false,
    this.normalize = false,
    this.pitch = 0,
    this.voice = 'none',
    this.reverb = 0,
    this.pan = 0,
    this.mono = false,
    this.speed = 1,
  });

  bool get isNeutral =>
      bass == 0 &&
      mid == 0 &&
      treble == 0 &&
      denoise == 0 &&
      !compress &&
      !normalize &&
      pitch == 0 &&
      voice == 'none' &&
      reverb == 0 &&
      pan == 0 &&
      !mono &&
      speed == 1;

  AudioFx copy() => AudioFx.fromJson(toJson());

  Map<String, dynamic> toJson() => {
    'bass': bass,
    'mid': mid,
    'treble': treble,
    'denoise': denoise,
    'compress': compress,
    'normalize': normalize,
    'pitch': pitch,
    'voice': voice,
    'reverb': reverb,
    'pan': pan,
    'mono': mono,
    'speed': speed,
  };

  factory AudioFx.fromJson(Map<String, dynamic> j) {
    double d(String k, double def) => (j[k] ?? def).toDouble();
    return AudioFx(
      bass: d('bass', 0),
      mid: d('mid', 0),
      treble: d('treble', 0),
      denoise: d('denoise', 0),
      compress: j['compress'] ?? false,
      normalize: j['normalize'] ?? false,
      pitch: d('pitch', 0),
      voice: j['voice'] ?? 'none',
      reverb: d('reverb', 0),
      pan: d('pan', 0),
      mono: j['mono'] ?? false,
      speed: d('speed', 1),
    );
  }
}

String _n(num v) => v.toStringAsFixed(4);

/// Cadena de filtros de FFmpeg para [fx] (vacía si no hay efectos).
List<String> audioFxFilters(AudioFx fx) {
  final f = <String>[];
  if (fx.denoise > 0) f.add('afftdn=nr=${_n(6 + 24 * fx.denoise)}:nf=-35');
  if (fx.bass != 0) f.add('bass=g=${_n(fx.bass)}');
  if (fx.mid != 0) f.add('equalizer=f=1000:t=q:w=1:g=${_n(fx.mid)}');
  if (fx.treble != 0) f.add('treble=g=${_n(fx.treble)}');
  if (fx.compress) {
    f.add('acompressor=threshold=0.125:ratio=3:attack=20:release=250');
    f.add('alimiter=limit=0.95');
  }
  var semis = fx.pitch;
  switch (fx.voice) {
    case 'deep':
      semis -= 5;
    case 'high':
      semis += 6;
    case 'robot':
      f.add(
        "afftfilt=real='hypot(re,im)*cos(0)':imag='hypot(re,im)*sin(0)'"
        ':win_size=512:overlap=0.75',
      );
    case 'telephone':
      f.add('highpass=f=400');
      f.add('lowpass=f=3400');
      f.add('acompressor=threshold=0.1:ratio=4');
    case 'radio':
      f.add('highpass=f=250');
      f.add('lowpass=f=4500');
      f.add('treble=g=4');
    case 'echo':
      f.add('aecho=0.8:0.9:500|1000:0.35|0.25');
  }
  if (semis != 0) {
    final r = math.pow(2, semis / 12).toDouble();
    f.add('asetrate=48000*${_n(r)}');
    f.add('aresample=48000');
    f.add('atempo=${_n(1 / r)}');
  }
  if (fx.reverb > 0) {
    final k = fx.reverb;
    f.add('aecho=0.8:0.85:40|70|110:${_n(0.45 * k)}|${_n(0.35 * k)}|${_n(0.25 * k)}');
  }
  if (fx.mono) {
    f.add('pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0+0.5*c1');
  } else if (fx.pan != 0) {
    final l = (1 - fx.pan).clamp(0.0, 1.0), r = (1 + fx.pan).clamp(0.0, 1.0);
    f.add('pan=stereo|c0=${_n(l)}*c0|c1=${_n(r)}*c1');
  }
  if (fx.normalize) f.add('loudnorm=I=-16:TP=-1.5:LRA=11');
  return f;
}

/// Volumen animado: cadena con `volume` evaluado por fotograma (t relativo).
String? volumeKeysFilter(List<Keyframe> keys) {
  if (keys.length < 2) return null;
  final e = keyframeExpr(keys, 0, KeyProp.opacity)
      .replaceAll(',', r'\,');
  return "volume='$e':eval=frame";
}
