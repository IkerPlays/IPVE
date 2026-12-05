import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import '../services/preview_controller.dart';
import '../state/editor_state.dart';
import 'theme.dart';

const double _rulerH = 28;
const double _rowH = 54;
const double _gap = 4;
const double _handleW = 14;
const double _pad = 12;
const double _headerW = 92;

const kOverlayColor = Color(0xFF6B3FA0);

/// Línea de tiempo multipista: texto, capas (PiP), vídeo principal y audio.
class Timeline extends StatefulWidget {
  final EditorState editor;
  final PreviewController preview;
  final void Function(Marker m) onMarkerTap;
  final void Function(int clipIndex) onTransitionTap;
  const Timeline({
    super.key,
    required this.editor,
    required this.preview,
    required this.onMarkerTap,
    required this.onTransitionTap,
  });

  @override
  State<Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<Timeline> {
  final _hScroll = ScrollController();
  double _zoomStart = 80;

  // Reordenación de clips por arrastre
  String? _dragId;
  double _dragDx = 0;

  EditorState get ed => widget.editor;
  double get pps => ed.pxPerSecond / 1000;
  double _x(int ms) => _pad + ms * pps;
  int _ms(double x) => ((x - _pad) / pps).round();

  @override
  void initState() {
    super.initState();
    ed.playhead.addListener(_follow);
  }

  @override
  void dispose() {
    ed.playhead.removeListener(_follow);
    _hScroll.dispose();
    super.dispose();
  }

  /// Mantiene el cabezal visible mientras se reproduce.
  void _follow() {
    if (!widget.preview.playing || !_hScroll.hasClients) return;
    final x = _x(ed.playheadMs);
    final off = _hScroll.offset;
    final vw = _hScroll.position.viewportDimension;
    if (x > off + vw - 40 || x < off) {
      _hScroll.jumpTo(
        (x - 80).clamp(0, _hScroll.position.maxScrollExtent).toDouble(),
      );
    }
  }

  void _scrub(double localX) => widget.preview.seek(_ms(localX));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ed,
      builder: (context, _) {
        final p = ed.project;
        final ovN = p.overlayTrackCount;
        final auN = p.audioTrackCount;
        // Filas de arriba a abajo
        final rows = <String>[
          'text',
          for (var i = ovN - 1; i >= 0; i--) 'o$i',
          'v',
          for (var i = 0; i < auN; i++) 'a$i',
        ];
        double rowTop(String id) =>
            _rulerH + _gap + rows.indexOf(id) * (_rowH + _gap);
        final contentH = _rulerH + _gap + rows.length * (_rowH + _gap);

        var endMs = p.totalMs;
        for (final t in p.texts) {
          endMs = endMs > t.endMs ? endMs : t.endMs;
        }
        for (final a in p.audios) {
          endMs = endMs > a.endMs ? endMs : a.endMs;
        }
        for (final o in p.overlays) {
          endMs = endMs > o.endMs ? endMs : o.endMs;
        }
        final viewW = MediaQuery.sizeOf(context).width - _headerW;
        final w = (_x(endMs) + 240) > viewW ? _x(endMs) + 240 : viewW;

        return Listener(
          onPointerSignal: (e) {
            if (e is PointerScrollEvent &&
                HardwareKeyboard.instance.isControlPressed) {
              ed.setZoom(
                ed.pxPerSecond * (e.scrollDelta.dy < 0 ? 1.15 : 1 / 1.15),
              );
            }
          },
          child: GestureDetector(
            onScaleStart: (_) => _zoomStart = ed.pxPerSecond,
            onScaleUpdate: (d) {
              if (d.pointerCount >= 2) ed.setZoom(_zoomStart * d.scale);
            },
            child: Container(
              color: kPanel,
              child: SingleChildScrollView(
                child: SizedBox(
                  height: contentH,
                  child: Row(
                    children: [
                      _headers(rows, rowTop),
                      Expanded(
                        child: SingleChildScrollView(
                          controller: _hScroll,
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: w,
                            height: contentH,
                            child: _content(p, w, rows, rowTop),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ---- Cabeceras de pista ------------------------------------------------

  Widget _headers(List<String> rows, double Function(String) rowTop) {
    final p = ed.project;
    return SizedBox(
      width: _headerW,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: _rulerH,
            child: Container(
              color: const Color(0xFF12131A),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: 8),
              child: IconButton(
                tooltip: ed.snapEnabled ? 'Imán activado' : 'Imán desactivado',
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                icon: Icon(
                  Icons.align_horizontal_center,
                  color: ed.snapEnabled ? kAccent : Colors.white38,
                ),
                onPressed: () {
                  ed.snapEnabled = !ed.snapEnabled;
                  ed.touch();
                },
              ),
            ),
          ),
          for (final id in rows)
            Positioned(
              left: 0,
              right: 0,
              top: rowTop(id),
              height: _rowH,
              child: _TrackHeader(
                name: p.trackName(id),
                muted: p.isMuted(id),
                locked: p.isLocked(id),
                hidden: p.isHidden(id),
                canMute: id != 'text',
                canHide: id != 'v' && !id.startsWith('a'),
                onMute: () => ed.toggleTrack(id, mute: true),
                onLock: () => ed.toggleTrack(id, lock: true),
                onHide: () => ed.toggleTrack(id, hide: true),
                onRename: () async {
                  final ctl = TextEditingController(text: p.trackName(id));
                  final n = await showDialog<String>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Nombre de la pista'),
                      content: TextField(controller: ctl, autofocus: true),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Cancelar'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, ctl.text),
                          child: const Text('Aceptar'),
                        ),
                      ],
                    ),
                  );
                  if (n != null) ed.renameTrack(id, n.trim());
                },
              ),
            ),
        ],
      ),
    );
  }

  // ---- Contenido ----------------------------------------------------------

  Widget _content(
    Project p,
    double w,
    List<String> rows,
    double Function(String) rowTop,
  ) {
    return Stack(
      children: [
        RepaintBoundary(
          child: Stack(
            children: [
        // Fondo de filas
        for (final id in rows)
          Positioned(
            left: 0,
            right: 0,
            top: rowTop(id) - _gap / 2,
            height: _rowH + _gap,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: p.isHidden(id) ? Colors.black26 : Colors.transparent,
                border: const Border(bottom: BorderSide(color: Colors.white10)),
              ),
            ),
          ),
        // Tocar vacío: deselecciona y mueve el cabezal
        Positioned.fill(
          top: _rulerH,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) {
              ed.clearSelection();
              _scrub(d.localPosition.dx);
            },
          ),
        ),
        // Regla + marcadores
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: _rulerH,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _scrub(d.localPosition.dx),
            onHorizontalDragStart: (_) => widget.preview.beginScrub(),
            onHorizontalDragUpdate: (d) => _scrub(d.localPosition.dx),
            onHorizontalDragEnd: (_) => widget.preview.endScrub(),
            child: CustomPaint(
              painter: _RulerPainter(pps: pps, width: w, fps: p.fps),
            ),
          ),
        ),
        for (final m in p.markers)
          Positioned(
            left: _x(m.ms) - 7,
            top: 2,
            child: GestureDetector(
              onTap: () => widget.onMarkerTap(m),
              child: Tooltip(
                message: m.name.isEmpty ? 'Marcador' : m.name,
                child: Icon(Icons.flag, size: 18, color: Color(m.color)),
              ),
            ),
          ),

        // Texto
        for (final t in p.texts)
          _ItemBox(
            key: ValueKey(t.id),
            editor: ed,
            id: t.id,
            left: _x(t.startMs),
            width: (t.endMs - t.startMs) * pps,
            top: rowTop('text'),
            color: kTextTrack,
            hidden: p.isHidden('text'),
            locked: p.isLocked('text'),
            selected: ed.selection.id == t.id,
            label: t.text.replaceAll('\n', ' '),
            icon: Icons.title,
            getStart: () => t.startMs,
            getEnd: () => t.endMs,
            setRange: (s, e) {
              t.startMs = s;
              t.endMs = e;
            },
            onTap: () => ed.select(SelectionType.text, t.id),
            minLen: 200,
          ),

        // Capas
        for (final o in p.overlays)
          _ItemBox(
            key: ValueKey(o.id),
            editor: ed,
            id: o.id,
            left: _x(o.startMs),
            width: o.durationMs * pps,
            top: rowTop('o${o.track}'),
            color: kOverlayColor,
            hidden: p.isHidden('o${o.track}'),
            locked: p.isLocked('o${o.track}'),
            selected: ed.selection.id == o.id,
            label: o.name,
            icon: Icons.layers,
            thumb: o.thumbPath,
            getStart: () => o.startMs,
            getEnd: () => o.endMs,
            setRange: (s, e) {
              final dIn = s - o.startMs;
              o.startMs = s;
              if (dIn != 0 && s != o.endMs) {
                o.inMs = (o.inMs + dIn).clamp(0, o.outMs - 100).toInt();
              }
              final newLen = e - s;
              if (o.kind == ClipKind.video) {
                o.outMs = (o.inMs + newLen)
                    .clamp(o.inMs + 100, o.sourceDurationMs)
                    .toInt();
              } else {
                o.outMs = o.inMs + newLen;
              }
            },
            onTap: () => ed.select(SelectionType.overlay, o.id),
            minLen: 200,
            // Las capas de vídeo no se pueden alargar más que su fuente.
            maxLen: o.kind == ClipKind.video ? o.sourceDurationMs : null,
          ),

        // Pista principal
        for (var i = 0; i < p.clips.length; i++) _clipBox(p, i, rowTop('v')),
        // Botones de transición
        for (var i = 0; i < p.clips.length - 1; i++)
          Positioned(
            left: _x(p.clipStart(i + 1)) - 11,
            top: rowTop('v') + _rowH / 2 - 11,
            child: GestureDetector(
              onTap: () => widget.onTransitionTap(i),
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: p.clips[i].transition == 'none'
                      ? Colors.black54
                      : kAccent2,
                  border: Border.all(color: Colors.white54),
                ),
                child: const Icon(Icons.swap_horiz, size: 14),
              ),
            ),
          ),

        // Audio
        for (final a in p.audios)
          _ItemBox(
            key: ValueKey(a.id),
            editor: ed,
            id: a.id,
            left: _x(a.startMs),
            width: a.durationMs * pps,
            top: rowTop('a${a.track}'),
            color: kAudioTrack,
            hidden: p.isHidden('a${a.track}'),
            muted: p.isMuted('a${a.track}'),
            locked: p.isLocked('a${a.track}'),
            selected: ed.selection.id == a.id,
            label: a.name,
            icon: Icons.music_note,
            wave: a.wavePath,
            waveIn: a.inMs / a.sourceDurationMs,
            waveOut: a.outMs / a.sourceDurationMs,
            getStart: () => a.startMs,
            getEnd: () => a.endMs,
            setRange: (s, e) {
              final dIn = s - a.startMs;
              a.startMs = s;
              if (dIn != 0)
                a.inMs = (a.inMs + dIn).clamp(0, a.outMs - 100).toInt();
              a.outMs = (a.inMs + (e - s))
                  .clamp(a.inMs + 100, a.sourceDurationMs)
                  .toInt();
            },
            onTap: () => ed.select(SelectionType.audio, a.id),
            minLen: 200,
            maxLen: a.sourceDurationMs,
          ),

            ],
          ),
        ),
        // Cabezal
        ValueListenableBuilder<int>(
          valueListenable: ed.playhead,
          builder: (_, ms, _) => Positioned(
            left: _x(ms) - 11,
            top: 0,
            bottom: 0,
            width: 22,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: (_) => widget.preview.beginScrub(),
              onHorizontalDragUpdate: (d) =>
                  widget.preview.seek(ed.playheadMs + (d.delta.dx / pps).round()),
              onHorizontalDragEnd: (_) => widget.preview.endScrub(),
              child: Center(
                child: Stack(
                  alignment: Alignment.topCenter,
                  children: [
                    Container(width: 2, color: Colors.white),
                    Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: kAccent,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _clipBox(Project p, int i, double top) {
    final c = p.clips[i];
    final start = p.clipStart(i);
    final dragging = _dragId == c.id;
    return Positioned(
      key: ValueKey(c.id),
      left: _x(start) + (dragging ? _dragDx : 0),
      top: top - (dragging ? 4 : 0),
      width: c.durationMs * pps,
      height: _rowH,
      child: RepaintBoundary(
        child: _ClipBox(
          editor: ed,
          clip: c,
          index: i,
          pps: pps,
          selected: ed.selection.id == c.id || ed.multi.contains(c.id),
          locked: p.isLocked('v'),
          dragging: dragging,
          onDragStart: () => setState(() {
            _dragId = c.id;
            _dragDx = 0;
          }),
          onDragUpdate: (dx) => setState(() => _dragDx = dx),
          onDragEnd: () {
            // Posición destino según el centro del clip arrastrado.
            final center = _x(start) + _dragDx + c.durationMs * pps / 2;
            var target = i;
            final others = <int>[
              for (var k = 0; k < p.clips.length; k++)
                if (k != i) k,
            ];
            var pos = 0;
            for (final k in others) {
              final mid = _x(p.clipStart(k)) + p.clips[k].durationMs * pps / 2;
              if (center > mid) pos++;
            }
            target = pos;
            setState(() {
              _dragId = null;
              _dragDx = 0;
            });
            ed.reorderClip(i, target);
          },
        ),
      ),
    );
  }
}

class _TrackHeader extends StatelessWidget {
  final String name;
  final bool muted, locked, hidden, canMute, canHide;
  final VoidCallback onMute, onLock, onHide, onRename;
  const _TrackHeader({
    required this.name,
    required this.muted,
    required this.locked,
    required this.hidden,
    required this.canMute,
    required this.canHide,
    required this.onMute,
    required this.onLock,
    required this.onHide,
    required this.onRename,
  });

  @override
  Widget build(BuildContext context) {
    Widget btn(IconData i, bool on, VoidCallback f, String tip) => Tooltip(
      message: tip,
      child: InkWell(
        onTap: f,
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Icon(i, size: 15, color: on ? kAccent : Colors.white38),
        ),
      ),
    );
    return Container(
      color: kPanelHi,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: onRename,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ),
          const Spacer(),
          Row(
            children: [
              if (canMute)
                btn(
                  muted ? Icons.volume_off : Icons.volume_up,
                  muted,
                  onMute,
                  'Silenciar',
                ),
              btn(
                locked ? Icons.lock : Icons.lock_open,
                locked,
                onLock,
                'Bloquear',
              ),
              if (canHide)
                btn(
                  hidden ? Icons.visibility_off : Icons.visibility,
                  hidden,
                  onHide,
                  'Ocultar',
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  final double pps;
  final double width;
  final int fps;
  _RulerPainter({required this.pps, required this.width, required this.fps});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF12131A),
    );
    final steps = [
      100,
      250,
      500,
      1000,
      2000,
      5000,
      10000,
      30000,
      60000,
      300000,
    ];
    var step = steps.last;
    for (final s in steps) {
      if (s * pps >= 70) {
        step = s;
        break;
      }
    }
    final paint = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1;
    for (var ms = 0; _pad + ms * pps < size.width; ms += step) {
      final x = _pad + ms * pps;
      canvas.drawLine(
        Offset(x, size.height - 8),
        Offset(x, size.height),
        paint,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: formatMs(ms),
          style: const TextStyle(fontSize: 10, color: Colors.white54),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 3, size.height - 20));
    }
  }

  @override
  bool shouldRepaint(_RulerPainter old) =>
      old.pps != pps || old.width != width || old.fps != fps;
}

/// Clip de la pista principal: tira de miniaturas, tiradores de recorte,
/// arrastre largo para reordenar.
class _ClipBox extends StatefulWidget {
  final EditorState editor;
  final MediaClip clip;
  final int index;
  final double pps;
  final bool selected;
  final bool locked;
  final bool dragging;
  final VoidCallback onDragStart;
  final void Function(double dx) onDragUpdate;
  final VoidCallback onDragEnd;
  const _ClipBox({
    required this.editor,
    required this.clip,
    required this.index,
    required this.pps,
    required this.selected,
    required this.locked,
    required this.dragging,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  @override
  State<_ClipBox> createState() => _ClipBoxState();
}

class _ClipBoxState extends State<_ClipBox> {
  // Valores al empezar a arrastrar un tirador
  int _startIn = 0, _startOut = 0;

  EditorState get ed => widget.editor;
  MediaClip get clip => widget.clip;

  Widget _tiles(double width) {
    final strip = clip.strip;
    if (strip.isEmpty) {
      if (clip.thumbPath != null && File(clip.thumbPath!).existsSync()) {
        return Opacity(
          opacity: 0.6,
          child: Image.file(
            File(clip.thumbPath!),
            fit: BoxFit.cover,
            repeat: ImageRepeat.repeatX,
            alignment: Alignment.centerLeft,
            cacheHeight: 96,
            height: _rowH,
          ),
        );
      }
      return const SizedBox();
    }
    final tileW = (_rowH * 16 / 9).clamp(40.0, 400.0).toDouble();
    var n = (width / tileW).ceil().clamp(1, 30).toInt();
    final w = width / n;
    final srcLen = clip.sourceDurationMs == 0 ? 1 : clip.sourceDurationMs;
    return Opacity(
      opacity: 1,
      child: Row(
        children: [
          for (var k = 0; k < n; k++)
            SizedBox(
              width: w,
              height: _rowH,
              child: Builder(
                builder: (_) {
                  final frac = (k + 0.5) / n;
                  final t = clip.inMs + (clip.outMs - clip.inMs) * frac;
                  final idx = (t / srcLen * strip.length)
                      .floor()
                      .clamp(0, strip.length - 1)
                      .toInt();
                  return Image.file(
                    File(strip[idx]),
                    fit: BoxFit.cover,
                    cacheHeight: 96,
                    filterQuality: FilterQuality.low,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox(),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = clip.durationMs * widget.pps;
    final ov = ed.project.overlapAfter(widget.index);
    return GestureDetector(
      onTap: () => ed.select(SelectionType.clip, clip.id),
      onLongPressStart: widget.locked ? null : (_) => widget.onDragStart(),
      onLongPressMoveUpdate: widget.locked
          ? null
          : (d) => widget.onDragUpdate(d.localOffsetFromOrigin.dx),
      onLongPressEnd: widget.locked ? null : (_) => widget.onDragEnd(),
      child: Container(
        decoration: BoxDecoration(
          color: kVideoTrack,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: widget.selected ? Colors.white : Colors.white12,
            width: widget.selected ? 2 : 1,
          ),
          boxShadow: widget.dragging
              ? const [BoxShadow(color: Colors.black54, blurRadius: 10)]
              : null,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(child: _tiles(width)),
            if (clip.hasAudio && ed.project.isMuted('v'))
              const Positioned(
                right: 18,
                bottom: 3,
                child: Icon(Icons.volume_off, size: 14),
              ),
            Positioned(
              left: _handleW + 4,
              top: 4,
              right: _handleW,
              child: Text(
                '${clip.name}${clip.speed != 1 ? '  ×${clip.speed}' : ''}'
                '${ov > 0 ? '  ⇄' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: Colors.white,
                  shadows: [Shadow(blurRadius: 3)],
                ),
              ),
            ),
            if (widget.selected && !widget.locked) ...[
              _handle(true),
              _handle(false),
            ],
          ],
        ),
      ),
    );
  }

  Widget _handle(bool left) {
    return Positioned(
      left: left ? 0 : null,
      right: left ? null : 0,
      top: 0,
      bottom: 0,
      width: _handleW,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) {
          _startIn = clip.inMs;
          _startOut = clip.outMs;
        },
        onHorizontalDragUpdate: (d) {
          // Desplazamiento total aproximado desde el inicio del arrastre.
          final dMs = (d.delta.dx / widget.pps * clip.speed).round();
          if (left) {
            ed.trimClip(clip, inMs: clip.inMs + dMs);
          } else {
            // Imán del borde derecho a puntos de enganche
            final start = ed.project.clipStart(widget.index);
            var newOut = clip.outMs + dMs;
            final edge = start + ((newOut - clip.inMs) / clip.speed).round();
            final snapped = ed.snap(edge, excludeId: clip.id);
            if (snapped != edge) {
              newOut = clip.inMs + ((snapped - start) * clip.speed).round();
            }
            ed.trimClip(clip, outMs: newOut);
          }
        },
        onHorizontalDragEnd: (_) {
          if (_startIn != clip.inMs || _startOut != clip.outMs) {
            ed.commit(label: 'Recortar clip');
          }
        },
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.horizontal(
              left: Radius.circular(left ? 5 : 0),
              right: Radius.circular(left ? 0 : 5),
            ),
          ),
          child: const Icon(
            Icons.drag_indicator,
            size: 12,
            color: Colors.black,
          ),
        ),
      ),
    );
  }
}

/// Elemento libre (texto, capa o audio): se arrastra, se recorta por los
/// extremos y se engancha (imán) a cortes, cabezal y marcadores.
class _ItemBox extends StatefulWidget {
  final EditorState editor;
  final String id;
  final double left;
  final double width;
  final double top;
  final Color color;
  final bool selected;
  final bool hidden;
  final bool muted;
  final bool locked;
  final String label;
  final IconData icon;
  final String? thumb;
  final String? wave;
  final double waveIn;
  final double waveOut;
  final int Function() getStart;
  final int Function() getEnd;
  final void Function(int start, int end) setRange;
  final VoidCallback onTap;
  final int minLen;
  final int? maxLen;

  const _ItemBox({
    super.key,
    required this.editor,
    required this.id,
    required this.left,
    required this.width,
    required this.top,
    required this.color,
    required this.selected,
    required this.label,
    required this.icon,
    required this.getStart,
    required this.getEnd,
    required this.setRange,
    required this.onTap,
    required this.minLen,
    this.maxLen,
    this.hidden = false,
    this.muted = false,
    this.locked = false,
    this.thumb,
    this.wave,
    this.waveIn = 0,
    this.waveOut = 1,
  });

  @override
  State<_ItemBox> createState() => _ItemBoxState();
}

class _ItemBoxState extends State<_ItemBox> {
  int _s0 = 0, _e0 = 0;
  double _acc = 0;

  EditorState get ed => widget.editor;
  double get pps => ed.pxPerSecond / 1000;

  void _begin() {
    _s0 = widget.getStart();
    _e0 = widget.getEnd();
    _acc = 0;
  }

  void _move(double dx) {
    _acc += dx;
    final len = _e0 - _s0;
    var s = (_s0 + _acc / pps).round().clamp(0, 1 << 30).toInt();
    // Imán por ambos bordes
    final a = ed.snap(s, excludeId: widget.id);
    final b = ed.snap(s + len, excludeId: widget.id) - len;
    if (a != s) {
      s = a;
    } else if (b != s) {
      s = b;
    }
    widget.setRange(s.clamp(0, 1 << 30).toInt(), s + len);
    ed.touch();
  }

  void _resize(double dx, bool startEdge) {
    _acc += dx;
    var s = _s0, e = _e0;
    if (startEdge) {
      s = ed.snap((_s0 + _acc / pps).round(), excludeId: widget.id);
      s = s.clamp(0, e - widget.minLen).toInt();
      if (widget.maxLen != null) s = s.clamp(e - widget.maxLen!, e).toInt();
    } else {
      e = ed.snap((_e0 + _acc / pps).round(), excludeId: widget.id);
      e = e.clamp(s + widget.minLen, 1 << 30).toInt();
      if (widget.maxLen != null)
        e = e.clamp(s + widget.minLen, s + widget.maxLen!).toInt();
    }
    widget.setRange(s, e);
    ed.touch();
  }

  Widget _background(double w) {
    if (widget.wave != null && File(widget.wave!).existsSync()) {
      final span = (widget.waveOut - widget.waveIn).clamp(0.001, 1.0);
      final full = w / span;
      return ClipRect(
        child: Stack(
          children: [
            Positioned(
              left: -widget.waveIn * full,
              width: full,
              top: 2,
              bottom: 2,
              child: Image.file(
                File(widget.wave!),
                fit: BoxFit.fill,
                cacheWidth: 1600,
                filterQuality: FilterQuality.low,
                opacity: const AlwaysStoppedAnimation(0.8),
              ),
            ),
          ],
        ),
      );
    }
    if (widget.thumb != null && File(widget.thumb!).existsSync()) {
      return Opacity(
        opacity: 0.5,
        child: Image.file(
          File(widget.thumb!),
          fit: BoxFit.cover,
          repeat: ImageRepeat.repeatX,
          cacheHeight: 96,
          height: _rowH,
        ),
      );
    }
    return const SizedBox();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.width.clamp(24, 1e7).toDouble();
    return Positioned(
      left: widget.left,
      top: widget.top,
      width: w,
      height: _rowH,
      child: Opacity(
        opacity: widget.hidden ? 0.35 : 1,
        child: GestureDetector(
          onTap: widget.onTap,
          onHorizontalDragStart: widget.locked
              ? null
              : (_) {
                  if (!widget.selected) widget.onTap();
                  _begin();
                },
          onHorizontalDragUpdate: widget.locked
              ? null
              : (d) => _move(d.delta.dx),
          onHorizontalDragEnd: widget.locked
              ? null
              : (_) => ed.commit(label: 'Mover elemento'),
          child: Container(
            decoration: BoxDecoration(
              color: widget.color,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: widget.selected ? Colors.white : Colors.white12,
                width: widget.selected ? 2 : 1,
              ),
            ),
            clipBehavior: Clip.none,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: _background(w),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        widget.muted ? Icons.volume_off : widget.icon,
                        size: 14,
                        color: Colors.white70,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          widget.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            shadows: [Shadow(blurRadius: 3)],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.selected && !widget.locked) ...[
                  _edge(true),
                  _edge(false),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _edge(bool start) => Positioned(
    left: start ? -6 : null,
    right: start ? null : -6,
    top: -3,
    bottom: -3,
    width: _handleW,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => _begin(),
      onHorizontalDragUpdate: (d) => _resize(d.delta.dx, start),
      onHorizontalDragEnd: (_) => ed.commit(label: 'Recortar elemento'),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    ),
  );
}
