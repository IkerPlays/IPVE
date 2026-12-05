import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/project.dart';
import '../services/app_settings.dart';
import '../services/export/export_models.dart';
import '../services/export/exporter.dart';
import '../services/media_tools.dart';
import '../services/project_store.dart';

enum SelectionType { none, clip, text, audio, overlay }

class Selection {
  final SelectionType type;
  final String? id;
  const Selection(this.type, this.id);
  static const none = Selection(SelectionType.none, null);
}

class _Snap {
  final String json;
  final String label;
  _Snap(this.json, this.label);
}

/// Estado del editor: proyecto, selección, cabezal e historial.
class EditorState extends ChangeNotifier {
  EditorState(this.project) {
    _history.add(_Snap(project.encode(), 'Proyecto abierto'));
    _historyIndex = 0;
  }

  Project project;
  Selection selection = Selection.none;

  /// Selección múltiple de clips de la pista principal.
  bool multiMode = false;
  final Set<String> multi = {};

  /// El cabezal se notifica aparte para no reconstruir todo el editor a 60 Hz.
  final ValueNotifier<int> playhead = ValueNotifier<int>(0);
  int get playheadMs => playhead.value;
  set playheadMs(int v) => playhead.value = v;

  double pxPerSecond = 80;
  bool busy = false;
  bool snapEnabled = true;

  /// Ajustes copiados (copiar/pegar ajustes entre clips).
  Map<String, dynamic>? adjustClipboard;

  final List<_Snap> _history = [];
  int _historyIndex = 0;
  Timer? _saveTimer;

  bool get canUndo => _historyIndex > 0;
  bool get canRedo => _historyIndex < _history.length - 1;
  int get totalMs => project.totalMs;
  int get historyIndex => _historyIndex;
  List<String> get historyLabels => _history.map((e) => e.label).toList();

  MediaClip? get selectedClip => selection.type == SelectionType.clip
      ? project.clips.where((c) => c.id == selection.id).firstOrNull
      : null;
  TextItem? get selectedText => selection.type == SelectionType.text
      ? project.texts.where((c) => c.id == selection.id).firstOrNull
      : null;
  AudioItem? get selectedAudio => selection.type == SelectionType.audio
      ? project.audios.where((c) => c.id == selection.id).firstOrNull
      : null;
  OverlayItem? get selectedOverlay => selection.type == SelectionType.overlay
      ? project.overlays.where((c) => c.id == selection.id).firstOrNull
      : null;

  /// Id de pista de la selección actual (para bloqueos).
  String? get selectedTrack {
    switch (selection.type) {
      case SelectionType.clip:
        return 'v';
      case SelectionType.text:
        return 'text';
      case SelectionType.audio:
        final a = selectedAudio;
        return a == null ? null : 'a${a.track}';
      case SelectionType.overlay:
        final o = selectedOverlay;
        return o == null ? null : 'o${o.track}';
      case SelectionType.none:
        return null;
    }
  }

  bool get selectionLocked {
    final t = selectedTrack;
    return t != null && project.isLocked(t);
  }

  /// Índice del clip que se ve en [ms] (los solapes de transición se cortan
  /// por la mitad en la vista previa).
  int clipIndexAt(int ms) {
    final n = project.clips.length;
    for (var i = 0; i < n - 1; i++) {
      if (ms < project.clipStart(i + 1)) return i;
    }
    return n == 0 ? -1 : n - 1;
  }

  // ---- Historial -----------------------------------------------------------

  /// Llamar después de cada modificación del proyecto.
  void commit({String label = 'Cambio', bool notify = true}) {
    final snap = project.encode();
    if (snap == _history[_historyIndex].json) {
      if (notify) notifyListeners();
      return;
    }
    _history.removeRange(_historyIndex + 1, _history.length);
    _history.add(_Snap(snap, label));
    if (_history.length > 200) _history.removeAt(0);
    _historyIndex = _history.length - 1;
    _scheduleSave();
    if (notify) notifyListeners();
  }

  void undo() => jumpToHistory(_historyIndex - 1);
  void redo() => jumpToHistory(_historyIndex + 1);

