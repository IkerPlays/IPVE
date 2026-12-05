import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import '../services/media_tools.dart';
import '../services/preview_controller.dart';
import '../state/editor_state.dart';
import 'export_dialog.dart';
import 'preview_panel.dart';
import 'sheets/sheets.dart';
import 'theme.dart';
import 'timeline.dart';

const _videoExt = ['mp4', 'mov', 'mkv', 'avi', 'webm', 'm4v', '3gp', 'ts', 'mts', 'wmv'];

class EditorPage extends StatefulWidget {
  final Project project;
  const EditorPage({super.key, required this.project});

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  late final EditorState editor = EditorState(widget.project);
  late final PreviewController preview = PreviewController(editor);

  @override
  void initState() {
    super.initState();
    if (editor.project.clips.isNotEmpty) preview.syncTo(0);
  }

  @override
  void dispose() {
    preview.dispose();
    editor.dispose();
    super.dispose();
  }

  Future<void> _addMedia() async {
    final res = await FilePicker.pickFiles(
      dialogTitle: 'Añadir vídeos o fotos',
      type: FileType.custom,
      allowedExtensions: [..._videoExt, ...imageExtensions.map((e) => e.substring(1))],
    );
    if (res.isEmpty) return;
    final wasEmpty = editor.project.clips.isEmpty;
    await editor.addMedia(res.map((f) => f.path).whereType<String>().toList());
    if (wasEmpty) await preview.syncTo(0);
  }

  Future<void> _addAudio() async {
    final res = await FilePicker.pickFiles(
      dialogTitle: 'Añadir audio',
      type: FileType.custom,
      allowedExtensions: [
        ...audioExtensions.map((e) => e.substring(1)),
        'mp4', 'mov',
      ],
    );
    for (final f in res) {
      final path = f.path;
      if (path != null) await editor.addAudio(path);
    }
  }

  Future<void> _addText() async {
    final text = await askText(context, title: 'Nuevo texto');
    if (text != null && text.trim().isNotEmpty) editor.addText(text);
  }

  Future<void> _rename() async {
    final n = await askText(context,
        title: 'Nombre del proyecto', initial: editor.project.name, multiline: false);
    if (n != null && n.trim().isNotEmpty) editor.rename(n.trim());
  }

  void _export() async {
    await preview.pause();
    if (!mounted) return;
    await showExportDialog(context, editor.project);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([editor, preview]),
      builder: (context, _) {
        return PopScope(
          onPopInvokedWithResult: (_, _) => editor.saveNow(),
          child: Scaffold(
            appBar: AppBar(
              title: GestureDetector(
                onTap: _rename,
                child: Text(editor.project.name, overflow: TextOverflow.ellipsis),
              ),
              actions: [
                IconButton(
                    tooltip: 'Deshacer',
                    icon: const Icon(Icons.undo),
                    onPressed: editor.canUndo ? editor.undo : null),
                IconButton(
                    tooltip: 'Rehacer',
                    icon: const Icon(Icons.redo),
                    onPressed: editor.canRedo ? editor.redo : null),
                const SizedBox(width: 4),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: FilledButton.icon(
                    onPressed: editor.project.clips.isEmpty ? null : _export,
                    icon: const Icon(Icons.ios_share, size: 18),
                    label: const Text('Exportar'),
                  ),
                ),
              ],
            ),
            body: Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: PreviewPanel(editor: editor, preview: preview),
                  ),
                ),
                _Transport(editor: editor, preview: preview),
                _Toolbar(
                  editor: editor,
                  preview: preview,
                  onAddMedia: _addMedia,
                  onAddAudio: _addAudio,
                  onAddText: _addText,
                ),
                if (editor.busy) const LinearProgressIndicator(minHeight: 2),
                SizedBox(
                  height: 232,
                  child: Timeline(editor: editor, preview: preview),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Transport extends StatelessWidget {
  final EditorState editor;
  final PreviewController preview;
  const _Transport({required this.editor, required this.preview});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          IconButton(
            iconSize: 34,
            icon: Icon(preview.playing ? Icons.pause_circle : Icons.play_circle,
                color: kAccent),
            onPressed: editor.project.clips.isEmpty ? null : preview.toggle,
          ),
          ValueListenableBuilder<int>(
            valueListenable: editor.playhead,
            builder: (_, ms, _) => Text(
              '${formatMs(ms, fraction: true)} / ${formatMs(editor.totalMs)}',
              style: const TextStyle(
                  fontFeatures: [FontFeature.tabularFigures()], fontSize: 13),
            ),
          ),
          const Spacer(),
          const Icon(Icons.zoom_out, size: 16, color: Colors.white54),
          SizedBox(
            width: 140,
            child: Slider(
              min: 15,
              max: 400,
              value: editor.pxPerSecond.clamp(15, 400),
              onChanged: editor.setZoom,
            ),
          ),
          const Icon(Icons.zoom_in, size: 16, color: Colors.white54),
        ],
      ),
    );
  }
}

