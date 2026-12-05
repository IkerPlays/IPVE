import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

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
        child: ClipRect(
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
                              child: Text('Añade vídeos o fotos',
                                  style: TextStyle(color: Colors.white38)))
                        else if (isImage)
                          Image.file(File(clip.path),
                              fit: clip.fill ? BoxFit.cover : BoxFit.contain,
                              errorBuilder: (_, _, _) => const SizedBox())
                        else
                          Video(
                            controller: preview.video,
                            controls: NoVideoControls,
                            fit: clip.fill
                                ? BoxFit.cover
                                : BoxFit.contain,
                            fill: Colors.black,
                          ),
                        for (final t in editor.project.texts)
                          if (ms >= t.startMs && ms < t.endMs)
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
                ? EdgeInsets.symmetric(horizontal: fs * 0.3, vertical: fs * 0.15)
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
