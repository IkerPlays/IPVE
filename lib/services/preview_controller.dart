import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/project.dart';
import '../state/editor_state.dart';
import 'export/ffmpeg_builder.dart' show colorFilters;

/// Reproduce la línea de tiempo en la vista previa usando libmpv (GPU).
///
/// Los clips se reproducen en secuencia; el audio extra usa reproductores
/// auxiliares sincronizados con el cabezal.
class PreviewController extends ChangeNotifier {
  PreviewController(this.editor) {
    player = Player(
      configuration: const PlayerConfiguration(bufferSize: 64 * 1024 * 1024),
    );
    video = VideoController(
      player,
      configuration: const VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );
    _posSub = player.stream.position.listen(_onPosition);
    _completedSub = player.stream.completed.listen((done) {
      if (done && _playing) _advance();
    });
    editor.addListener(_onEditorChanged);
  }

  final EditorState editor;
  late final Player player;
  late final VideoController video;
  StreamSubscription? _posSub;
  StreamSubscription? _completedSub;

  bool _playing = false;
  bool get playing => _playing;
  String? _loadedKey;
  int _loadSeq = 0;
  bool _loading = false;

  Timer? _imageTimer;
  final Stopwatch _imageWatch = Stopwatch();
  int _imageBaseMs = 0;

  final Map<String, Player> _audioPlayers = {};
  final Set<String> _audioActive = {};

  /// MediaClip actual que se muestra (para decidir imagen o vídeo).
  MediaClip? get currentClip {
    final i = editor.clipIndexAt(editor.playheadMs);
    return i < 0 ? null : editor.project.clips[i];
  }

  String _keyOf(MediaClip c) => '${c.id}|${c.path}|${c.speed}|${c.volume}|'
      '${c.rotation}|${c.flipH}|${c.flipV}|${c.fill}|'
      '${colorFilters(c.adjust)}';

  void _onEditorChanged() {
    // Si cambian los ajustes del clip actual, se reaplican.
    final c = currentClip;
    if (c != null && _loadedKey != null && !_loading) {
      final newKey = _keyOf(c);
      if (_loadedKey!.split('|').first == c.id && newKey != _loadedKey) {
        _loadedKey = newKey;
        unawaited(_applyClipProperties(c));
      }
    }
    if (editor.project.clips.isEmpty && _playing) pause();
  }

  Future<void> _setProp(String name, String value) async {
    try {
      await (player.platform as dynamic).setProperty(name, value);
    } catch (_) {}
  }

  Future<void> _applyClipProperties(MediaClip c) async {
    if (c.kind == ClipKind.image) return;
    await player.setRate(c.speed);
    await player.setVolume((c.volume * 100).clamp(0, 130).toDouble());
    final f = <String>[];
    switch (c.rotation % 360) {
      case 90:
        f.add('transpose=1');
      case 180:
        f.add('hflip,vflip');
      case 270:
        f.add('transpose=2');
    }
    if (c.flipH) f.add('hflip');
    if (c.flipV) f.add('vflip');
    final col = colorFilters(c.adjust);
    if (col.isNotEmpty) f.add(col);
    await _setProp('vf', f.isEmpty ? '' : 'lavfi=[${f.join(',')}]');
    await _setProp('panscan', c.fill ? '1.0' : '0.0');
  }

  /// Carga el clip bajo [ms] (si hace falta) y se posiciona.
  Future<void> syncTo(int ms, {bool autoplay = false}) async {
    final i = editor.clipIndexAt(ms);
    if (i < 0) return;
    final c = editor.project.clips[i];
    final local = ms - editor.project.clipStart(i);
    editor.playheadMs = ms;
    _imageBaseMs = local;

    if (c.kind == ClipKind.image) {
      _loadedKey = null;
      await player.pause();
      _syncAudio(ms);
      notifyListeners();
      return;
    }
    final srcMs = (c.inMs + local * c.speed).round();
    final key = _keyOf(c);
    if (_loadedKey != key) {
      final seq = ++_loadSeq;
      _loading = true;
      _loadedKey = key;
      await player.open(
        Media(c.path, start: Duration(milliseconds: srcMs)),
        play: false,
      );
      if (seq != _loadSeq) return;
      await _applyClipProperties(c);
      _loading = false;
      if (autoplay && _playing) await player.play();
    } else {
      await player.seek(Duration(milliseconds: srcMs));
    }
    _syncAudio(ms);
    notifyListeners();
  }

