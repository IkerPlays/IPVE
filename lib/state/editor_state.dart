import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/project.dart';
import '../services/media_tools.dart';
import '../services/project_store.dart';

enum SelectionType { none, clip, text, audio }

class Selection {
  final SelectionType type;
  final String? id;
  const Selection(this.type, this.id);
  static const none = Selection(SelectionType.none, null);
}

/// Estado del editor: proyecto, selección, cabezal y deshacer/rehacer.
class EditorState extends ChangeNotifier {
  EditorState(this.project) {
    _history.add(project.encode());
    _historyIndex = 0;
  }

  Project project;
  Selection selection = Selection.none;
  /// El cabezal se notifica aparte para no reconstruir todo el editor a 60 Hz.
  final ValueNotifier<int> playhead = ValueNotifier<int>(0);
  int get playheadMs => playhead.value;
  set playheadMs(int v) => playhead.value = v;
  double pxPerSecond = 80; // zoom de la línea de tiempo
  bool busy = false;

  final List<String> _history = [];
  int _historyIndex = 0;
  Timer? _saveTimer;

  bool get canUndo => _historyIndex > 0;
  bool get canRedo => _historyIndex < _history.length - 1;
  int get totalMs => project.totalMs;

  MediaClip? get selectedClip => selection.type == SelectionType.clip
      ? project.clips.where((c) => c.id == selection.id).firstOrNull
      : null;
  TextItem? get selectedText => selection.type == SelectionType.text
      ? project.texts.where((c) => c.id == selection.id).firstOrNull
      : null;
  AudioItem? get selectedAudio => selection.type == SelectionType.audio
      ? project.audios.where((c) => c.id == selection.id).firstOrNull
      : null;

  /// Índice del clip bajo el cabezal.
  int clipIndexAt(int ms) {
    var t = 0;
    for (var i = 0; i < project.clips.length; i++) {
      t += project.clips[i].durationMs;
      if (ms < t) return i;
    }
    return project.clips.isEmpty ? -1 : project.clips.length - 1;
  }

  // ---- Historial -----------------------------------------------------------

  /// Llamar después de cada modificación del proyecto.
  void commit({bool notify = true}) {
    final snap = project.encode();
    if (snap == _history[_historyIndex]) {
      if (notify) notifyListeners();
      return;
    }
    _history.removeRange(_historyIndex + 1, _history.length);
    _history.add(snap);
    if (_history.length > 100) _history.removeAt(0);
    _historyIndex = _history.length - 1;
    _scheduleSave();
    if (notify) notifyListeners();
  }

  void undo() {
    if (!canUndo) return;
    _historyIndex--;
    _restore();
  }

  void redo() {
    if (!canRedo) return;
    _historyIndex++;
    _restore();
  }

