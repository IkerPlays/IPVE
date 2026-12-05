import 'dart:math' as math;

import '../../models/audio_fx.dart';
import '../../models/keyframes.dart';
import '../fonts.dart';
import '../../models/project.dart';
import 'export_models.dart';

/// Resultado de construir la orden de FFmpeg.
class FfmpegJob {
  final List<String> args;

  /// Contenido del script de filtros (se pasa con -filter_complex_script).
  final String filterScript;

  /// Archivos auxiliares de texto (ruta -> contenido) para drawtext.
  final Map<String, String> textFiles;
  final int totalMs;
  FfmpegJob(this.args, this.filterScript, this.textFiles, this.totalMs);
}

String _s(num v) => v.toStringAsFixed(3);

/// Escapa una ruta para usarla como valor de opción en un filtro.
String escapeFilterPath(String p) =>
    p.replaceAll('\\', '/').replaceAll(':', r'\:').replaceAll("'", r"\'");

List<double> _atempoChain(double speed) {
  final out = <double>[];
  var s = speed;
  while (s > 2.0) {
    out.add(2.0);
    s /= 2.0;
  }
  while (s < 0.5) {
    out.add(0.5);
    s /= 0.5;
  }
  if ((s - 1.0).abs() > 0.0001) out.add(s);
  return out;
}

String colorFilters(Adjustments a) {
  final f = <String>[];
  final k = a.get('intensity', 1);
  if (a.get('vdenoise') > 0) {
    final d = a.get('vdenoise');
    f.add('hqdn3d=${_s(2 + 6 * d)}:${_s(1.5 + 4 * d)}:${_s(3 + 8 * d)}:${_s(2 + 5 * d)}');
  }
  if (a.auto) f.add('normalize=smoothing=20');
  if (a.get('exposure') != 0) {
    f.add('exposure=exposure=${_s(a.get('exposure') * 2)}:black=0');
  }
  if (a.brightness != 0 || a.contrast != 0 || a.saturation != 0) {
    f.add(
      'eq=brightness=${_s(a.brightness * 0.5)}'
      ':contrast=${_s(1 + a.contrast)}'
      ':saturation=${_s(1 + a.saturation)}',
    );
  }
  // Curva tonal: negros, sombras, luces y blancos.
  final bl = a.get('blacks'), sh = a.get('shadows');
  final hi = a.get('highlights'), wh = a.get('whites');
  if (bl != 0 || sh != 0 || hi != 0 || wh != 0) {
    double c01(double x) => x.clamp(0.0, 1.0).toDouble();
    f.add(
      "curves=all='0/0 0.1/${_s(c01(0.1 + bl * 0.08))} 0.3/${_s(c01(0.3 + sh * 0.15))} "
      "0.7/${_s(c01(0.7 + hi * 0.15))} 0.9/${_s(c01(0.9 + wh * 0.08))} 1/1'",
    );
  }
  // Temperatura y tinte (+ rueda de color lift/gamma/gain).
  double cb(String key, [double extra = 0]) =>
      (a.get(key) + extra).clamp(-1.0, 1.0).toDouble();
  final t = a.get('temp') * 0.25, ti = a.get('tint') * 0.2;
  final wheel = [
    'rs=${_s(cb('lr'))}:gs=${_s(cb('lg'))}:bs=${_s(cb('lb'))}',
    'rm=${_s(cb('gr', t))}:gm=${_s(cb('gg', -ti))}:bm=${_s(cb('gb', -t))}',
    'rh=${_s(cb('hr'))}:gh=${_s(cb('hg'))}:bh=${_s(cb('hb'))}',
  ];
  final hasWheel = a.v.keys.any(
    (x) => const ['lr', 'lg', 'lb', 'gr', 'gg', 'gb', 'hr', 'hg', 'hb', 'temp', 'tint'].contains(x),
  );
  if (hasWheel) f.add('colorbalance=${wheel.join(':')}');
  if (a.lut != null && a.lut!.isNotEmpty) {
    f.add("lut3d=file='${escapeFilterPath(a.lut!)}'");
  }
  switch (a.preset) {
    case FilterPreset.none:
      break;
    case FilterPreset.bw:
      f.add('hue=s=${_s(1 - k)}');
    case FilterPreset.sepia:
      f.add(_sepia(k));
    case FilterPreset.vintage:
      f.add(_sepia(k * 0.8));
      f.add('vignette=PI/${_s(2 + 3 * k)}');
    case FilterPreset.cool:
      f.add('colorbalance=rs=${_s(-0.08 * k)}:gs=0:bs=${_s(0.14 * k)}');
    case FilterPreset.warm:
      f.add('colorbalance=rs=${_s(0.14 * k)}:gs=${_s(0.02 * k)}:bs=${_s(-0.12 * k)}');
    case FilterPreset.cine:
      f.add('colorbalance=rs=${_s(-0.1 * k)}:bs=${_s(0.12 * k)}:rh=${_s(0.14 * k)}:bh=${_s(-0.1 * k)}');
      f.add('eq=contrast=${_s(1 + 0.12 * k)}:saturation=${_s(1 - 0.1 * k)}');
      f.add('vignette=PI/${_s(3 + 2 * k)}');
    case FilterPreset.neon:
      f.add('eq=saturation=${_s(1 + 0.9 * k)}:contrast=${_s(1 + 0.2 * k)}');
      f.add('colorbalance=rm=${_s(0.1 * k)}:bm=${_s(0.18 * k)}:gh=${_s(-0.08 * k)}');
    case FilterPreset.retro:
      f.add('colorbalance=rs=${_s(0.1 * k)}:gm=${_s(0.04 * k)}:bh=${_s(-0.14 * k)}');
      f.add('eq=contrast=${_s(1 - 0.12 * k)}:saturation=${_s(1 - 0.25 * k)}:gamma=${_s(1 + 0.1 * k)}');
      f.add('noise=alls=${(8 * k).round()}:allf=t');
    case FilterPreset.anime:
      f.add('eq=saturation=${_s(1 + 0.5 * k)}:contrast=${_s(1 + 0.15 * k)}');
      f.add('unsharp=5:5:${_s(0.8 * k)}:5:5:0');
    case FilterPreset.tonemap:
      f.add(
        'setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc,'
        'zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,'
        'tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p',
      );
  }
  final vg = a.get('vignette');
  if (vg > 0) f.add('vignette=PI/${_s(2.2 + (1 - vg) * 3.8)}');
  switch (a.lens) {
    case 'fisheye':
      f.add('lenscorrection=k1=-0.45:k2=-0.1');
    case 'glitch':
      f.add('rgbashift=rh=-8:bh=8:gv=3');
      f.add('noise=alls=10:allf=t');
    case 'vhs':
      f.add('chromashift=crh=4:cbh=-4');
      f.add('noise=alls=16:allf=t');
      f.add('eq=saturation=1.2:contrast=0.95');
      f.add('gblur=sigma=0.8');
  }
  final ab = a.get('aberration');
  if (ab > 0) {
    final n = (1 + ab * 8).round();
    f.add('rgbashift=rh=-$n:bh=$n');
  }
  final sp = a.get('sharpen');
  if (sp > 0) f.add('unsharp=5:5:${_s(sp * 1.5)}:5:5:0');
  final gr = a.get('grain');
  if (gr > 0) f.add('noise=alls=${(gr * 40).round()}:allf=t');
  if (a.blur > 0) f.add('gblur=sigma=${_s(a.blur)}');
  return f.join(',');
}

