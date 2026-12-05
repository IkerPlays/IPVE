import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import '../services/preview_controller.dart';
import '../state/editor_state.dart';
import 'theme.dart';

const double _rulerH = 26;
const double _trackH = 56;
const double _gap = 6;
const double _handleW = 14;
const double _leftPad = 24;

/// Línea de tiempo con pistas de texto, vídeo/imagen y audio.
class Timeline extends StatefulWidget {
  final EditorState editor;
  final PreviewController preview;
  const Timeline({super.key, required this.editor, required this.preview});

  @override
  State<Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<Timeline> {
  final _scroll = ScrollController();
  double _zoomStart = 80;

  EditorState get ed => widget.editor;
  double get pps => ed.pxPerSecond / 1000; // px por ms

  double _msToX(int ms) => _leftPad + ms * pps;
  int _xToMs(double x) => ((x - _leftPad) / pps).round();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scrubTo(double localX) {
    widget.preview.seek(_xToMs(localX));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ed,
      builder: (context, _) {
        final p = ed.project;
        final contentW = _msToX(p.totalMs) + 200;
        final audioEnd = p.audios.fold<int>(0, (m, a) => a.endMs > m ? a.endMs : m);
        final textEnd = p.texts.fold<int>(0, (m, a) => a.endMs > m ? a.endMs : m);
        final w = [contentW, _msToX(audioEnd) + 200, _msToX(textEnd) + 200,
            MediaQuery.sizeOf(context).width].reduce((a, b) => a > b ? a : b);
        const h = _rulerH + _trackH * 3 + _gap * 4;
        return GestureDetector(
          onScaleStart: (_) => _zoomStart = ed.pxPerSecond,
          onScaleUpdate: (d) {
            if (d.pointerCount >= 2) ed.setZoom(_zoomStart * d.scale);
          },
          child: Container(
            color: kPanel,
            child: Stack(
              children: [
                SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: w,
                    height: h,
                    child: Stack(
                      children: [
                        // Ruler + tap/arrastre para mover el cabezal
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          height: _rulerH,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (d) => _scrubTo(d.localPosition.dx),
                            onHorizontalDragUpdate: (d) =>
                                _scrubTo(d.localPosition.dx),
                            child: CustomPaint(
                              painter: _RulerPainter(pps: pps, width: w),
                            ),
                          ),
                        ),
                        // Fondo: deseleccionar al tocar vacío
                        Positioned(
                          left: 0,
                          right: 0,
                          top: _rulerH,
                          bottom: 0,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (d) {
                              ed.clearSelection();
                              _scrubTo(d.localPosition.dx);
                            },
                          ),
                        ),
                        // Pista de texto
                        for (final t in p.texts)
                          _ItemBox(
                            key: ValueKey(t.id),
                            editor: ed,
                            left: _msToX(t.startMs),
                            width: (t.endMs - t.startMs) * pps,
                            top: _rulerH + _gap,
                            color: kTextTrack,
                            selected: ed.selection.id == t.id,
                            label: t.text.replaceAll('\n', ' '),
                            icon: Icons.title,
                            onTap: () => ed.select(SelectionType.text, t.id),
                            onMove: (dMs) {
                              final len = t.endMs - t.startMs;
                              t.startMs = (t.startMs + dMs).clamp(0, 1 << 30);
                              t.endMs = t.startMs + len;
                              ed.touch();
                            },
                            onResizeEnd: (dMs) {
                              t.endMs = (t.endMs + dMs).clamp(t.startMs + 200, 1 << 30);
                              ed.touch();
                            },
                            onResizeStart: (dMs) {
                              t.startMs = (t.startMs + dMs).clamp(0, t.endMs - 200);
                              ed.touch();
                            },
                            onDone: ed.commit,
                          ),
                        // Pista principal
                        for (var i = 0; i < p.clips.length; i++)
                          _ClipBox(
                            key: ValueKey(p.clips[i].id),
                            editor: ed,
                            clip: p.clips[i],
                            left: _msToX(p.clipStart(i)),
                            top: _rulerH + _trackH + _gap * 2,
                            pps: pps,
                            selected: ed.selection.id == p.clips[i].id,
                          ),
                        // Pista de audio
                        for (final a in p.audios)
                          _ItemBox(
                            key: ValueKey(a.id),
                            editor: ed,
                            left: _msToX(a.startMs),
                            width: a.durationMs * pps,
                            top: _rulerH + _trackH * 2 + _gap * 3,
                            color: kAudioTrack,
                            selected: ed.selection.id == a.id,
                            label: a.name,
                            icon: Icons.music_note,
                            onTap: () => ed.select(SelectionType.audio, a.id),
                            onMove: (dMs) {
                              a.startMs = (a.startMs + dMs).clamp(0, 1 << 30);
                              ed.touch();
                            },
                            onResizeEnd: (dMs) {
                              a.outMs = (a.outMs + dMs)
                                  .clamp(a.inMs + 200, a.sourceDurationMs);
                              ed.touch();
                            },
                            onResizeStart: (dMs) {
                              final newIn =
                                  (a.inMs + dMs).clamp(0, a.outMs - 200);
                              final applied = newIn - a.inMs;
                              a.inMs = newIn;
                              a.startMs += applied;
                              ed.touch();
                            },
                            onDone: ed.commit,
                          ),
                        // Cabezal
                        ValueListenableBuilder<int>(
                          valueListenable: ed.playhead,
                          builder: (_, ms, _) => Positioned(
                            left: _msToX(ms) - 1,
                            top: 0,
                            bottom: 0,
                            child: IgnorePointer(
                              child: Container(width: 2, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RulerPainter extends CustomPainter {
  final double pps;
  final double width;
  _RulerPainter({required this.pps, required this.width});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF12131A));
    // Paso de marcas según zoom.
    final steps = [100, 250, 500, 1000, 2000, 5000, 10000, 30000, 60000];
    var step = steps.last;
    for (final s in steps) {
      if (s * pps >= 60) {
        step = s;
        break;
      }
    }
    final paint = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1;
    for (var ms = 0; _leftPad + ms * pps < size.width; ms += step) {
      final x = _leftPad + ms * pps;
      canvas.drawLine(Offset(x, size.height - 8), Offset(x, size.height), paint);
      final tp = TextPainter(
        text: TextSpan(
            text: formatMs(ms),
            style: const TextStyle(fontSize: 10, color: Colors.white54)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 3, 4));
    }
  }

  @override
  bool shouldRepaint(_RulerPainter old) => old.pps != pps || old.width != width;
}

/// MediaClip de la pista principal con miniatura y tiradores de recorte.
class _ClipBox extends StatelessWidget {
  final EditorState editor;
  final MediaClip clip;
  final double left;
  final double top;
  final double pps;
  final bool selected;
  const _ClipBox({
    super.key,
    required this.editor,
    required this.clip,
    required this.left,
    required this.top,
    required this.pps,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) {
    final width = clip.durationMs * pps;
    return Positioned(
      left: left,
      top: top,
      width: width,
      height: _trackH,
      child: GestureDetector(
        onTap: () {
          editor.select(SelectionType.clip, clip.id);
        },
        child: Container(
          decoration: BoxDecoration(
            color: kVideoTrack,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
                color: selected ? kAccent : Colors.white12, width: selected ? 2 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (clip.thumbPath != null && File(clip.thumbPath!).existsSync())
                Opacity(
                  opacity: 0.55,
                  child: Image.file(File(clip.thumbPath!),
                      fit: BoxFit.cover,
                      repeat: ImageRepeat.repeatX,
                      alignment: Alignment.centerLeft,
                      height: _trackH),
                ),
              Positioned(
                left: _handleW + 4,
                top: 4,
                right: _handleW,
                child: Text(
                  '${clip.name}${clip.speed != 1 ? '  ×${clip.speed}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 11,
                      color: Colors.white,
                      shadows: [Shadow(blurRadius: 3)]),
                ),
              ),
              if (selected) ...[
                _Handle(
                  alignLeft: true,
                  onDrag: (dx) {
                    final dMs = (dx / pps * clip.speed).round();
                    editor.trimClip(clip, inMs: clip.inMs + dMs);
                  },
                  onDone: editor.commit,
                ),
                _Handle(
                  alignLeft: false,
                  onDrag: (dx) {
                    final dMs = (dx / pps * clip.speed).round();
                    editor.trimClip(clip, outMs: clip.outMs + dMs);
                  },
                  onDone: editor.commit,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Handle extends StatelessWidget {
  final bool alignLeft;
  final void Function(double dx) onDrag;
  final VoidCallback onDone;
  const _Handle({required this.alignLeft, required this.onDrag, required this.onDone});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: alignLeft ? 0 : null,
      right: alignLeft ? null : 0,
      top: 0,
      bottom: 0,
      width: _handleW,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
        onHorizontalDragEnd: (_) => onDone(),
        child: Container(
          decoration: BoxDecoration(
            color: kAccent,
            borderRadius: BorderRadius.horizontal(
              left: Radius.circular(alignLeft ? 5 : 0),
              right: Radius.circular(alignLeft ? 0 : 5),
            ),
          ),
          child: const Icon(Icons.drag_indicator, size: 12, color: Colors.black),
        ),
      ),
    );
  }
}

/// Elemento libre (texto o audio) arrastrable y redimensionable.
class _ItemBox extends StatelessWidget {
  final EditorState editor;
  final double left;
  final double width;
  final double top;
  final Color color;
  final bool selected;
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final void Function(int dMs) onMove;
  final void Function(int dMs) onResizeStart;
  final void Function(int dMs) onResizeEnd;
  final VoidCallback onDone;

  const _ItemBox({
    super.key,
    required this.editor,
    required this.left,
    required this.width,
    required this.top,
    required this.color,
    required this.selected,
    required this.label,
    required this.icon,
    required this.onTap,
    required this.onMove,
    required this.onResizeStart,
    required this.onResizeEnd,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context) {
    final pps = editor.pxPerSecond / 1000;
    return Positioned(
      left: left,
      top: top,
      width: width.clamp(24, 1e7),
      height: _trackH,
      child: GestureDetector(
        onTap: onTap,
        onHorizontalDragUpdate: (d) {
          if (!selected) onTap();
          onMove((d.delta.dx / pps).round());
        },
        onHorizontalDragEnd: (_) => onDone(),
        child: Container(
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
                color: selected ? kAccent : Colors.white12, width: selected ? 2 : 1),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Stack(
            children: [
              Row(children: [
                Icon(icon, size: 14, color: Colors.white70),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11)),
                ),
              ]),
              if (selected) ...[
                Positioned(
                  left: -6,
                  top: -4,
                  bottom: -4,
                  width: _handleW,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragUpdate: (d) =>
                        onResizeStart((d.delta.dx / pps).round()),
                    onHorizontalDragEnd: (_) => onDone(),
                    child: Container(color: kAccent),
                  ),
                ),
                Positioned(
                  right: -6,
                  top: -4,
                  bottom: -4,
                  width: _handleW,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragUpdate: (d) =>
                        onResizeEnd((d.delta.dx / pps).round()),
                    onHorizontalDragEnd: (_) => onDone(),
                    child: Container(color: kAccent),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
