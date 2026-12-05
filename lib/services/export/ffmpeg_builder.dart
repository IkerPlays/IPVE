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
  if (a.brightness != 0 || a.contrast != 0 || a.saturation != 0) {
    f.add('eq=brightness=${_s(a.brightness * 0.5)}'
        ':contrast=${_s(1 + a.contrast)}'
        ':saturation=${_s(1 + a.saturation)}');
  }
  switch (a.preset) {
    case FilterPreset.none:
      break;
    case FilterPreset.bw:
      f.add('hue=s=0');
    case FilterPreset.sepia:
      f.add('colorchannelmixer=.393:.769:.189:0:.349:.686:.168:0:.272:.534:.131');
    case FilterPreset.vintage:
      f.add('colorchannelmixer=.393:.769:.189:0:.349:.686:.168:0:.272:.534:.131');
      f.add('vignette=PI/5');
    case FilterPreset.cool:
      f.add('colorbalance=rs=-0.08:gs=0:bs=0.14');
    case FilterPreset.warm:
      f.add('colorbalance=rs=0.14:gs=0.02:bs=-0.12');
  }
  if (a.blur > 0) f.add('gblur=sigma=${_s(a.blur)}');
  return f.join(',');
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
  for (final a in project.audios) {
    args.addAll(['-i', a.path]);
  }

  // --- Grafo de filtros --------------------------------------------------
  final g = <String>[];
  final concatIn = StringBuffer();

  for (var i = 0; i < project.clips.length; i++) {
    final c = project.clips[i];
    final isImg = c.kind == ClipKind.image;
    final durS = c.durationMs / 1000;
    final v = <String>[];

    if (isImg) {
      v.add('setpts=PTS-STARTPTS');
    } else {
      v.add('trim=start=${_s(c.inMs / 1000)}:end=${_s(c.outMs / 1000)}');
      v.add('setpts=(PTS-STARTPTS)/${_s(c.speed)}');
    }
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
    if (c.fill) {
      v.add('scale=$w:$h:force_original_aspect_ratio=increase:flags=bicubic');
      v.add('crop=$w:$h');
    } else {
      v.add('scale=$w:$h:force_original_aspect_ratio=decrease:flags=bicubic');
      v.add('pad=$w:$h:(ow-iw)/2:(oh-ih)/2:black');
    }
    v.add('setsar=1');
    final color = colorFilters(c.adjust);
    if (color.isNotEmpty) v.add(color);
    if (c.fadeInMs > 0) {
      v.add('fade=t=in:st=0:d=${_s(c.fadeInMs / 1000)}');
    }
    if (c.fadeOutMs > 0) {
      v.add('fade=t=out:st=${_s((durS - c.fadeOutMs / 1000).clamp(0, durS))}'
          ':d=${_s(c.fadeOutMs / 1000)}');
    }
    v.add('format=yuv420p');
    v.add('setpts=PTS-STARTPTS');
    g.add('[$i:v]${v.join(',')}[v$i]');

    // Audio del clip
    if (!isImg && c.hasAudio) {
      final a = <String>[
        'atrim=start=${_s(c.inMs / 1000)}:end=${_s(c.outMs / 1000)}',
        'asetpts=PTS-STARTPTS',
        for (final t in _atempoChain(c.speed)) 'atempo=${_s(t)}',
        if (c.volume != 1) 'volume=${_s(c.volume)}',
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
      g.add('anullsrc=r=48000:cl=stereo:d=${_s(durS)},'
          'aformat=sample_fmts=fltp:channel_layouts=stereo[a$i]');
    }
    concatIn.write('[v$i][a$i]');
  }

  g.add('${concatIn}concat=n=${project.clips.length}:v=1:a=1[vcat][acat]');

  // Textos
  var vLabel = 'vcat';
  final textFiles = <String, String>{};
  for (var i = 0; i < project.texts.length; i++) {
    final t = project.texts[i];
    if (t.text.trim().isEmpty) continue;
    final tf = '$workDir/text_$i.txt';
    textFiles[tf] = t.text;
    final fontSize = (h * t.size).round().clamp(8, 2000);
    final next = 'vt$i';
    final box = t.box
        ? ':box=1:boxcolor=black@0.55:boxborderw=${(fontSize * 0.25).round()}'
        : '';
    g.add("[$vLabel]drawtext=fontfile='${escapeFilterPath(fontFile)}'"
        ":textfile='${escapeFilterPath(tf)}':expansion=none"
        ':fontsize=$fontSize:fontcolor=${_hexColor(t.color)}'
        ':x=(w*${_s(t.x)}-text_w/2):y=(h*${_s(t.y)}-text_h/2)'
        "$box:enable='between(t,${_s(t.startMs / 1000)},${_s(t.endMs / 1000)})'"
        '[$next]');
    vLabel = next;
  }
  g.add('[$vLabel]null[vout]');

  // Audio extra
  var aLabel = 'acat';
  if (project.audios.isNotEmpty) {
    final mix = StringBuffer('[acat]');
    for (var k = 0; k < project.audios.length; k++) {
      final a = project.audios[k];
      final idx = audioBase + k;
      g.add('[$idx:a]atrim=start=${_s(a.inMs / 1000)}:end=${_s(a.outMs / 1000)},'
          'asetpts=PTS-STARTPTS,volume=${_s(a.volume)},aresample=48000,'
          'aformat=sample_fmts=fltp:channel_layouts=stereo,'
          'adelay=${a.startMs}|${a.startMs}[m$k]');
      mix.write('[m$k]');
    }
    g.add('${mix}amix=inputs=${project.audios.length + 1}:normalize=0'
        ':duration=longest:dropout_transition=0[aout]');
    aLabel = 'aout';
  }
  if (aLabel == 'acat') {
    g.add('[acat]anull[aout]');
  }

  final script = g.join(';\n');

  args.addAll([
    '-filter_complex_script',
    '$workDir/graph.txt',
    '-map',
    '[vout]',
    '-map',
    '[aout]',
    '-t',
    _s(total / 1000),
    ..._videoEncoderArgs(settings, encoder, w, h),
    '-pix_fmt',
    'yuv420p',
    '-g',
    '${fps * 2}',
    '-c:a',
    'aac',
    '-b:a',
    '256k',
    '-ar',
    '48000',
    '-movflags',
    '+faststart',
    '-progress',
    'pipe:1',
    '-nostats',
    outputPath,
  ]);

  return FfmpegJob(args, script, textFiles, total);
}

