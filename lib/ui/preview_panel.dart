import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/keyframes.dart';
import '../models/project.dart';
import '../services/preview_controller.dart';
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
                            _TextOverlay(item: t, size: box.biggest),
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

class _TextOverlay extends StatelessWidget {
  final TextItem item;
  final Size size;
  const _TextOverlay({required this.item, required this.size});

  @override
  Widget build(BuildContext context) {
    final fs = size.height * item.size;
    return Positioned(
      left: size.width * item.x,
      top: size.height * item.y,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: UnconstrainedBox(
          child: Container(
            padding: item.box
                ? EdgeInsets.symmetric(
                    horizontal: fs * 0.3,
                    vertical: fs * 0.15,
                  )
                : EdgeInsets.zero,
            color: item.box ? Colors.black.withValues(alpha: 0.55) : null,
            child: Text(
              item.text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: fs,
                height: 1.1,
                color: Color(item.color),
                shadows: item.box
                    ? null
                    : const [Shadow(blurRadius: 3, color: Colors.black54)],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
