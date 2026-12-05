import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/keyframes.dart';
import '../models/project.dart';
import '../services/fonts.dart';
import '../services/preview_controller.dart';
import 'theme.dart';
import '../state/editor_state.dart';

/// Vista previa con el aspecto del proyecto, imágenes y textos superpuestos.
class PreviewPanel extends StatelessWidget {
  final EditorState editor;
  final PreviewController preview;
  const PreviewPanel({super.key, required this.editor, required this.preview});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: AspectRatio(
        aspectRatio: editor.project.aspect,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            color: Colors.black,
            child: LayoutBuilder(
              builder: (context, box) {
                return ValueListenableBuilder<int>(
                  valueListenable: editor.playhead,
                  builder: (context, ms, _) {
                    final clip = preview.currentClip;
                    final isImage = clip?.kind == ClipKind.image;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        if (clip == null)
                          const Center(
                            child: Text(
                              'Añade vídeos o fotos',
                              style: TextStyle(color: Colors.white38),
                            ),
                          )
                        else if (isImage)
                          Image.file(
                            File(clip.path),
                            cacheWidth: 1920,
                            fit: clip.fill ? BoxFit.cover : BoxFit.contain,
                            errorBuilder: (_, _, _) => const SizedBox(),
                          )
                        else
                          RepaintBoundary(
                            child: Video(
                              controller: preview.video,
                              controls: NoVideoControls,
                              fit: clip.fill ? BoxFit.cover : BoxFit.contain,
                              fill: Colors.black,
                              filterQuality: FilterQuality.low,
                            ),
                          ),
                        for (final o in editor.project.overlays)
                          if (!editor.project.isHidden('o${o.track}') &&
                              ms >= o.startMs &&
                              ms < o.endMs)
                            _OverlayView(
                              item: o,
                              size: box.biggest,
                              preview: preview,
                              ms: ms,
                            ),
                        for (final t in editor.project.texts)
                          if (!editor.project.isHidden('text') &&
                              ms >= t.startMs &&
                              ms < t.endMs)
                            _TextOverlay(item: t, size: box.biggest, ms: ms, editor: editor),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _OverlayView extends StatelessWidget {
  final OverlayItem item;
  final Size size;
  final PreviewController preview;
  final int ms;
  const _OverlayView({
    required this.item,
    required this.size,
    required this.preview,
    required this.ms,
  });

  @override
  Widget build(BuildContext context) {
    final w = size.width * item.valueAt(KeyProp.scale, ms);
    final vc = item.kind == ClipKind.video
        ? preview.overlayVideo(item.id)
        : null;
    final Widget content = item.kind == ClipKind.image
        ? Image.file(File(item.path), fit: BoxFit.contain, cacheWidth: 1280)
        : vc != null
        ? Video(
            controller: vc,
            controls: NoVideoControls,
            fill: Colors.transparent,
          )
        : const SizedBox();
    return Positioned(
      left: size.width * item.valueAt(KeyProp.x, ms),
      top: size.height * item.valueAt(KeyProp.y, ms),
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: Opacity(
          opacity: item.valueAt(KeyProp.opacity, ms).clamp(0.0, 1.0),
          child: SizedBox(
            width: w,
            child: item.kind == ClipKind.video
                ? AspectRatio(aspectRatio: 16 / 9, child: content)
                : content,
          ),
        ),
      ),
    );
  }
}

class _TextOverlay extends StatefulWidget {
  final TextItem item;
  final Size size;
  final int ms;
  final EditorState editor;
  const _TextOverlay({
    required this.item,
    required this.size,
    required this.ms,
    required this.editor,
  });

  @override
  State<_TextOverlay> createState() => _TextOverlayState();
}

class _TextOverlayState extends State<_TextOverlay> {
  double _startSize = 0;

  @override
  void initState() {
    super.initState();
    _ensureFont();
  }

  @override
  void didUpdateWidget(_TextOverlay old) {
    super.didUpdateWidget(old);
    if (old.item.font != widget.item.font) _ensureFont();
  }

  void _ensureFont() {
    final f = widget.item.font;
    if (f.isNotEmpty && !fontCatalog.containsKey(f)) {
      loadCustomFont(f).then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item, size = widget.size, ms = widget.ms;
    final fs = size.height * item.size;
    final selected = widget.editor.selection.id == item.id;
    final rel = ms - item.startMs;
    final left = item.endMs - ms;
    double ease(double v) => v.clamp(0.0, 1.0).toDouble();
    final pin = ease(rel / item.animMs), pout = ease(left / item.animMs);
    var opacity = 1.0;
    var dy = 0.0;
    if (item.animIn == 'fade') opacity *= pin;
    if (item.animOut == 'fade') opacity *= pout;
    if (item.animIn == 'slide') dy += (1 - pin) * fs * 1.2;
    if (item.animOut == 'slide') dy += (1 - pout) * fs * 1.2;
    var text = item.text;
    if (item.kind == 'counter') {
      final sec = (rel / 1000).floor().clamp(0, 99 * 60);
      text =
          '${(sec ~/ 60).toString().padLeft(2, '0')}:${(sec % 60).toString().padLeft(2, '0')}';
    }
    if (item.animIn == 'type') {
      final n = (text.length * ease(rel / (item.animMs * 2))).round();
      text = text.substring(0, n);
    }
    var top = size.height * item.y + dy;
    if (item.animIn == 'scroll') {
      top = size.height - (size.height + fs * 3) * ease(rel / (item.endMs - item.startMs));
    }

    Widget child;
    if (item.kind == 'bar') {
      final bw = size.width * item.barW, bh = size.height * item.barH;
      child = SizedBox(
        width: bw,
        height: bh,
        child: Stack(children: [
          Container(color: Colors.white24),
          FractionallySizedBox(
            widthFactor: ease(rel / (item.endMs - item.startMs)),
            child: Container(color: Color(item.color)),
          ),
        ]),
      );
    } else {
      final family = previewFamily(item.font);
      TextStyle st(Paint? fg) => TextStyle(
        fontSize: fs,
        height: 1.1 + item.lineSpacing,
        fontFamily: family,
        color: fg == null ? Color(item.color) : null,
        foreground: fg,
        shadows: item.box || !item.shadow
            ? null
            : const [Shadow(blurRadius: 3, color: Colors.black54)],
      );
      final align = const [TextAlign.left, TextAlign.center, TextAlign.right][item.align.clamp(0, 2)];
      Widget txt = Text(text, textAlign: align, style: st(null));
      if (item.outline > 0) {
        txt = Stack(children: [
          Text(
            text,
            textAlign: align,
            style: st(
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = fs * item.outline * 2
                ..color = Color(item.outlineColor),
            ),
          ),
          txt,
        ]);
      }
      child = Container(
        padding: item.box
            ? EdgeInsets.symmetric(horizontal: fs * 0.3, vertical: fs * 0.15)
            : EdgeInsets.zero,
        decoration: BoxDecoration(
          color: item.box ? Colors.black.withValues(alpha: 0.55) : null,
          border: selected ? Border.all(color: kAccent, width: 1.5) : null,
        ),
        child: txt,
      );
    }
    return Positioned(
      left: size.width * item.x,
      top: top,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: Opacity(
          opacity: opacity,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.editor.select(SelectionType.text, item.id),
            onScaleStart: (_) {
              widget.editor.select(SelectionType.text, item.id);
              _startSize = item.size;
            },
            onScaleUpdate: (d) {
              if (widget.editor.project.isLocked('text')) return;
              item.x = (item.x + d.focalPointDelta.dx / size.width).clamp(0.0, 1.0);
              item.y = (item.y + d.focalPointDelta.dy / size.height).clamp(0.0, 1.0);
              if (d.pointerCount >= 2) {
                item.size = (_startSize * d.scale).clamp(0.02, 0.4);
              }
              widget.editor.touch();
            },
            onScaleEnd: (_) => widget.editor.commit(label: 'Mover texto'),
            child: Transform.rotate(
              angle: item.rotation * math.pi / 180,
              child: UnconstrainedBox(child: child),
            ),
          ),
        ),
      ),
    );
  }
}