class _Tool {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool danger;
  const _Tool(this.icon, this.label, this.onTap, {this.danger = false});
}

class _Toolbar extends StatelessWidget {
  final EditorState editor;
  final PreviewController preview;
  final VoidCallback onAddMedia;
  final VoidCallback onAddAudio;
  final VoidCallback onAddText;
  const _Toolbar({
    required this.editor,
    required this.preview,
    required this.onAddMedia,
    required this.onAddAudio,
    required this.onAddText,
  });

  @override
  Widget build(BuildContext context) {
    final ctx = context;
    final tools = <_Tool>[
      _Tool(Icons.video_library_outlined, 'Medios', onAddMedia),
      _Tool(Icons.music_note_outlined, 'Audio', onAddAudio),
      _Tool(Icons.title, 'Texto', onAddText),
    ];
    final sel = editor.selection.type;

    if (sel == SelectionType.none || sel == SelectionType.clip) {
      tools.add(_Tool(Icons.content_cut, 'Dividir', () {
        editor.splitAtPlayhead();
        preview.syncTo(editor.playheadMs);
      }));
    }
    if (sel == SelectionType.none) {
      tools.add(_Tool(Icons.aspect_ratio, 'Formato',
          () => showAspectSheet(ctx, editor)));
    }
    if (sel == SelectionType.clip) {
      final c = editor.selectedClip!;
      tools.addAll([
        _Tool(Icons.speed, 'Velocidad', () => showSpeedSheet(ctx, editor)),
        if (c.kind == ClipKind.video)
          _Tool(Icons.volume_up_outlined, 'Volumen', () => showClipVolumeSheet(ctx, editor)),
        _Tool(Icons.tune, 'Ajustes', () => showAdjustSheet(ctx, editor)),
        _Tool(Icons.auto_awesome, 'Filtros', () => showFilterSheet(ctx, editor)),
        _Tool(Icons.rotate_right, 'Rotar',
            () => editor.editClip((c) => c.rotation = (c.rotation + 90) % 360)),
        _Tool(Icons.flip, 'Espejo H', () => editor.editClip((c) => c.flipH = !c.flipH)),
        _Tool(Icons.flip_camera_android, 'Espejo V',
            () => editor.editClip((c) => c.flipV = !c.flipV)),
        _Tool(c.fill ? Icons.fit_screen : Icons.crop_free,
            c.fill ? 'Ajustar' : 'Rellenar', () => editor.editClip((c) => c.fill = !c.fill)),
        _Tool(Icons.gradient, 'Fundidos', () => showFadeSheet(ctx, editor)),
        _Tool(Icons.arrow_back, 'Mover ◀', () => editor.moveSelectedClip(-1)),
        _Tool(Icons.arrow_forward, 'Mover ▶', () => editor.moveSelectedClip(1)),
      ]);
    }
    if (sel == SelectionType.text) {
      tools.addAll([
        _Tool(Icons.edit, 'Editar', () async {
          final t = editor.selectedText!;
          final s = await askText(ctx, title: 'Editar texto', initial: t.text);
          if (s != null && s.trim().isNotEmpty) editor.editText((t) => t.text = s);
        }),
        _Tool(Icons.palette_outlined, 'Estilo', () => showTextStyleSheet(ctx, editor)),
      ]);
    }
    if (sel == SelectionType.audio) {
      tools.add(_Tool(Icons.volume_up_outlined, 'Volumen', () => showAudioVolumeSheet(ctx, editor)));
    }
    if (sel != SelectionType.none) {
      tools.addAll([
        _Tool(Icons.copy, 'Duplicar', editor.duplicateSelected),
        _Tool(Icons.delete_outline, 'Eliminar', () {
          editor.deleteSelected();
          preview.syncTo(editor.playheadMs);
        }, danger: true),
      ]);
    }

    return SizedBox(
      height: 64,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        itemCount: tools.length,
        separatorBuilder: (_, _) => const SizedBox(width: 2),
        itemBuilder: (_, i) {
          final t = tools[i];
          return InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: t.onTap,
            child: SizedBox(
              width: 68,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(t.icon, size: 22, color: t.danger ? Colors.redAccent : Colors.white),
                  const SizedBox(height: 3),
                  Text(t.label,
                      maxLines: 1,
                      style: TextStyle(
                          fontSize: 11,
                          color: t.danger ? Colors.redAccent : Colors.white70)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