String _sepia(double k) {
  double m(double sep, double id) => id * (1 - k) + sep * k;
  return 'colorchannelmixer='
      '${_s(m(.393, 1))}:${_s(m(.769, 0))}:${_s(m(.189, 0))}:0:'
      '${_s(m(.349, 0))}:${_s(m(.686, 1))}:${_s(m(.168, 0))}:0:'
      '${_s(m(.272, 0))}:${_s(m(.534, 0))}:${_s(m(.131, 1))}';
}

String _hexColor(int argb) {
  final rgb = (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
  final alpha = ((argb >> 24) & 0xFF) / 255.0;
  return '0x$rgb@${_s(alpha)}';
}

/// Construye la orden completa de FFmpeg para exportar [project].
///
/// Es una función pura: no ejecuta nada, de modo que se puede probar.
FfmpegJob buildFfmpegJob({
  required Project project,
  required ExportSettings settings,
  required EncoderChoice encoder,
  required String outputPath,
  required String fontFile,
  required String workDir,
}) {
  if (project.clips.isEmpty) {
    throw ExportFailure('El proyecto no tiene clips.');
  }
  final (w, h) = settings.dimensions(project);
  final fps = settings.fps;
  final total = project.totalMs;

  final args = <String>[
    '-hide_banner',
    '-y',
    '-nostdin',
    '-loglevel',
    'error',
    '-hwaccel',
    'auto',
    if (settings.threads > 0) ...[
      '-filter_threads',
      '${settings.threads}',
      '-filter_complex_threads',
      '${settings.threads}',
    ],
  ];

  // --- Entradas -----------------------------------------------------------
  for (final c in project.clips) {
    if (c.kind == ClipKind.image) {
      args.addAll([
        '-loop',
        '1',
        '-framerate',
        '$fps',
        '-t',
        _s((c.outMs - c.inMs) / 1000),
        '-i',
        c.path,
      ]);
    } else {
      args.addAll(['-i', c.path]);
    }
  }
  final audioBase = project.clips.length;
  final audios = project.audios
      .where(
        (a) =>
            !project.isHidden('a${a.track}') && !project.isMuted('a${a.track}'),
      )
      .toList();
  for (final a in audios) {
    args.addAll(['-i', a.path]);
  }
  final overlays =
      (project.overlays.where((o) => !project.isHidden('o${o.track}')).toList()
        ..sort((a, b) => a.track.compareTo(b.track)));
  final overlayBase = audioBase + audios.length;
  for (final o in overlays) {
    if (o.kind == ClipKind.image) {
      args.addAll([
        '-loop',
        '1',
        '-framerate',
        '$fps',
        '-t',
        _s(o.durationMs / 1000),
        '-i',
        o.path,
      ]);
    } else {
      args.addAll(['-i', o.path]);
    }
  }

  // --- Grafo de filtros --------------------------------------------------
  final g = <String>[];

  for (var i = 0; i < project.clips.length; i++) {
    final c = project.clips[i];
    final isImg = c.kind == ClipKind.image;
    final durS = c.durationMs / 1000;
    final v = <String>[];

    final fx = c.fx;
    var inLabel = '$i:v';
    if (isImg) {
      v.add('setpts=PTS-STARTPTS');
    } else {
      v.add('trim=start=${_s(c.inMs / 1000)}:end=${_s(c.outMs / 1000)}');
      v.add('setpts=PTS-STARTPTS');
      if (fx.reverse) v.add('reverse');
      if (fx.ramp && fx.rampFrom > 0 && fx.rampTo > 0 && fx.rampFrom != fx.rampTo) {
        // Velocidad variable: src(t) = s0·t + a·t²/2  →  t = (√(s0²+2·a·src) − s0)/a
        final l = (c.outMs - c.inMs) / 1000;
        final d = 2 * l / (fx.rampFrom + fx.rampTo);
        final a = (fx.rampTo - fx.rampFrom) / d;
        v.add(
          "setpts='(sqrt(${_s(fx.rampFrom * fx.rampFrom)}+2*${_s(a)}*PTS*TB)-${_s(fx.rampFrom)})/${_s(a)}/TB'",
        );
      } else {
        v.add('setpts=PTS/${_s(c.speed)}');
      }
      if (fx.smooth && c.speed < 1) {
        v.add('minterpolate=fps=$fps:mi_mode=mci:mc_mode=aobmc:vsbmc=1');
      }
    }
    if (fx.stabilize && !isImg) v.add('deshake=rx=16:ry=16:edge=mirror');
    v.add('fps=$fps');
    switch (c.rotation % 360) {
      case 90:
        v.add('transpose=1');
      case 180:
        v.add('hflip,vflip');
      case 270:
        v.add('transpose=2');
    }
    if (c.flipH) v.add('hflip');
    if (c.flipV) v.add('vflip');
    if (fx.angle != 0) {
      final a = '${_s(fx.angle)}*PI/180';
      v.add('rotate=a=$a:ow=rotw($a):oh=roth($a):c=black@0');
    }
    if (fx.pixelate > 0) {
      final b = (2 + fx.pixelate * 30).round();
      v.add('scale=w=max(2\\,trunc(iw/$b)):h=max(2\\,trunc(ih/$b)):flags=bilinear');
      v.add('scale=iw*$b:ih*$b:flags=neighbor');
    }
    if (fx.cropAspect.contains(':')) {
      final ar = fx.cropAspect.split(':');
      final ca = (double.tryParse(ar[0]) ?? 1) / (double.tryParse(ar[1]) ?? 1);
      v.add("crop=w='min(iw,ih*${_s(ca)})':h='min(ih,iw/${_s(ca)})'");
    }
    if (c.fill) {
      v.add('scale=$w:$h:force_original_aspect_ratio=increase:flags=bicubic');
      v.add('crop=$w:$h');
    } else if (fx.bg == 'blur') {
      // Fondo desenfocado: copia ampliada y borrosa detrás del vídeo.
      g.add('[$i:v]${v.join(',')},split[bg$i][fg$i]');
      inLabel = 'fxb$i';
      g.add(
        '[bg$i]scale=$w:$h:force_original_aspect_ratio=increase,crop=$w:$h,'
        'boxblur=luma_radius=${(h / 40).round().clamp(4, 60)}:luma_power=2[bgb$i]',
      );
      g.add('[fg$i]scale=$w:$h:force_original_aspect_ratio=decrease:flags=bicubic[fgs$i]');
      g.add('[bgb$i][fgs$i]overlay=(W-w)/2:(H-h)/2:format=auto[fxb$i]');
      v.clear();
    } else {
      v.add('scale=$w:$h:force_original_aspect_ratio=decrease:flags=bicubic');
      final bc = fx.bg == 'color'
          ? '0x${(fx.bgColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'
          : 'black';
      v.add('pad=$w:$h:(ow-iw)/2:(oh-ih)/2:$bc');
    }
    v.add('setsar=1');
    if (fx.hasZoom) {
      // Ken Burns: zoom y desplazamiento lineales de inicio a fin del clip.
      String lerp(double a, double b) => a == b
          ? _s(a)
          : '(${_s(a)}+(${_s(b - a)})*min(t/${_s(durS)},1))';
      final z = lerp(fx.zoom0, fx.zoom1);
      final px = lerp(fx.px0, fx.px1);
      final py = lerp(fx.py0, fx.py1);
      v.add(
        "scale=w='trunc($w*$z/2)*2':h='trunc($h*$z/2)*2':eval=frame:flags=bilinear",
      );
      v.add("crop=$w:$h:x='(iw-$w)/2*(1+$px)':y='(ih-$h)/2*(1+$py)'");
    }
    if (fx.grid > 1) {
      final n = fx.grid.clamp(2, 4);
      final tw = (w ~/ n) & ~1, th = (h ~/ n) & ~1;
      final outs = [for (var k = 0; k < n * n; k++) 'gs${i}_$k'];
      g.add('[$inLabel]${v.join(',')},split=${n * n}${outs.map((o) => '[$o]').join()}');
      for (var k = 0; k < n * n; k++) {
        g.add('[${outs[k]}]scale=$tw:$th,setsar=1[gt${i}_$k]');
      }
      final layout = [
        for (var k = 0; k < n * n; k++) '${(k % n) * tw}_${(k ~/ n) * th}',
      ].join('|');
      g.add(
        '${[for (var k = 0; k < n * n; k++) '[gt${i}_$k]'].join()}'
        'xstack=inputs=${n * n}:layout=$layout:fill=black[gx$i]',
      );
      inLabel = 'gx$i';
      v.clear();
      v.add('scale=$w:$h:flags=bilinear');
      v.add('setsar=1');
    }
    if (fx.chroma || fx.maskShape != 'none') {
      v.add('format=rgba');
      if (fx.chroma) {
        v.add(
          'colorkey=0x${(fx.chromaColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'
          ':${_s(fx.chromaSim)}:${_s(fx.chromaBlend)}',
        );
      }
      if (fx.maskShape != 'none') {
        final sz = _s(fx.maskSize);
        final ft = _s(fx.maskFeather * 0.5 + 0.004);
        String alpha;
        if (fx.maskShape == 'circle') {
          alpha =
              "alpha(X,Y)*clip(($sz-hypot((X-W/2)/(W/2),(Y-H/2)/(H/2)))/$ft,0,1)";
        } else {
          final rr = '(min(W,H)/2*${_s(fx.maskRound)})';
          final dx = '(abs(X-W/2)-(W/2*$sz-$rr))';
          final dy = '(abs(Y-H/2)-(H/2*$sz-$rr))';
          final fp = '(1+${_s(fx.maskFeather)}*min(W,H)*0.25)';
          alpha =
              "alpha(X,Y)*clip(0.5-(hypot(max($dx,0),max($dy,0))+min(max($dx,$dy),0)-$rr)/$fp,0,1)";
        }
        v.add("geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='$alpha'");
      }
      g.add('[$inLabel]${v.join(',')}[m$i]');
      final bc = fx.bg == 'color'
          ? '0x${(fx.bgColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'
          : 'black';
      g.add('color=c=$bc:s=${w}x$h:r=$fps:d=${_s(durS)}[mbg$i]');
      g.add('[mbg$i][m$i]overlay=shortest=1:format=auto[mf$i]');
      inLabel = 'mf$i';
      v.clear();
    }
    if (fx.border > 0) {
      final bt = (h * fx.border).round().clamp(1, 200);
      v.add(
        'drawbox=x=0:y=0:w=iw:h=ih:t=$bt:color=0x'
        '${(fx.borderColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
      );
    }
    if (fx.opacity < 1) {
      v.add(
        'colorchannelmixer=rr=${_s(fx.opacity)}:gg=${_s(fx.opacity)}:bb=${_s(fx.opacity)}',
      );
    }
    final color = colorFilters(c.adjust);
    if (color.isNotEmpty) v.add(color);
    if (c.fadeInMs > 0) {
      v.add('fade=t=in:st=0:d=${_s(c.fadeInMs / 1000)}');
    }
    if (c.fadeOutMs > 0) {
      v.add(
        'fade=t=out:st=${_s((durS - c.fadeOutMs / 1000).clamp(0, durS))}'
        ':d=${_s(c.fadeOutMs / 1000)}',
      );
    }
    v.add('format=yuv420p');
    v.add('setpts=PTS-STARTPTS');
    g.add('[$inLabel]${v.join(',')}[v$i]');

    // Audio del clip
    if (!isImg && c.hasAudio) {
      final a = <String>[
        'atrim=start=${_s(c.inMs / 1000)}:end=${_s(c.outMs / 1000)}',
        'asetpts=PTS-STARTPTS',
        if (fx.reverse) 'areverse',
        for (final t in _atempoChain(c.speed)) 'atempo=${_s(t)}',
        ...audioFxFilters(c.afx),
        if (project.isMuted('v'))
          'volume=0'
        else if (c.volume != 1)
          'volume=${_s(c.volume)}',
        if (c.fadeInMs > 0) 'afade=t=in:st=0:d=${_s(c.fadeInMs / 1000)}',
        if (c.fadeOutMs > 0)
          'afade=t=out:st=${_s((durS - c.fadeOutMs / 1000).clamp(0, durS))}'
              ':d=${_s(c.fadeOutMs / 1000)}',
        'aresample=48000',
        'aformat=sample_fmts=fltp:channel_layouts=stereo',
        'asetpts=PTS-STARTPTS',
      ];
      g.add('[$i:a]${a.join(',')}[a$i]');
    } else {
      g.add(
        'anullsrc=r=48000:cl=stereo:d=${_s(durS)},'
        'aformat=sample_fmts=fltp:channel_layouts=stereo[a$i]',
      );
    }
  }

  // Unión de clips: corte (concat) o transición (xfade + acrossfade).
  if (project.clips.length == 1) {
    g.add('[v0]null[vcat]');
    g.add('[a0]anull[acat]');
  } else {
    var curV = 'v0';
    var curA = 'a0';
    var lenMs = project.clips.first.durationMs;
    for (var i = 1; i < project.clips.length; i++) {
      final ov = project.overlapAfter(i - 1);
      final last = i == project.clips.length - 1;
      final outV = last ? 'vcat' : 'x$i';
      final outA = last ? 'acat' : 'ax$i';
      if (ov > 0) {
        final t = project.clips[i - 1].transition;
        g.add(
          '[$curV][v$i]xfade=transition=$t:duration=${_s(ov / 1000)}'
          ':offset=${_s((lenMs - ov) / 1000)}[$outV]',
        );
        g.add('[$curA][a$i]acrossfade=d=${_s(ov / 1000)}:c1=tri:c2=tri[$outA]');
        lenMs += project.clips[i].durationMs - ov;
      } else {
        g.add('[$curV][$curA][v$i][a$i]concat=n=2:v=1:a=1[$outV][$outA]');
        lenMs += project.clips[i].durationMs;
      }
      curV = outV;
      curA = outA;
    }
  }

  // Capas superpuestas (picture-in-picture)
  var vLabel = 'vcat';
  final overlayAudio = <String>[];
  for (var k = 0; k < overlays.length; k++) {
    final o = overlays[k];
    final idx = overlayBase + k;
    final ow = (w * o.scale).round().clamp(16, 16384);
    final ovw = ow.isOdd ? ow + 1 : ow;
    final chain = <String>[
      if (o.kind == ClipKind.video)
        'trim=start=${_s(o.inMs / 1000)}:end=${_s(o.outMs / 1000)}',
      'setpts=PTS-STARTPTS+${_s(o.startMs / 1000)}/TB',
      'fps=$fps',
      if (o.keys.length >= 2)
        "scale=w='max(16,trunc($w*(${keyframeExpr(o.keys, o.startMs, KeyProp.scale)})/2)*2)':h=-2:eval=frame"
      else
        'scale=$ovw:-2',
      'format=rgba',
      if (o.keys.length >= 2)
        "geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='alpha(X,Y)*clip(${keyframeExpr(o.keys, o.startMs, KeyProp.opacity, tv: 'T')},0,1)'"
      else if (o.opacity < 1)
        'colorchannelmixer=aa=${_s(o.opacity)}',
    ];
    g.add('[$idx:v]${chain.join(',')}[ov$k]');
    final next = 'vo$k';
    g.add(
      "[$vLabel][ov$k]overlay=x=${o.keys.length >= 2 ? "'$w*(${keyframeExpr(o.keys, o.startMs, KeyProp.x)})-w/2'" : '${_s(w * o.x)}-w/2'}:y=${o.keys.length >= 2 ? "'$h*(${keyframeExpr(o.keys, o.startMs, KeyProp.y)})-h/2'" : '${_s(h * o.y)}-h/2'}"
      ":format=auto:eof_action=pass"
      ":enable='between(t,${_s(o.startMs / 1000)},${_s(o.endMs / 1000)})'[$next]",
    );
    vLabel = next;
    if (o.kind == ClipKind.video &&
        o.hasAudio &&
        o.volume > 0 &&
        !project.isMuted('o${o.track}')) {
      g.add(
        '[$idx:a]atrim=start=${_s(o.inMs / 1000)}:end=${_s(o.outMs / 1000)},'
        'asetpts=PTS-STARTPTS,volume=${_s(o.volume)},aresample=48000,'
        'aformat=sample_fmts=fltp:channel_layouts=stereo,'
        'adelay=${o.startMs}|${o.startMs}[oa$k]',
      );
      overlayAudio.add('oa$k');
    }
  }

  // Textos
  final textFiles = <String, String>{};
  for (var i = 0; i < project.texts.length; i++) {
    final t = project.texts[i];
    if (project.isHidden('text')) continue;
    if (t.kind != 'bar' && t.text.trim().isEmpty && t.kind == 'text') continue;
    final st = t.startMs / 1000, et = t.endMs / 1000;
    final dur = math.max(et - st, 0.05);
    final ad = math.max(t.animMs / 1000, 0.05);
    final fontSize = (h * t.size).round().clamp(8, 2000);
    final next = 'vt$i';
    final enable = "between(t,${_s(st)},${_s(et)})";

    if (t.kind == 'bar') {
      final bw = _s(t.barW), bh = _s(t.barH);
      final bx = '(iw*${_s(t.x - t.barW / 2)})', by = '(ih*${_s(t.y - t.barH / 2)})';
      g.add(
        '[$vLabel]drawbox=x=$bx:y=$by:w=iw*$bw:h=ih*$bh:color=white@0.25:t=fill:enable=\'$enable\','
        "drawbox=x=$bx:y=$by:w='iw*$bw*clip((t-${_s(st)})/${_s(dur)}\\,0\\,1)':h=ih*$bh"
        ":color=0x${(t.color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}:t=fill:enable='$enable'"
        '[$next]',
      );
      vLabel = next;
      continue;
    }

    final tf = '$workDir/text_$i.txt';
    if (t.kind == 'counter') {
      textFiles[tf] =
          '%{eif:floor((t-${_s(st)})/60):d:2}:%{eif:mod(floor(t-${_s(st)}),60):d:2}';
    } else {
      textFiles[tf] = t.text;
    }
    final font = resolveFontFile(t.font) ?? fontFile;
    final canvas = t.rotation != 0 || t.animIn == 'type';
    final tx = canvas ? 0.5 : t.x, ty = canvas ? 0.5 : t.y;

    // Alfa y desplazamiento de las animaciones de entrada/salida.
    String? alpha;
    final parts = <String>[];
    if (t.animIn == 'fade') parts.add('clip((t-${_s(st)})/${_s(ad)}\\,0\\,1)');
    if (t.animOut == 'fade') parts.add('clip((${_s(et)}-t)/${_s(ad)}\\,0\\,1)');
    if (parts.isNotEmpty) alpha = parts.join('*');
    var yExpr = '(h*${_s(ty)}-text_h/2)';
    if (t.animIn == 'slide') {
      yExpr += '+(1-clip((t-${_s(st)})/${_s(ad)}\\,0\\,1))*${_s(fontSize * 1.2)}';
    }
    if (t.animOut == 'slide') {
      yExpr += '+(1-clip((${_s(et)}-t)/${_s(ad)}\\,0\\,1))*${_s(fontSize * 1.2)}';
    }
    if (t.animIn == 'scroll') {
      yExpr = '(h-(h+text_h)*clip((t-${_s(st)})/${_s(dur)}\\,0\\,1))';
    }
    final xExpr = switch (t.align) {
      0 => '(w*${_s(tx)}-text_w/2)',
      2 => '(w*${_s(tx)}-text_w/2)',
      _ => '(w*${_s(tx)}-text_w/2)',
    };
    final box = t.box
        ? ':box=1:boxcolor=black@0.55:boxborderw=${(fontSize * 0.25).round()}'
        : '';
    final opts = StringBuffer()
      ..write("drawtext=fontfile='${escapeFilterPath(font)}'")
      ..write(":textfile='${escapeFilterPath(tf)}'")
      ..write(t.kind == 'counter' ? ':expansion=normal' : ':expansion=none')
      ..write(':fontsize=$fontSize:fontcolor=${_hexColor(t.color)}')
      ..write(":x='$xExpr':y='$yExpr'")
      ..write(':text_align=${const ['L', 'C', 'R'][t.align.clamp(0, 2)]}')
      ..write(t.lineSpacing != 0 ? ':line_spacing=${(fontSize * t.lineSpacing).round()}' : '')
      ..write(t.outline > 0
          ? ':borderw=${(fontSize * t.outline).round().clamp(1, 100)}:bordercolor=${_hexColor(t.outlineColor)}'
          : '')
      ..write(t.shadow && !t.box
          ? ':shadowx=${(fontSize * 0.04).round().clamp(1, 30)}:shadowy=${(fontSize * 0.04).round().clamp(1, 30)}:shadowcolor=black@0.6'
          : '')
      ..write(box)
      ..write(alpha != null ? ":alpha='$alpha'" : '');
    if (!canvas) {
      g.add("[$vLabel]$opts:enable='$enable'[$next]");
    } else {
      // Texto en un lienzo transparente: permite rotarlo y revelarlo.
      final chain = <String>[
        'color=c=black@0:s=${w}x$h:r=$fps:d=${_s(dur)}',
        'format=rgba',
        '$opts',
        'setpts=PTS-STARTPTS+${_s(st)}/TB',
      ];
      if (t.animIn == 'type') {
        final lines = t.text.split('\n');
        final maxLen = lines.fold<int>(1, (m, l) => math.max(m, l.length));
        final tw = fontSize * 0.55 * maxLen;
        chain.add(
          "geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='alpha(X,Y)*lt(X,${_s(w / 2 - tw / 2)}"
          "+${_s(tw)}*clip((T-${_s(st)})/${_s(ad * 2)}\\,0\\,1))'",
        );
      }
      if (t.rotation != 0) {
        chain.add('rotate=a=${_s(t.rotation)}*PI/180:c=none:ow=iw:oh=ih');
      }
      g.add('${chain.join(',')}[tc$i]');
      g.add(
        "[$vLabel][tc$i]overlay=x=${_s(w * (t.x - 0.5))}:y=${_s(h * (t.y - 0.5))}"
        ":eof_action=pass:format=auto:enable='$enable'[$next]",
      );
    }
    vLabel = next;
  }
  // Marca de agua del proyecto
  final wm = project.watermark;
  if (settings.watermark && wm != null && wm.isNotEmpty) {
    final wmIdx = overlayBase + overlays.length;
    args.addAll(['-i', wm]);
    final ww = ((w * project.wmScale).round().clamp(16, 8192) ~/ 2) * 2;
    final mx = (w * 0.02).round();
    final pos = switch (project.wmCorner) {
      0 => 'x=$mx:y=$mx',
      1 => 'x=W-w-$mx:y=$mx',
      2 => 'x=$mx:y=H-h-$mx',
      _ => 'x=W-w-$mx:y=H-h-$mx',
    };
    g.add(
      '[$wmIdx:v]scale=$ww:-2,format=rgba,'
      'colorchannelmixer=aa=${_s(project.wmOpacity)}[wm]',
    );
    g.add('[$vLabel][wm]overlay=$pos:format=auto[vwm]');
    vLabel = 'vwm';
  }
  g.add('[$vLabel]null[vout]');

  // Audio extra (música + audio de capas)
  var aLabel = 'acat';
  final mixIn = <String>[...overlayAudio];
  final duckIdx = [
    for (var k = 0; k < audios.length; k++)
      if (audios[k].duck) k,
  ];
  for (var k = 0; k < audios.length; k++) {
    final a = audios[k];
    final idx = audioBase + k;
    final vk = volumeKeysFilter(a.volKeys);
    g.add(
      '[$idx:a]atrim=start=${_s(a.inMs / 1000)}:end=${_s(a.outMs / 1000)},'
      'asetpts=PTS-STARTPTS,'
      '${a.fx.speed != 1 ? _atempoChain(a.fx.speed).map((t) => 'atempo=${_s(t)},').join() : ''}'
      '${audioFxFilters(a.fx).map((e) => '$e,').join()}'
      '${vk != null ? '$vk,' : ''}'
      'volume=${_s(a.volume)},aresample=48000,'
      'aformat=sample_fmts=fltp:channel_layouts=stereo,'
      'adelay=${a.startMs}|${a.startMs}[m$k]',
    );
    mixIn.add('m$k');
  }
  var acatLabel = 'acat';
  if (duckIdx.isNotEmpty) {
    // Ducking: el audio del vídeo baja la música mediante sidechain.
    g.add(
      '[acat]asplit=${duckIdx.length + 1}[acatmix]'
      '${[for (var d = 0; d < duckIdx.length; d++) '[sc$d]'].join()}',
    );
    acatLabel = 'acatmix';
    for (var d = 0; d < duckIdx.length; d++) {
      final k = duckIdx[d];
      g.add(
        '[m$k][sc$d]sidechaincompress=threshold=0.04:ratio=10:attack=15:release=400[md$k]',
      );
      mixIn[mixIn.indexOf('m$k')] = 'md$k';
    }
  }
  if (mixIn.isNotEmpty) {
    g.add(
      '[$acatLabel]${mixIn.map((e) => '[$e]').join()}amix=inputs=${mixIn.length + 1}'
      ':normalize=0:duration=longest:dropout_transition=0[aout]',
    );
    aLabel = 'aout';
  }
  if (aLabel == 'acat') {
    g.add('[acat]anull[aout]');
  }

  final c = settings.container;
  final rs = (settings.rangeStartMs ?? 0).clamp(0, total);
  final rlen = settings.rangeMs(total);
  String? videoMap = '[vout]';
  if (settings.isGif) {
    final gw = math.min(w, 720) ~/ 2 * 2;
    g.add(
      '[vout]fps=${math.min(fps, 20)},scale=$gw:-2:flags=lanczos,split[ga][gb];'
      '[ga]palettegen=stats_mode=diff[gp];[gb][gp]paletteuse=dither=bayer:bayer_scale=4[gif]',
    );
    g.add('[aout]anullsink');
    videoMap = '[gif]';
  } else if (settings.audioOnly) {
    g.add('[vout]nullsink');
    videoMap = null;
  }
  final script = g.join(';\n');

  args.addAll([
    settings.slashFilterFile ? '-/filter_complex' : '-filter_complex_script',
    '$workDir/graph.txt',
    if (videoMap != null) ...['-map', videoMap],
    if (!settings.isGif) ...['-map', '[aout]'] else '-an',
    if (rs > 0) ...['-ss', _s(rs / 1000)],
    '-t',
    _s(rlen / 1000),
  ]);
  if (settings.isGif) {
    args.addAll(['-loop', '0']);
  } else if (settings.audioOnly) {
    switch (c) {
      case 'mp3':
        args.addAll(['-c:a', 'libmp3lame', '-b:a', '320k']);
      case 'wav':
        args.addAll(['-c:a', 'pcm_s16le']);
      default:
        args.addAll(['-c:a', 'aac', '-b:a', '256k']);
    }
    args.addAll(['-ar', '48000']);
  } else {
    if (c == 'webm') {
      final br = settings.bitrate(w, h, VideoCodec.h264, durationMs: rlen);
      args.addAll([
        '-c:v', 'libvpx-vp9', '-b:v', '$br', '-deadline', 'realtime',
        '-cpu-used', '6', '-row-mt', '1', '-pix_fmt', 'yuv420p',
        '-c:a', 'libopus', '-b:a', '160k', '-ar', '48000',
      ]);
    } else {
      args.addAll([
        ..._videoEncoderArgs(settings, encoder, w, h, rlen),
        '-pix_fmt', 'yuv420p',
        '-g', '${fps * 2}',
        '-c:a', 'aac', '-b:a', '256k', '-ar', '48000',
        if (c == 'mp4' || c == 'mov') ...['-movflags', '+faststart'],
      ]);
    }
  }
  args.addAll(['-progress', 'pipe:1', '-nostats', outputPath]);

  return FfmpegJob(args, script, textFiles, rlen);
}

List<String> _videoEncoderArgs(
  ExportSettings s,
  EncoderChoice enc,
  int w,
  int h,
  int durationMs,
) {
  final br = s.bitrate(w, h, enc.codec, durationMs: durationMs);
  final maxr = (br * 1.5).round();
  final tag = enc.codec == VideoCodec.hevc ? ['-tag:v', 'hvc1'] : <String>[];
  switch (enc.family) {
    case 'nvenc':
      return [
        '-c:v',
        enc.name,
        '-preset',
        'p5',
        '-rc',
        'vbr',
        '-b:v',
        '$br',
        '-maxrate',
        '$maxr',
        '-bufsize',
        '${br * 2}',
        '-spatial-aq',
        '1',
        ...tag,
      ];
    case 'qsv':
      return [
        '-c:v',
        enc.name,
        '-preset',
        'medium',
        '-b:v',
        '$br',
        '-maxrate',
        '$maxr',
        ...tag,
      ];
    case 'amf':
      return [
        '-c:v',
        enc.name,
        '-quality',
        'quality',
        '-rc',
        'vbr_peak',
        '-b:v',
        '$br',
        '-maxrate',
        '$maxr',
        ...tag,
      ];
    default:
      final crf = switch (s.quality) {
        Quality.low => enc.codec == VideoCodec.hevc ? 30 : 25,
        Quality.medium => enc.codec == VideoCodec.hevc ? 27 : 22,
        Quality.high => enc.codec == VideoCodec.hevc ? 24 : 19,
        Quality.max => enc.codec == VideoCodec.hevc ? 20 : 16,
      };
      if (enc.codec == VideoCodec.av1) {
        return [
          '-c:v', enc.name, '-preset', '8', '-crf', '${crf + 8}',
          '-svtav1-params', 'tune=0',
        ];
      }
      if (s.bitrateKbps > 0 || s.targetMb > 0) {
        // Tamaño/bitrate pedido: se respeta con una sola pasada limitada.
        return [
          '-c:v', enc.name, '-preset', 'medium', '-b:v', '$br',
          '-maxrate', '$maxr', '-bufsize', '${br * 2}', '-threads', '0',
          ...tag,
        ];
      }
      return [
        '-c:v',
        enc.name,
        '-preset',
        'medium',
        '-crf',
        '$crf',
        '-threads',
        '0',
        ...tag,
        if (enc.codec == VideoCodec.hevc) ...[
          '-x265-params',
          'log-level=error',
        ],
      ];
  }
}
