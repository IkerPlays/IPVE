import 'dart:async';
import 'dart:io';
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
      configuration: const PlayerConfiguration(bufferSize: 24 * 1024 * 1024),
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
    _tuneMain();
  }

  /// Ajustes de mpv que recortan RAM/GPU sin afectar a la edición.
  Future<void> _tuneMain() async {
    await _setProp('cache-secs', '6');
    await _setProp('demuxer-max-bytes', '24MiB');
    await _setProp('demuxer-max-back-bytes', '8MiB');
    await _setProp('vd-lavc-threads', '4');
    await _setProp('scale', 'bilinear');
    await _setProp('cscale', 'bilinear');
    await _setProp('dscale', 'bilinear');
    await _setProp('dither-depth', 'no');
    await _setProp('sigmoid-upscaling', 'no');
    await _setProp('video-sync', 'audio');
    await _setProp('vd-lavc-fast', 'yes');
    await _setProp('vd-lavc-skiploopfilter', 'nonref');
    await _setProp('hr-seek-framedrop', 'yes');
  }

  /// Reproductor auxiliar ligero (audio extra / capas).
  static Player _auxPlayer() => Player(
    configuration: const PlayerConfiguration(bufferSize: 6 * 1024 * 1024),
  );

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

  /// Reproductores de las capas (PiP) activas bajo el cabezal.
  final Map<String, _OverlayPlayer> _overlayPlayers = {};
  final Set<String> _overlayActive = {};
  Set<String> get activeOverlayIds => _overlayActive;
  VideoController? overlayVideo(String id) => _overlayPlayers[id]?.video;
  final Set<String> _audioActive = {};

  /// MediaClip actual que se muestra (para decidir imagen o vídeo).
  MediaClip? get currentClip {
    final i = editor.clipIndexAt(editor.playheadMs);
    return i < 0 ? null : editor.project.clips[i];
  }

  /// Archivo que se reproduce en la vista previa (proxy si existe).
  String _src(MediaClip c) {
    final px = c.proxyPath;
    return px != null && File(px).existsSync() ? px : c.path;
  }

  String _keyOf(MediaClip c) =>
      '${c.id}|${_src(c)}|${c.speed}|${c.volume}|'
      '${c.rotation}|${c.flipH}|${c.flipV}|${c.fill}|'
      '${editor.project.isMuted('v')}|${colorFilters(c.adjust)}|${c.fx.toJson()}';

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
    await player.setVolume(
      editor.project.isMuted('v')
          ? 0
          : (c.volume * 100).clamp(0, 130).toDouble(),
    );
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
    final fx = c.fx;
    if (fx.angle != 0) {
      final a = '${fx.angle}*PI/180';
      f.add('rotate=a=$a:ow=rotw($a):oh=roth($a):c=black@0');
    }
    if (fx.pixelate > 0) {
      final b = (2 + fx.pixelate * 30).round();
      f.add('scale=w=trunc(iw/$b):h=trunc(ih/$b)');
      f.add('scale=iw*$b:ih*$b:flags=neighbor');
    }
    if (fx.hasZoom) {
      // En la vista previa se muestra el encuadre del inicio del clip.
      f.add('crop=w=iw/${fx.zoom0}:h=ih/${fx.zoom0}'
          ':x=(iw-ow)/2*(1+${fx.px0}):y=(ih-oh)/2*(1+${fx.py0})');
    }
    if (fx.border > 0) {
      f.add('drawbox=x=0:y=0:w=iw:h=ih:t=ih*${fx.border}:'
          'color=0x${(fx.borderColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}');
    }
    if (fx.opacity < 1) {
      f.add('colorchannelmixer=rr=${fx.opacity}:gg=${fx.opacity}:bb=${fx.opacity}');
    }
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
      _syncOverlays(ms, seek: true);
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
        Media(_src(c), start: Duration(milliseconds: srcMs)),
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
    _syncOverlays(ms, seek: true);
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
    if (i < editor.project.clips.length - 1 &&
        t >= editor.project.clipStart(i + 1)) {
      _advance();
      return;
    }
    final nt = t.clamp(0, editor.totalMs).toInt();
    if ((nt - editor.playheadMs).abs() < 15)
      return; // máx ~60 actualizaciones/s
    editor.playheadMs = nt;
    if (++_tick % 4 == 0) {
      _syncAudio(nt);
      _syncOverlays(nt);
    }
  }

  int _tick = 0;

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
      if (local >= c.durationMs - editor.project.overlapAfter(i)) {
        _imageTimer?.cancel();
        _advance();
        return;
      }
      editor.playheadMs = editor.project.clipStart(i) + local;
      _syncAudio(editor.playheadMs);
      _syncOverlays(editor.playheadMs);
    });
  }

  Future<void> pause() async {
    _playing = false;
    _imageTimer?.cancel();
    await player.pause();
    for (final a in _audioPlayers.values) {
      await a.pause();
    }
    for (final o in _overlayPlayers.values) {
      await o.player.pause();
    }
    _audioActive.clear();
    notifyListeners();
  }

  Future<void> toggle() => _playing ? pause() : play();

  /// Salto manual (arrastre del cabezal).
  Future<void> seek(int ms) async {
    // Al arrastrar el cabezal llegan cientos de eventos: se funden en uno,
    // procesando solo el último (evita colas de aperturas de vídeo y lag).
    _pendingSeek = ms;
    editor.playheadMs = ms.clamp(0, math.max(0, editor.totalMs)).toInt();
    if (_seeking) return;
    _seeking = true;
    try {
      while (_pendingSeek != null) {
        final target =
            _pendingSeek!.clamp(0, math.max(0, editor.totalMs)).toInt();
        _pendingSeek = null;
        if (_playing) await pause();
        await syncTo(target);
      }
    } finally {
      _seeking = false;
    }
  }

  /// Arrastre del cabezal: saltos rápidos a fotograma clave para ir a tiempo real.
  Future<void> beginScrub() async {
    // Con proxy (fotograma clave cada 10) el salto a keyframe ya es casi exacto;
    // sin proxy hay que usar saltos exactos o solo se actualizaría en cada GOP.
    final c = currentClip;
    final px = c?.proxyPath;
    final fast = px != null && File(px).existsSync();
    await _setProp('hr-seek', fast ? 'no' : 'yes');
  }

  Future<void> endScrub() async {
    await _setProp('hr-seek', 'yes');
    await seek(editor.playheadMs);
  }

  int? _pendingSeek;
  bool _seeking = false;

  // ---- Audio extra -----------------------------------------------------------

  void _syncAudio(int ms) {
    for (final a in editor.project.audios) {
      final off =
          editor.project.isMuted('a${a.track}') ||
          editor.project.isHidden('a${a.track}');
      final active = !off && ms >= a.startMs && ms < a.endMs;
      final isOn = _audioActive.contains(a.id);
      if (active && _playing) {
        if (!isOn) {
          _audioActive.add(a.id);
          final pl = _audioPlayers.putIfAbsent(a.id, _auxPlayer);
          final srcMs = a.inMs + (ms - a.startMs);
          unawaited(() async {
            await pl.open(
              Media(a.path, start: Duration(milliseconds: srcMs)),
              play: true,
            );
            await pl.setVolume((a.volume * 100).clamp(0, 130).toDouble());
          }());
        } else {
          unawaited(
            _audioPlayers[a.id]?.setVolume(
              (a.volume * 100).clamp(0, 130).toDouble(),
            ),
          );
        }
      } else if (isOn) {
        _audioActive.remove(a.id);
        unawaited(_audioPlayers[a.id]?.pause());
        _releaseAudioLater(a.id);
      }
    }
  }

  void _syncOverlays(int ms, {bool seek = false}) {
    final prev = Set.of(_overlayActive);
    final now = <String>{};
    for (final o in editor.project.overlays) {
      if (editor.project.isHidden('o${o.track}')) continue;
      if (ms < o.startMs || ms >= o.endMs) continue;
      now.add(o.id);
      if (o.kind != ClipKind.video) continue;
      final srcMs = o.inMs + (ms - o.startMs);
      final vol = editor.project.isMuted('o${o.track}')
          ? 0.0
          : (o.volume * 100).clamp(0, 130).toDouble();
      var op = _overlayPlayers[o.id];
      if (op == null) {
        final pl = _auxPlayer();
        op = _OverlayPlayer(
          pl,
          VideoController(
            pl,
            configuration: const VideoControllerConfiguration(
              enableHardwareAcceleration: true,
            ),
          ),
        );
        _overlayPlayers[o.id] = op;
        unawaited(() async {
          await pl.open(
            Media(o.path, start: Duration(milliseconds: srcMs)),
            play: _playing,
          );
          await pl.setVolume(vol);
        }());
      } else {
        unawaited(op.player.setVolume(vol));
        if (seek) {
          unawaited(op.player.seek(Duration(milliseconds: srcMs)));
        } else if (!prev.contains(o.id)) {
          final pl = op.player;
          unawaited(() async {
            await pl.seek(Duration(milliseconds: srcMs));
            if (_playing) await pl.play();
          }());
        } else if (_playing && !op.player.state.playing) {
          unawaited(op.player.play());
        }
      }
    }
    for (final id in prev.difference(now)) {
      unawaited(_overlayPlayers[id]?.player.pause());
      _releaseLater(id);
    }
    final changed = prev.length != now.length || !prev.containsAll(now);
    _overlayActive
      ..clear()
      ..addAll(now);
    if (changed) notifyListeners();
  }

  /// Libera el reproductor de una capa/audio que lleva un rato inactivo
  /// (cada Player de libmpv + textura de GPU cuesta decenas de MB).
  void _releaseLater(String id) {
    Future.delayed(const Duration(seconds: 8), () {
      if (_overlayActive.contains(id)) return;
      final op = _overlayPlayers.remove(id);
      if (op != null) unawaited(op.player.dispose());
    });
  }

  void _releaseAudioLater(String id) {
    Future.delayed(const Duration(seconds: 8), () {
      if (_audioActive.contains(id)) return;
      final pl = _audioPlayers.remove(id);
      if (pl != null) unawaited(pl.dispose());
    });
  }

  @override
  void dispose() {
    for (final o in _overlayPlayers.values) {
      o.player.dispose();
    }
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

class _OverlayPlayer {
  final Player player;
  final VideoController video;
  _OverlayPlayer(this.player, this.video);
}