  void jumpToHistory(int i) {
    if (i < 0 || i >= _history.length) return;
    _historyIndex = i;
    project = Project.decode(_history[_historyIndex].json);
    playheadMs = playheadMs.clamp(0, math.max(0, totalMs)).toInt();
    multi.clear();
    if (selection.id != null &&
        selectedClip == null &&
        selectedText == null &&
        selectedAudio == null &&
        selectedOverlay == null) {
      selection = Selection.none;
    }
    _scheduleSave();
    notifyListeners();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), saveNow);
  }

  Future<void> saveNow() async {
    _saveTimer?.cancel();
    await ProjectStore.save(project);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    ProjectStore.save(project);
    playhead.dispose();
    super.dispose();
  }

  // ---- Cabezal / selección -------------------------------------------------

  void seek(int ms) {
    playheadMs = ms.clamp(0, math.max(0, totalMs)).toInt();
  }

  int get frameMs => (1000 / project.fps).round();

  void stepFrames(int n) => seek(playheadMs + n * frameMs);

  void select(SelectionType type, String? id) {
    if (multiMode && type == SelectionType.clip && id != null) {
      if (!multi.remove(id)) multi.add(id);
      selection = Selection(type, id);
      notifyListeners();
      return;
    }
    multi.clear();
    selection = Selection(type, id);
    notifyListeners();
  }

  void clearSelection() {
    multi.clear();
    select(SelectionType.none, null);
  }

  void setMultiMode(bool v) {
    multiMode = v;
    multi.clear();
    if (v && selection.type == SelectionType.clip && selection.id != null) {
      multi.add(selection.id!);
    }
    notifyListeners();
  }

  void setZoom(double v) {
    pxPerSecond = v.clamp(15, 600).toDouble();
    notifyListeners();
  }

  // ---- Imán (snap) -----------------------------------------------------------

  /// Ajusta [ms] al punto de enganche más cercano (cortes, cabezal, marcadores,
  /// bordes de otros elementos) si está a menos de 8 px.
  int snap(int ms, {String? excludeId}) {
    if (!snapEnabled) return ms;
    final pts = <int>{0, playheadMs};
    for (var i = 0; i < project.clips.length; i++) {
      final s = project.clipStart(i);
      pts
        ..add(s)
        ..add(s + project.clips[i].durationMs);
    }
    for (final m in project.markers) {
      pts.add(m.ms);
    }
    for (final t in project.texts) {
      if (t.id != excludeId)
        pts
          ..add(t.startMs)
          ..add(t.endMs);
    }
    for (final a in project.audios) {
      if (a.id != excludeId)
        pts
          ..add(a.startMs)
          ..add(a.endMs);
    }
    for (final o in project.overlays) {
      if (o.id != excludeId)
        pts
          ..add(o.startMs)
          ..add(o.endMs);
    }
    final threshold = 8 / (pxPerSecond / 1000);
    int? best;
    var bestD = threshold;
    for (final x in pts) {
      final d = (x - ms).abs().toDouble();
      if (d <= bestD) {
        bestD = d;
        best = x;
      }
    }
    return best ?? ms;
  }

  // ---- Importar medios --------------------------------------------------------

  Future<void> addMedia(List<String> paths) async {
    busy = true;
    notifyListeners();
    try {
      final thumbs = await ProjectStore.thumbsDir();
      for (final path in paths) {
        try {
          final info = await MediaTools.probe(path);
          final isImg = info.isImage;
          final dur = isImg ? 5000 : info.durationMs;
          if (!isImg && dur <= 0) continue;
          final id = newId();
          final thumb = await MediaTools.thumbnail(
            path,
            p.join(thumbs.path, '$id.jpg'),
            atMs: isImg ? 0 : math.min(500, dur ~/ 2),
          );
          final clip = MediaClip(
            id: id,
            path: path,
            name: p.basename(path),
            kind: isImg ? ClipKind.image : ClipKind.video,
            sourceDurationMs: isImg ? 0 : info.durationMs,
            width: info.width,
            height: info.height,
            hasAudio: info.hasAudio,
            inMs: 0,
            outMs: dur,
            thumbPath: thumb,
          );
          project.clips.add(clip);
          if (!isImg) unawaited(_buildStrip(clip, thumbs.path));
        } catch (e) {
          debugPrint('No se pudo importar $path: $e');
        }
      }
      commit(label: 'Importar medios', notify: false);
    } finally {
      busy = false;
      unawaited(ensureProxies());
      notifyListeners();
    }
  }

  bool _proxyRunning = false;

  /// Crea proxys ligeros (baja resolución, GOP corto) de los vídeos pesados para
  /// que la vista previa y el arrastre del cabezal vayan fluidos. Solo escritorio.
  Future<void> ensureProxies() async {
    if (Platform.isAndroid || AppSettings.proxyHeight <= 0 || _proxyRunning) return;
    _proxyRunning = true;
    try {
      final h = AppSettings.proxyHeight;
      final dir = await ProjectStore.thumbsDir();
      for (final c in List.of(project.clips)) {
        if (c.kind != ClipKind.video) continue;
        final px = c.proxyPath;
        if (px != null && File(px).existsSync()) continue;
        final srcH = c.height > c.width ? c.width : c.height;
        if (srcH <= h * 1.3) {
          c.proxyPath = null;
          continue;
        }
        final out = p.join(dir.path, 'proxy_${c.path.hashCode.toUnsigned(31)}_$h.mp4');
        if (!File(out).existsSync()) {
          final r = await MediaTools.makeProxy(c.path, out, h);
          if (!r) continue;
        }
        for (final o in project.clips.where((e) => e.path == c.path)) {
          o.proxyPath = out;
        }
        notifyListeners();
      }
    } finally {
      _proxyRunning = false;
    }
  }

  /// Regenera las miniaturas de la línea de tiempo que falten (de una en una).
  Future<void> ensureStrips() async {
    final thumbs = await ProjectStore.thumbsDir();
    for (final c in List.of(project.clips)) {
      if (c.kind != ClipKind.video) continue;
      final ok = c.strip.isNotEmpty && File(c.strip.first).existsSync();
      if (!ok) await _buildStrip(c, thumbs.path);
    }
  }

  Future<void> _buildStrip(MediaClip c, String dir) async {
    final count = (c.sourceDurationMs / 2000).round().clamp(6, 30).toInt();
    final r = await MediaTools.strip(
      c.path,
      dir,
      c.id,
      c.sourceDurationMs,
      count,
    );
    if (r.isEmpty) return;
    c.strip = r;
    // Se guarda en el JSON actual sin crear un paso de historial.
    _history[_historyIndex] = _Snap(
      project.encode(),
      _history[_historyIndex].label,
    );
    _scheduleSave();
    notifyListeners();
  }

  /// Busca la primera pista cuyo hueco permita [start, end).
  int _freeAudioTrack(int start, int end) {
    for (var t = 0; t < 99; t++) {
      final clash = project.audios.any(
        (a) => a.track == t && a.startMs < end && a.endMs > start,
      );
      if (!clash) return t;
    }
    return 0;
  }

  int _freeOverlayTrack(int start, int end) {
    for (var t = 0; t < 99; t++) {
      final clash = project.overlays.any(
        (a) => a.track == t && a.startMs < end && a.endMs > start,
      );
      if (!clash) return t;
    }
    return 0;
  }

  Future<void> addAudio(String path) async {
    try {
      final info = await MediaTools.probe(path);
      if (info.durationMs <= 0) return;
      final track = _freeAudioTrack(playheadMs, playheadMs + info.durationMs);
      final a = AudioItem(
        path: path,
        name: p.basename(path),
        sourceDurationMs: info.durationMs,
        startMs: playheadMs,
        inMs: 0,
        outMs: info.durationMs,
        track: track,
      );
      project.audios.add(a);
      selection = Selection(SelectionType.audio, a.id);
      commit(label: 'Añadir audio');
      unawaited(_buildWave(a));
    } catch (e) {
      debugPrint('No se pudo importar audio: $e');
    }
  }

  /// Separa el audio del clip seleccionado en una pista de audio y silencia el clip.
  void detachAudio() {
    final c = selectedClip;
    if (c == null || c.kind != ClipKind.video || !c.hasAudio) return;
    final i = project.clips.indexWhere((e) => e.id == c.id);
    final start = project.clipStart(i);
    final a = AudioItem(
      path: c.path,
      name: '${c.name} (audio)',
      sourceDurationMs: c.sourceDurationMs,
      startMs: start,
      inMs: c.inMs,
      outMs: c.outMs,
      volume: c.volume,
      track: _freeAudioTrack(start, start + c.durationMs),
      fx: c.afx.copy()..speed = c.speed,
    );
    c.volume = 0;
    project.audios.add(a);
    commit(label: 'Separar audio');
    unawaited(_buildWave(a));
  }

  Future<void> _buildWave(AudioItem a) async {
    final thumbs = await ProjectStore.thumbsDir();
    final w = await MediaTools.waveform(
      a.path,
      p.join(thumbs.path, '${a.id}_wave.png'),
    );
    if (w == null) return;
    a.wavePath = w;
    _history[_historyIndex] = _Snap(
      project.encode(),
      _history[_historyIndex].label,
    );
    _scheduleSave();
    notifyListeners();
  }

  Future<void> addOverlay(String path) async {
    try {
      final info = await MediaTools.probe(path);
      final isImg = info.isImage;
      final dur = isImg ? 4000 : info.durationMs;
      if (dur <= 0) return;
      final thumbs = await ProjectStore.thumbsDir();
      final id = newId();
      final thumb = await MediaTools.thumbnail(
        path,
        p.join(thumbs.path, '$id.jpg'),
        atMs: isImg ? 0 : math.min(500, dur ~/ 2),
      );
      final o = OverlayItem(
        id: id,
        path: path,
        name: p.basename(path),
        kind: isImg ? ClipKind.image : ClipKind.video,
        sourceDurationMs: isImg ? 0 : info.durationMs,
        hasAudio: info.hasAudio,
        startMs: playheadMs,
        inMs: 0,
        outMs: dur,
        track: _freeOverlayTrack(playheadMs, playheadMs + dur),
        thumbPath: thumb,
      );
      project.overlays.add(o);
      selection = Selection(SelectionType.overlay, o.id);
      commit(label: 'Añadir capa');
    } catch (e) {
      debugPrint('No se pudo importar capa: $e');
    }
  }

  void addText(String text) {
    final start = playheadMs;
    final end = math.min(start + 3000, math.max(totalMs, start + 1000)).toInt();
    final t = TextItem(text: text, startMs: start, endMs: end);
    project.texts.add(t);
    selection = Selection(SelectionType.text, t.id);
    commit(label: 'Añadir texto');
  }

  /// Añade un texto ya configurado en el cabezal.
  TextItem addTextItem(TextItem t, {int? durationMs}) {
    t.startMs = playheadMs;
    t.endMs = playheadMs + (durationMs ?? 3000);
    project.texts.add(t);
    selection = Selection(SelectionType.text, t.id);
    commit(label: 'Añadir texto');
    return t;
  }

  /// Importa subtítulos .srt / .vtt como textos. Devuelve cuántos añadió.
  int importSubtitles(String content) {
    final blocks = content.replaceAll('\r', '').split(RegExp(r'\n\s*\n'));
    final re = RegExp(
      r'(\d+):(\d\d):(\d\d)[,.](\d{1,3})\s*-->\s*(\d+):(\d\d):(\d\d)[,.](\d{1,3})',
    );
    int ms(Match m, int o) =>
        int.parse(m[o]!) * 3600000 +
        int.parse(m[o + 1]!) * 60000 +
        int.parse(m[o + 2]!) * 1000 +
        int.parse(m[o + 3]!.padRight(3, '0'));
    var n = 0;
    for (final b in blocks) {
      final lines = b.split('\n');
      final i = lines.indexWhere(re.hasMatch);
      if (i < 0) continue;
      final m = re.firstMatch(lines[i])!;
      final text = lines.sublist(i + 1).join('\n').replaceAll(RegExp(r'<[^>]+>'), '').trim();
      if (text.isEmpty) continue;
      project.texts.add(TextItem(
        text: text,
        startMs: ms(m, 1),
        endMs: ms(m, 5),
        y: 0.86,
        size: 0.055,
        outline: 0.05,
        shadow: false,
      ));
      n++;
    }
    if (n > 0) commit(label: 'Importar subtítulos');
    return n;
  }

  /// Subtítulos .srt con todos los textos normales.
  String exportSrt() {
    String t(int ms) {
      final h = ms ~/ 3600000, m = (ms ~/ 60000) % 60, s = (ms ~/ 1000) % 60;
      String two(int v) => v.toString().padLeft(2, '0');
      return '${two(h)}:${two(m)}:${two(s)},${(ms % 1000).toString().padLeft(3, '0')}';
    }

    final items = project.texts.where((x) => x.kind == 'text').toList()
      ..sort((a, b) => a.startMs.compareTo(b.startMs));
    final sb = StringBuffer();
    for (var i = 0; i < items.length; i++) {
      sb
        ..writeln(i + 1)
        ..writeln('${t(items[i].startMs)} --> ${t(items[i].endMs)}')
        ..writeln(items[i].text)
        ..writeln();
    }
    return sb.toString();
  }

  // ---- Edición de clips --------------------------------------------------------

  void splitAtPlayhead() {
    final i = clipIndexAt(playheadMs);
    if (i < 0 || project.isLocked('v')) return;
    final c = project.clips[i];
    final local = playheadMs - project.clipStart(i);
    if (local < 100 || c.durationMs - local < 100) return;
    final cut = c.inMs + (local * c.speed).round();
    final right = c.copy(newIdentity: true)
      ..inMs = cut
      ..fadeInMs = 0;
    c
      ..outMs = cut
      ..fadeOutMs = 0
      ..transition = 'none';
    project.clips.insert(i + 1, right);
    selection = Selection(SelectionType.clip, right.id);
    commit(label: 'Dividir clip');
  }

  /// Congela el fotograma bajo el cabezal como foto de 2 s insertada en el corte.
  Future<void> freezeFrame() async {
    final i = clipIndexAt(playheadMs);
    if (i < 0 || project.isLocked('v')) return;
    final c = project.clips[i];
    if (c.kind != ClipKind.video) return;
    final local = playheadMs - project.clipStart(i);
    final srcMs = (c.inMs + local * c.speed).round();
    final thumbs = await ProjectStore.thumbsDir();
    final id = newId();
    final out = await MediaTools.thumbnail(
      c.path,
      p.join(thumbs.path, 'freeze_$id.png'),
      atMs: srcMs,
      maxHeight: 0,
    );
    if (out == null) return;
    var insertAt = i + 1;
    if (local >= 100 && c.durationMs - local >= 100) {
      final right = c.copy(newIdentity: true)..inMs = srcMs;
      c
        ..outMs = srcMs
        ..transition = 'none';
      project.clips.insert(i + 1, right);
    } else if (local < 100) {
      insertAt = i;
    }
    final img = MediaClip(
      id: id,
      path: out,
      name: 'Fotograma congelado',
      kind: ClipKind.image,
      sourceDurationMs: 0,
      width: c.width,
      height: c.height,
      hasAudio: false,
      inMs: 0,
      outMs: 2000,
      rotation: c.rotation,
      flipH: c.flipH,
      flipV: c.flipV,
      fill: c.fill,
      adjust: c.adjust.copy(),
      thumbPath: out,
    );
    project.clips.insert(insertAt, img);
    selection = Selection(SelectionType.clip, img.id);
    commit(label: 'Congelar fotograma');
  }

  /// Clip compuesto: renderiza los clips seleccionados (consecutivos) a un solo
  /// archivo y los sustituye por un único clip. Devuelve un mensaje de error o null.
  Future<String?> makeCompound() async {
    if (project.isLocked('v') || multi.length < 2) {
      return 'Selecciona 2 o más clips (Ctrl/Mayús + clic o pulsación larga).';
    }
    final idx = [
      for (var i = 0; i < project.clips.length; i++)
        if (multi.contains(project.clips[i].id)) i
    ];
    if (idx.last - idx.first != idx.length - 1) {
      return 'Los clips seleccionados deben ser consecutivos.';
    }
    busy = true;
    notifyListeners();
    try {
      final sub = Project(
        name: 'compuesto',
        aspectW: project.aspectW,
        aspectH: project.aspectH,
        fps: project.fps,
        clips: [for (final i in idx) project.clips[i].copy()],
      );
      final thumbs = await ProjectStore.thumbsDir();
      final id = newId();
      final out = p.join(thumbs.path, 'compound_$id.mp4');
      final ex = Exporter.create();
      await ex.export(
        sub,
        ExportSettings(
            shortSide: 1080, fps: project.fps, quality: Quality.high),
        outputPath: out,
        onProgress: (_) {},
      );
      final info = await MediaTools.probe(out);
      final thumb = await MediaTools.thumbnail(
          out, p.join(thumbs.path, '$id.jpg'),
          atMs: math.min(500, info.durationMs ~/ 2));
      final c = MediaClip(
        id: id,
        path: out,
        name: 'Clip compuesto',
        kind: ClipKind.video,
        sourceDurationMs: info.durationMs,
        width: info.width,
        height: info.height,
        hasAudio: info.hasAudio,
        inMs: 0,
        outMs: info.durationMs,
        thumbPath: thumb,
      );
      project.clips.replaceRange(idx.first, idx.last + 1, [c]);
      multi.clear();
      selection = Selection(SelectionType.clip, c.id);
      commit(label: 'Clip compuesto');
      unawaited(_buildStrip(c, thumbs.path));
      return null;
    } catch (e) {
      return 'No se pudo crear el clip compuesto: $e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> replaceSelectedClip(String path) async {
    final c = selectedClip;
    if (c == null || project.isLocked('v')) return;
    final info = await MediaTools.probe(path);
    final isImg = info.isImage;
    final keep = c.outMs - c.inMs;
    final thumbs = await ProjectStore.thumbsDir();
    final thumb = await MediaTools.thumbnail(
      path,
      p.join(thumbs.path, '${c.id}_r.jpg'),
      atMs: isImg ? 0 : math.min(500, info.durationMs ~/ 2),
    );
    c
      ..path = path
      ..name = p.basename(path)
      ..kind = isImg ? ClipKind.image : ClipKind.video
      ..sourceDurationMs = isImg ? 0 : info.durationMs
      ..width = info.width
      ..height = info.height
      ..hasAudio = info.hasAudio
      ..inMs = 0
      ..outMs = isImg ? keep : math.min(keep, info.durationMs)
      ..thumbPath = thumb
      ..strip = [];
    commit(label: 'Reemplazar clip');
    if (!isImg) unawaited(_buildStrip(c, thumbs.path));
  }

  void copyAdjust() {
    final c = selectedClip;
    if (c == null) return;
    adjustClipboard = {
      'adjust': c.adjust.toJson(),
      'fx': c.fx.toJson(),
      'rotation': c.rotation,
      'flipH': c.flipH,
      'flipV': c.flipV,
      'fill': c.fill,
      'volume': c.volume,
      'fadeInMs': c.fadeInMs,
      'fadeOutMs': c.fadeOutMs,
    };
    notifyListeners();
  }

  void pasteAdjust() {
    final b = adjustClipboard;
    if (b == null || project.isLocked('v')) return;
    final targets = multi.isNotEmpty
        ? project.clips.where((c) => multi.contains(c.id)).toList()
        : [if (selectedClip != null) selectedClip!];
    for (final c in targets) {
      c
        ..adjust = Adjustments.fromJson(Map<String, dynamic>.from(b['adjust']))
        ..fx = ClipFx.fromJson(Map<String, dynamic>.from(b['fx'] ?? {}))
        ..rotation = b['rotation']
        ..flipH = b['flipH']
        ..flipV = b['flipV']
        ..fill = b['fill']
        ..volume = (b['volume'] as num).toDouble()
        ..fadeInMs = b['fadeInMs']
        ..fadeOutMs = b['fadeOutMs'];
    }
    commit(label: 'Pegar ajustes');
  }

  // ---- Recorte I/O, deslizar y ajustar corte ----------------------------------------

  /// Recorta el inicio del elemento seleccionado hasta el cabezal (tecla I).
  void trimStartToPlayhead() {
    if (selectionLocked) return;
    final ms = playheadMs;
    switch (selection.type) {
      case SelectionType.clip:
        final c = selectedClip;
        final i = project.clips.indexWhere((e) => e.id == selection.id);
        if (c == null || i < 0) return;
        final local = ms - project.clipStart(i);
        if (local <= 0 || local >= c.durationMs - 100) return;
        trimClip(c, inMs: c.inMs + (local * c.speed).round(), commitNow: true);
      case SelectionType.text:
        final t = selectedText;
        if (t == null || ms >= t.endMs - 100) return;
        t.startMs = ms;
        commit(label: 'Recortar texto');
      case SelectionType.audio:
        final a = selectedAudio;
        if (a == null || ms <= a.startMs || ms >= a.endMs - 100) return;
        a
          ..inMs += ms - a.startMs
          ..startMs = ms;
        commit(label: 'Recortar audio');
      case SelectionType.overlay:
        final o = selectedOverlay;
        if (o == null || ms <= o.startMs || ms >= o.endMs - 100) return;
        o
          ..inMs += ms - o.startMs
          ..startMs = ms;
        commit(label: 'Recortar capa');
      case SelectionType.none:
        return;
    }
  }

  /// Recorta el final del elemento seleccionado hasta el cabezal (tecla O).
  void trimEndToPlayhead() {
    if (selectionLocked) return;
    final ms = playheadMs;
    switch (selection.type) {
      case SelectionType.clip:
        final c = selectedClip;
        final i = project.clips.indexWhere((e) => e.id == selection.id);
        if (c == null || i < 0) return;
        final local = ms - project.clipStart(i);
        if (local <= 100 || local >= c.durationMs) return;
        trimClip(c, outMs: c.inMs + (local * c.speed).round(), commitNow: true);
      case SelectionType.text:
        final t = selectedText;
        if (t == null || ms <= t.startMs + 100) return;
        t.endMs = ms;
        commit(label: 'Recortar texto');
      case SelectionType.audio:
        final a = selectedAudio;
        if (a == null || ms <= a.startMs + 100 || ms >= a.endMs) return;
        a.outMs = a.inMs + (ms - a.startMs);
        commit(label: 'Recortar audio');
      case SelectionType.overlay:
        final o = selectedOverlay;
        if (o == null || ms <= o.startMs + 100 || ms >= o.endMs) return;
        o.outMs = o.inMs + (ms - o.startMs);
        commit(label: 'Recortar capa');
      case SelectionType.none:
        return;
    }
  }

  /// Slip: desplaza el contenido dentro del clip sin cambiar su duración.
  void slipSelected(int deltaSrcMs, {bool commitNow = true}) {
    final c = selectedClip;
    if (c == null || c.kind == ClipKind.image || project.isLocked('v')) return;
    final len = c.outMs - c.inMs;
    final newIn = (c.inMs + deltaSrcMs)
        .clamp(0, c.sourceDurationMs - len)
        .toInt();
    c
      ..inMs = newIn
      ..outMs = newIn + len;
    if (commitNow) {
      commit(label: 'Deslizar contenido (slip)');
    } else {
      notifyListeners();
    }
  }

  /// Roll: mueve el corte entre el clip seleccionado y el siguiente.
  void rollWithNext(int deltaSrcMs, {bool commitNow = true}) {
    final i = project.clips.indexWhere((e) => e.id == selection.id);
    if (i < 0 || i >= project.clips.length - 1 || project.isLocked('v')) return;
    final a = project.clips[i];
    final b = project.clips[i + 1];
    if (a.kind == ClipKind.image || b.kind == ClipKind.image) return;
    final maxFwd = math.min(
      a.sourceDurationMs - a.outMs,
      b.outMs - b.inMs - 100,
    );
    final maxBack = math.min(a.outMs - a.inMs - 100, b.inMs);
    final d = deltaSrcMs.clamp(-maxBack, maxFwd).toInt();
    a.outMs += d;
    b.inMs += d;
    if (commitNow) {
      commit(label: 'Ajustar corte (roll)');
    } else {
      notifyListeners();
    }
  }

  // ---- Borrar / duplicar / mover ----------------------------------------------------

  void _toTrash(String type, Map<String, dynamic> data) {
    project.trash.insert(0, TrashEntry(type, data));
    if (project.trash.length > 60) project.trash.removeLast();
  }

  void deleteSelected() {
    if (selectionLocked) return;
    switch (selection.type) {
      case SelectionType.clip:
        final ids = multi.isNotEmpty ? Set.of(multi) : {selection.id!};
        // Con ripple se desplazan los demás elementos tras cada clip borrado.
        final spans = <(int, int)>[];
        for (var i = 0; i < project.clips.length; i++) {
          if (ids.contains(project.clips[i].id)) {
            final s = project.clipStart(i);
            spans.add((
              s,
              project.clips[i].durationMs - project.overlapAfter(i),
            ));
          }
        }
        for (final c in project.clips.where((c) => ids.contains(c.id))) {
          _toTrash('clip', c.toJson());
        }
        project.clips.removeWhere((c) => ids.contains(c.id));
        if (project.ripple) {
          for (final (start, len) in spans.reversed) {
            final end = start + len;
            int shift(int v) => v >= end ? v - len : (v > start ? start : v);
            for (final t in project.texts) {
              final d = t.endMs - t.startMs;
              t.startMs = shift(t.startMs);
              t.endMs = t.startMs + d;
            }
            for (final a in project.audios) {
              a.startMs = shift(a.startMs);
            }
            for (final o in project.overlays) {
              o.startMs = shift(o.startMs);
            }
            for (final m in project.markers) {
              m.ms = shift(m.ms);
            }
          }
        }
      case SelectionType.text:
        final t = selectedText;
        if (t != null) _toTrash('text', t.toJson());
        project.texts.removeWhere((c) => c.id == selection.id);
      case SelectionType.audio:
        final a = selectedAudio;
        if (a != null) _toTrash('audio', a.toJson());
        project.audios.removeWhere((c) => c.id == selection.id);
      case SelectionType.overlay:
        final o = selectedOverlay;
        if (o != null) _toTrash('overlay', o.toJson());
        project.overlays.removeWhere((c) => c.id == selection.id);
      case SelectionType.none:
        return;
    }
    multi.clear();
    selection = Selection.none;
    playheadMs = playheadMs.clamp(0, math.max(0, totalMs)).toInt();
    commit(label: 'Eliminar');
  }

  void restoreFromTrash(TrashEntry e) {
    switch (e.type) {
      case 'clip':
        project.clips.add(MediaClip.fromJson(e.data)..transition = 'none');
      case 'text':
        project.texts.add(TextItem.fromJson(e.data));
      case 'audio':
        project.audios.add(AudioItem.fromJson(e.data));
      case 'overlay':
        project.overlays.add(OverlayItem.fromJson(e.data));
    }
    project.trash.remove(e);
    commit(label: 'Restaurar de la papelera');
  }

  void emptyTrash() {
    project.trash.clear();
    commit(label: 'Vaciar papelera');
  }

  void duplicateSelected() {
    if (selectionLocked) return;
    switch (selection.type) {
      case SelectionType.clip:
        final i = project.clips.indexWhere((c) => c.id == selection.id);
        if (i < 0) return;
        final d = project.clips[i].copy(newIdentity: true)..transition = 'none';
        project.clips.insert(i + 1, d);
        selection = Selection(SelectionType.clip, d.id);
      case SelectionType.text:
        final t = selectedText;
        if (t == null) return;
        final d = t.copy(newIdentity: true)
          ..startMs = t.endMs
          ..endMs = t.endMs + (t.endMs - t.startMs);
        project.texts.add(d);
        selection = Selection(SelectionType.text, d.id);
      case SelectionType.audio:
        final a = selectedAudio;
        if (a == null) return;
        final d = a.copy(newIdentity: true)..startMs = a.endMs;
        project.audios.add(d);
        selection = Selection(SelectionType.audio, d.id);
      case SelectionType.overlay:
        final o = selectedOverlay;
        if (o == null) return;
        final d = o.copy(newIdentity: true)..startMs = o.endMs;
        project.overlays.add(d);
        selection = Selection(SelectionType.overlay, d.id);
      case SelectionType.none:
        return;
    }
    commit(label: 'Duplicar');
  }

  void moveSelectedClip(int delta) {
    final i = project.clips.indexWhere((c) => c.id == selection.id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= project.clips.length || project.isLocked('v'))
      return;
    final c = project.clips.removeAt(i);
    project.clips.insert(j, c);
    commit(label: 'Mover clip');
  }

  void reorderClip(int from, int to) {
    if (from == to || from < 0 || to < 0 || project.isLocked('v')) return;
    if (from >= project.clips.length || to >= project.clips.length) return;
    final c = project.clips.removeAt(from);
    project.clips.insert(to, c);
    commit(label: 'Reordenar clips');
  }

  /// Recorta el inicio/fin del clip (en ms del archivo fuente).
  void trimClip(MediaClip c, {int? inMs, int? outMs, bool commitNow = false}) {
    if (project.isLocked('v')) return;
    final max = c.kind == ClipKind.image ? 600000 : c.sourceDurationMs;
    final newIn = (inMs ?? c.inMs).clamp(0, c.outMs - 100).toInt();
    final newOut = (outMs ?? c.outMs).clamp(newIn + 100, max).toInt();
    c.inMs = newIn;
    c.outMs = newOut;
    if (commitNow) {
      commit(label: 'Recortar clip');
    } else {
      notifyListeners();
    }
  }

  void editClip(
    void Function(MediaClip c) change, {
    bool commitNow = true,
    String label = 'Editar clip',
  }) {
    if (project.isLocked('v')) return;
    final targets = multi.isNotEmpty
        ? project.clips.where((c) => multi.contains(c.id)).toList()
        : [if (selectedClip != null) selectedClip!];
    if (targets.isEmpty) return;
    for (final c in targets) {
      change(c);
    }
    if (commitNow) {
      commit(label: label);
    } else {
      notifyListeners();
    }
  }

  void editText(void Function(TextItem t) change, {bool commitNow = true}) {
    final t = selectedText;
    if (t == null || project.isLocked('text')) return;
    change(t);
    commitNow ? commit(label: 'Editar texto') : notifyListeners();
  }

  void editAudio(void Function(AudioItem a) change, {bool commitNow = true}) {
    final a = selectedAudio;
    if (a == null || project.isLocked('a${a.track}')) return;
    change(a);
    commitNow ? commit(label: 'Editar audio') : notifyListeners();
  }

  void editOverlay(
    void Function(OverlayItem o) change, {
    bool commitNow = true,
  }) {
    final o = selectedOverlay;
    if (o == null || project.isLocked('o${o.track}')) return;
    change(o);
    commitNow ? commit(label: 'Editar capa') : notifyListeners();
  }

  // ---- Marcadores ----------------------------------------------------------------------

  // ---- Automatización (análisis con FFmpeg) --------------------------------------

  /// Divide el clip seleccionado en cada cambio de escena. Devuelve nº de cortes.
  Future<int> autoSplitScenes() async {
    final c = selectedClip;
    if (c == null || c.kind != ClipKind.video || project.isLocked('v')) return 0;
    busy = true;
    notifyListeners();
    try {
      final cuts = await MediaTools.detectScenes(c.path, c.inMs, c.outMs);
      final id = c.id;
      var n = 0;
      for (final srcMs in cuts.reversed) {
        final i = project.clips.indexWhere((e) => e.id == id);
        if (i < 0) break;
        final cl = project.clips[i];
        final local = ((srcMs - cl.inMs) / cl.speed).round();
        if (local < 400 || cl.durationMs - local < 400) continue;
        final cut = cl.inMs + (local * cl.speed).round();
        final right = cl.copy(newIdentity: true)
          ..inMs = cut
          ..fadeInMs = 0;
        cl
          ..outMs = cut
          ..fadeOutMs = 0
          ..transition = 'none';
        project.clips.insert(i + 1, right);
        n++;
      }
      if (n > 0) commit(label: 'Cortar por escenas');
      return n;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Elimina los silencios del clip seleccionado. Devuelve cuántos tramos quitó.
  Future<int> removeSilences() async {
    final c = selectedClip;
    if (c == null || c.kind != ClipKind.video || !c.hasAudio || project.isLocked('v')) return 0;
    busy = true;
    notifyListeners();
    try {
      final sil = await MediaTools.detectSilence(c.path, c.inMs, c.outMs);
      if (sil.isEmpty) return 0;
      final keep = <(int, int)>[];
      var cur = c.inMs;
      for (final (s, e) in sil) {
        if (s - cur > 150) keep.add((cur, s));
        cur = e;
      }
      if (c.outMs - cur > 150) keep.add((cur, c.outMs));
      if (keep.isEmpty) return 0;
      final i = project.clips.indexWhere((e) => e.id == c.id);
      final parts = [
        for (final (a, b) in keep)
          c.copy(newIdentity: true)
            ..inMs = a
            ..outMs = b
            ..fadeInMs = 0
            ..fadeOutMs = 0
            ..transition = 'none',
      ];
      project.clips.replaceRange(i, i + 1, parts);
      selection = Selection(SelectionType.clip, parts.first.id);
      commit(label: 'Quitar silencios');
      return sil.length;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Marcadores en los golpes de ritmo del audio (o del clip) seleccionado.
  Future<int> beatMarkers() async {
    final a = selectedAudio;
    final c = selectedClip;
    String? path;
    int inMs = 0, outMs = 0, start = 0;
    var speed = 1.0;
    if (a != null) {
      path = a.path;
      inMs = a.inMs;
      outMs = a.outMs;
      start = a.startMs;
    } else if (c != null && c.kind == ClipKind.video && c.hasAudio) {
      path = c.path;
      inMs = c.inMs;
      outMs = c.outMs;
      start = project.clipStart(project.clips.indexOf(c));
      speed = c.speed;
    }
    if (path == null) return 0;
    busy = true;
    notifyListeners();
    try {
      final beats = await MediaTools.detectBeats(path, inMs, outMs);
      for (final b in beats) {
        project.markers.add(Marker(
          ms: start + (b / speed).round(),
          name: 'Beat',
          color: 0xFFFF9F0A,
        ));
      }
      if (beats.isNotEmpty) commit(label: 'Marcadores de ritmo');
      return beats.length;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Genera una locución con la voz del sistema y la añade como audio.
  Future<bool> addSpeech(String text) async {
    busy = true;
    notifyListeners();
    try {
      final dir = await ProjectStore.thumbsDir();
      final out = p.join(dir.path, 'tts_${newId()}.wav');
      final r = await MediaTools.textToSpeech(text, out);
      if (r == null) return false;
      await addAudio(r);
      return true;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Guarda el fotograma bajo el cabezal como imagen PNG (sin efectos).
  Future<String?> exportFrame(String dir) async {
    final i = clipIndexAt(playheadMs);
    if (i < 0) return null;
    final c = project.clips[i];
    final local = playheadMs - project.clipStart(i);
    final srcMs = (c.inMs + local * c.speed).round();
    final out = p.join(dir, '${project.name}_${playheadMs}ms.png');
    if (c.kind == ClipKind.image) {
      await File(c.path).copy(out);
      return out;
    }
    return MediaTools.thumbnail(c.path, out, atMs: srcMs, maxHeight: 0);
  }

  void addMarker() {
    final m = Marker(
      ms: playheadMs,
      name: 'Marcador ${project.markers.length + 1}',
    );
    project.markers.add(m);
    commit(label: 'Añadir marcador');
  }

  void editMarker(Marker m, {String? name, int? color}) {
    if (name != null) m.name = name;
    if (color != null) m.color = color;
    commit(label: 'Editar marcador');
  }

  void deleteMarker(Marker m) {
    project.markers.remove(m);
    commit(label: 'Eliminar marcador');
  }

  void jumpMarker(int dir) {
    final sorted = [...project.markers]..sort((a, b) => a.ms.compareTo(b.ms));
    if (dir > 0) {
      final n = sorted.where((m) => m.ms > playheadMs).firstOrNull;
      if (n != null) seek(n.ms);
    } else {
      final n = sorted.where((m) => m.ms < playheadMs).lastOrNull;
      if (n != null) seek(n.ms);
    }
  }

  // ---- Pistas -----------------------------------------------------------------------------

  void toggleTrack(String id, {bool? mute, bool? lock, bool? hide}) {
    void flip(Set<String> s) => s.contains(id) ? s.remove(id) : s.add(id);
    if (mute == true) flip(project.mutedTracks);
    if (lock == true) flip(project.lockedTracks);
    if (hide == true) flip(project.hiddenTracks);
    commit(label: 'Pista ${project.trackName(id)}');
  }

  void renameTrack(String id, String name) {
    project.trackNames[id] = name;
    commit(label: 'Renombrar pista');
  }

  // ---- Transiciones -----------------------------------------------------------------------

  void setTransition(String name, int ms) {
    final i = project.clips.indexWhere((c) => c.id == selection.id);
    if (i < 0 || i >= project.clips.length - 1) return;
    project.clips[i]
      ..transition = name
      ..transitionMs = ms;
    commit(label: 'Transición');
  }

  // ---- Proyecto -----------------------------------------------------------------------------

  void setAspect(int w, int h) {
    project.aspectW = w;
    project.aspectH = h;
    commit(label: 'Cambiar formato');
  }

  void setFps(int fps) {
    project.fps = fps;
    commit(label: 'Cambiar fps');
  }

  void setRipple(bool v) {
    project.ripple = v;
    commit(label: 'Ripple');
  }

  void rename(String name) {
    project.name = name;
    commit(label: 'Renombrar proyecto');
  }

  /// Notifica un cambio visual (arrastres) sin añadir al historial.
  void touch() => notifyListeners();
}
