import 'dart:math' as math;

/// Curvas de interpolación entre dos fotogramas clave.
const curveLabels = <String, String>{
  'linear': 'Lineal',
  'easeIn': 'Acelerar',
  'easeOut': 'Frenar',
  'easeInOut': 'Suave',
  'hold': 'Mantener',
};

double applyCurve(String curve, double u) {
  u = u.clamp(0.0, 1.0).toDouble();
  switch (curve) {
    case 'easeIn':
      return u * u;
    case 'easeOut':
      return 1 - (1 - u) * (1 - u);
    case 'easeInOut':
      return u < 0.5 ? 2 * u * u : 1 - math.pow(-2 * u + 2, 2) / 2;
    case 'hold':
      return 0;
    default:
      return u;
  }
}

/// Fotograma clave de un elemento (tiempos relativos a su inicio).
class Keyframe {
  int ms;
  double x;
  double y;
  double scale;
  double opacity;
  String curve; // curva del tramo que empieza en este fotograma

  Keyframe({
    required this.ms,
    this.x = 0.5,
    this.y = 0.5,
    this.scale = 1,
    this.opacity = 1,
    this.curve = 'easeInOut',
  });

  Keyframe copy() => Keyframe(
    ms: ms,
    x: x,
    y: y,
    scale: scale,
    opacity: opacity,
    curve: curve,
  );

  Map<String, dynamic> toJson() => {
    'ms': ms,
    'x': x,
    'y': y,
    'scale': scale,
    'opacity': opacity,
    'curve': curve,
  };

  factory Keyframe.fromJson(Map<String, dynamic> j) => Keyframe(
    ms: j['ms'] ?? 0,
    x: (j['x'] ?? 0.5).toDouble(),
    y: (j['y'] ?? 0.5).toDouble(),
    scale: (j['scale'] ?? 1).toDouble(),
    opacity: (j['opacity'] ?? 1).toDouble(),
    curve: j['curve'] ?? 'easeInOut',
  );
}

enum KeyProp { x, y, scale, opacity }

double _get(Keyframe k, KeyProp p) => switch (p) {
  KeyProp.x => k.x,
  KeyProp.y => k.y,
  KeyProp.scale => k.scale,
  KeyProp.opacity => k.opacity,
};

/// Valor de [prop] en el instante relativo [relMs]; null si no hay fotogramas.
double? evalKeyframes(List<Keyframe> keys, int relMs, KeyProp prop) {
  if (keys.isEmpty) return null;
  final ks = [...keys]..sort((a, b) => a.ms.compareTo(b.ms));
  if (relMs <= ks.first.ms) return _get(ks.first, prop);
  if (relMs >= ks.last.ms) return _get(ks.last, prop);
  for (var i = 0; i < ks.length - 1; i++) {
    final a = ks[i], b = ks[i + 1];
    if (relMs < b.ms) {
      final u = (relMs - a.ms) / (b.ms - a.ms);
      final e = applyCurve(a.curve, u);
      return _get(a, prop) + (_get(b, prop) - _get(a, prop)) * e;
    }
  }
  return _get(ks.last, prop);
}

String _n(double v) => v.toStringAsFixed(4);

String _easeExpr(String curve, String u) {
  switch (curve) {
    case 'easeIn':
      return 'pow($u,2)';
    case 'easeOut':
      return '(1-pow(1-$u,2))';
    case 'easeInOut':
      return 'if(lt($u,0.5),2*pow($u,2),1-pow(-2*$u+2,2)/2)';
    case 'hold':
      return '0';
    default:
      return u;
  }
}

/// Expresión de FFmpeg (variable `t` en segundos absolutos) equivalente a
/// [evalKeyframes]. [startMs] es el inicio del elemento en la línea de tiempo.
String keyframeExpr(
  List<Keyframe> keys,
  int startMs,
  KeyProp prop, {
  String tv = 't',
}) {
  final ks = [...keys]..sort((a, b) => a.ms.compareTo(b.ms));
  if (ks.length == 1) return _n(_get(ks.first, prop));
  double ts(Keyframe k) => (startMs + k.ms) / 1000;
  // Se construye de dentro hacia fuera.
  var expr = _n(_get(ks.last, prop));
  for (var i = ks.length - 2; i >= 0; i--) {
    final a = ks[i], b = ks[i + 1];
    final dt = math.max(ts(b) - ts(a), 0.001);
    final u = '(($tv-${_n(ts(a))})/${_n(dt)})';
    final va = _get(a, prop), vb = _get(b, prop);
    final seg = '(${_n(va)}+(${_n(vb - va)})*${_easeExpr(a.curve, u)})';
    expr = 'if(lt($tv,${_n(ts(b))}),$seg,$expr)';
  }
  return 'if(lt($tv,${_n(ts(ks.first))}),${_n(_get(ks.first, prop))},$expr)';
}