  void _restore() {
    project = Project.decode(_history[_historyIndex]);
    playheadMs = playheadMs.clamp(0, math.max(0, totalMs));
    if (selection.id != null &&
        selectedClip == null &&
        selectedText == null &&
        selectedAudio == null) {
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
    playheadMs = ms.clamp(0, math.max(0, totalMs));
  }

  void select(SelectionType type, String? id) {
    selection = Selection(type, id);
    notifyListeners();
  }

  void clearSelection() => select(SelectionType.none, null);

  void setZoom(double v) {
    pxPerSecond = v.clamp(15, 400);
    notifyListeners();
  }

  // ---- Medios --------------------------------------------------------------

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
              path, p.join(thumbs.path, '$id.jpg'),
              atMs: isImg ? 0 : math.min(500, dur ~/ 2));
          project.clips.add(MediaClip(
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
          ));
        } catch (e) {
          debugPrint('No se pudo importar $path: $e');
        }
      }
      commit(notify: false);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> addAudio(String path) async {
    try {
      final info = await MediaTools.probe(path);
      if (info.durationMs <= 0) return;
      final a = AudioItem(
        path: path,
        name: p.basename(path),
        sourceDurationMs: info.durationMs,
        startMs: playheadMs,
        inMs: 0,
        outMs: info.durationMs,
      );
      project.audios.add(a);
      selection = Selection(SelectionType.audio, a.id);
      commit();
    } catch (e) {
      debugPrint('No se pudo importar audio: $e');
    }
  }

  void addText(String text) {
    final start = playheadMs;
    final end = math.min(start + 3000, math.max(totalMs, start + 1000));
    final t = TextItem(text: text, startMs: start, endMs: end);
    project.texts.add(t);
    selection = Selection(SelectionType.text, t.id);
    commit();
  }

  // ---- Edición de clips ------------------------------------------------------

  void splitAtPlayhead() {
    final i = clipIndexAt(playheadMs);
    if (i < 0) return;
    final c = project.clips[i];
    final local = playheadMs - project.clipStart(i); // ms en la línea de tiempo
    if (local < 100 || c.durationMs - local < 100) return;
    final cut = c.inMs + (local * c.speed).round();
    final right = c.copy(newIdentity: true)
      ..inMs = cut
      ..fadeInMs = 0;
    c
      ..outMs = cut
      ..fadeOutMs = 0;
    project.clips.insert(i + 1, right);
    selection = Selection(SelectionType.clip, right.id);
    commit();
  }

  void deleteSelected() {
    switch (selection.type) {
      case SelectionType.clip:
        project.clips.removeWhere((c) => c.id == selection.id);
      case SelectionType.text:
        project.texts.removeWhere((c) => c.id == selection.id);
      case SelectionType.audio:
        project.audios.removeWhere((c) => c.id == selection.id);
      case SelectionType.none:
        return;
    }
    selection = Selection.none;
    playheadMs = playheadMs.clamp(0, math.max(0, totalMs));
    commit();
  }

  void duplicateSelected() {
    switch (selection.type) {
      case SelectionType.clip:
        final i = project.clips.indexWhere((c) => c.id == selection.id);
        if (i < 0) return;
        final d = project.clips[i].copy(newIdentity: true);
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
      case SelectionType.none:
        return;
    }
    commit();
  }

  void moveSelectedClip(int delta) {
    final i = project.clips.indexWhere((c) => c.id == selection.id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= project.clips.length) return;
    final c = project.clips.removeAt(i);
    project.clips.insert(j, c);
    commit();
  }

  void reorderClip(int from, int to) {
    if (from == to || from < 0 || to < 0) return;
    if (from >= project.clips.length || to >= project.clips.length) return;
    final c = project.clips.removeAt(from);
    project.clips.insert(to, c);
    commit();
  }

  /// Recorta el inicio/fin del clip (en ms del archivo fuente).
  void trimClip(MediaClip c, {int? inMs, int? outMs, bool commitNow = false}) {
    final max = c.kind == ClipKind.image ? 600000 : c.sourceDurationMs;
    final newIn = (inMs ?? c.inMs).clamp(0, c.outMs - 100);
    final newOut = (outMs ?? c.outMs).clamp(newIn + 100, max);
    c.inMs = newIn;
    c.outMs = newOut;
    if (commitNow) {
      commit();
    } else {
      notifyListeners();
    }
  }

  /// Aplica un cambio al clip seleccionado y guarda en el historial.
  void editClip(void Function(MediaClip c) change, {bool commitNow = true}) {
    final c = selectedClip;
    if (c == null) return;
    change(c);
    if (commitNow) {
      commit();
    } else {
      notifyListeners();
    }
  }

  void editText(void Function(TextItem t) change, {bool commitNow = true}) {
    final t = selectedText;
    if (t == null) return;
    change(t);
    if (commitNow) {
      commit();
    } else {
      notifyListeners();
    }
  }

  void editAudio(void Function(AudioItem a) change, {bool commitNow = true}) {
    final a = selectedAudio;
    if (a == null) return;
    change(a);
    if (commitNow) {
      commit();
    } else {
      notifyListeners();
    }
  }

  void setAspect(int w, int h) {
    project.aspectW = w;
    project.aspectH = h;
    commit();
  }

  void rename(String name) {
    project.name = name;
    commit();
  }

  /// Notifica un cambio visual (arrastres) sin añadir al historial.
  void touch() => notifyListeners();
}