  void _onPosition(Duration pos) {
    if (!_playing || _loading) return;
    final i = editor.clipIndexAt(editor.playheadMs);
    if (i < 0) return;
    final c = editor.project.clips[i];
    if (c.kind == ClipKind.image) return;
    final ms = pos.inMilliseconds;
    if (ms >= c.outMs - 20) {
      _advance();
      return;
    }
    if (ms < c.inMs - 200) return; // posición previa a la carga
    final t = editor.project.clipStart(i) + ((ms - c.inMs) / c.speed).round();
    editor.playheadMs = t.clamp(0, editor.totalMs).toInt();
    _syncAudio(editor.playheadMs);
  }

  Future<void> _advance() async {
    final i = editor.clipIndexAt(editor.playheadMs);
    final next = i + 1;
    if (next >= editor.project.clips.length) {
      await pause();
      editor.playheadMs = editor.totalMs;
      return;
    }
    final start = editor.project.clipStart(next);
    await syncTo(start, autoplay: true);
    final nc = editor.project.clips[next];
    if (nc.kind == ClipKind.image) _startImageClock();
  }

  Future<void> play() async {
    if (editor.project.clips.isEmpty) return;
    if (editor.playheadMs >= editor.totalMs - 30) editor.playheadMs = 0;
    _playing = true;
    await syncTo(editor.playheadMs, autoplay: true);
    final c = currentClip;
    if (c == null) return;
    if (c.kind == ClipKind.image) {
      _startImageClock();
    } else {
      await player.play();
    }
    notifyListeners();
  }

  void _startImageClock() {
    _imageTimer?.cancel();
    _imageWatch
      ..reset()
      ..start();
    final baseLocal = _imageBaseMs;
    _imageTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final i = editor.clipIndexAt(editor.playheadMs);
      if (i < 0) return;
      final c = editor.project.clips[i];
      if (c.kind != ClipKind.image) {
        _imageTimer?.cancel();
        return;
      }
      final local = baseLocal + _imageWatch.elapsedMilliseconds;
      if (local >= c.durationMs) {
        _imageTimer?.cancel();
        _advance();
        return;
      }
      editor.playheadMs = editor.project.clipStart(i) + local;
      _syncAudio(editor.playheadMs);
    });
  }

  Future<void> pause() async {
    _playing = false;
    _imageTimer?.cancel();
    await player.pause();
    for (final a in _audioPlayers.values) {
      await a.pause();
    }
    _audioActive.clear();
    notifyListeners();
  }

  Future<void> toggle() => _playing ? pause() : play();

  /// Salto manual (arrastre del cabezal).
  Future<void> seek(int ms) async {
    final target = ms.clamp(0, math.max(0, editor.totalMs)).toInt();
    final wasPlaying = _playing;
    if (wasPlaying) await pause();
    await syncTo(target);
  }

  // ---- Audio extra -----------------------------------------------------------

  void _syncAudio(int ms) {
    for (final a in editor.project.audios) {
      final active = ms >= a.startMs && ms < a.endMs;
      final isOn = _audioActive.contains(a.id);
      if (active && _playing) {
        if (!isOn) {
          _audioActive.add(a.id);
          final pl = _audioPlayers.putIfAbsent(a.id, () => Player());
          final srcMs = a.inMs + (ms - a.startMs);
          unawaited(() async {
            await pl.open(
                Media(a.path, start: Duration(milliseconds: srcMs)),
                play: true);
            await pl.setVolume((a.volume * 100).clamp(0, 130).toDouble());
          }());
        } else {
          unawaited(_audioPlayers[a.id]
              ?.setVolume((a.volume * 100).clamp(0, 130).toDouble()));
        }
      } else if (isOn) {
        _audioActive.remove(a.id);
        unawaited(_audioPlayers[a.id]?.pause());
      }
    }
  }

  @override
  void dispose() {
    editor.removeListener(_onEditorChanged);
    _imageTimer?.cancel();
    _posSub?.cancel();
    _completedSub?.cancel();
    for (final a in _audioPlayers.values) {
      a.dispose();
    }
    player.dispose();
    super.dispose();
  }
}