List<String> _videoEncoderArgs(
    ExportSettings s, EncoderChoice enc, int w, int h) {
  final br = s.bitrate(w, h, enc.codec);
  final maxr = (br * 1.5).round();
  final tag = enc.codec == VideoCodec.hevc ? ['-tag:v', 'hvc1'] : <String>[];
  switch (enc.family) {
    case 'nvenc':
      return [
        '-c:v', enc.name,
        '-preset', 'p5',
        '-rc', 'vbr',
        '-b:v', '$br',
        '-maxrate', '$maxr',
        '-bufsize', '${br * 2}',
        '-spatial-aq', '1',
        ...tag,
      ];
    case 'qsv':
      return [
        '-c:v', enc.name,
        '-preset', 'medium',
        '-b:v', '$br',
        '-maxrate', '$maxr',
        ...tag,
      ];
    case 'amf':
      return [
        '-c:v', enc.name,
        '-quality', 'quality',
        '-rc', 'vbr_peak',
        '-b:v', '$br',
        '-maxrate', '$maxr',
        ...tag,
      ];
    default:
      final crf = switch (s.quality) {
        Quality.low => enc.codec == VideoCodec.hevc ? 30 : 25,
        Quality.medium => enc.codec == VideoCodec.hevc ? 27 : 22,
        Quality.high => enc.codec == VideoCodec.hevc ? 24 : 19,
        Quality.max => enc.codec == VideoCodec.hevc ? 20 : 16,
      };
      return [
        '-c:v', enc.name,
        '-preset', 'medium',
        '-crf', '$crf',
        '-threads', '0',
        ...tag,
        if (enc.codec == VideoCodec.hevc) ...['-x265-params', 'log-level=error'],
      ];
  }
}
