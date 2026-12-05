import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import '../services/media_tools.dart';
import '../services/preview_controller.dart';
import '../state/editor_state.dart';
import 'export_dialog.dart';
import 'preview_panel.dart';
import '../services/shortcuts.dart';
import 'shortcuts_page.dart';
import 'sheets/sheets.dart';
import 'sheets/sheets_more.dart';
import 'theme.dart';
import 'timeline.dart';

const _videoExt = [
  'mp4',
  'mov',
  'mkv',
  'avi',
  'webm',
  'm4v',
  '3gp',
  'ts',
  'mts',
  'wmv',
];

class EditorPage extends StatefulWidget {
  final Project project;
  const EditorPage({super.key, required this.project});

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  late final EditorState editor = EditorState(widget.project)..ensureStrips();
  late final PreviewController preview = PreviewController(editor);

  @override
  void initState() {
    super.initState();
    if (editor.project.clips.isNotEmpty) preview.syncTo(0);
    ShortcutService.load();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (!Platform.isWindows || e is KeyUpEvent) return KeyEventResult.ignored;
    // No interferir cuando se escribe en un campo de texto.
    final focus = FocusManager.instance.primaryFocus;
    if (focus?.context?.widget is EditableText) return KeyEventResult.ignored;
    final a = ShortcutService.match(e);
    if (a == null) return KeyEventResult.ignored;
    switch (a) {
      case ShortcutAction.playPause:
        preview.toggle();
      case ShortcutAction.split:
        editor.splitAtPlayhead();
        preview.syncTo(editor.playheadMs);
      case ShortcutAction.delete:
        editor.deleteSelected();
        preview.syncTo(editor.playheadMs);
      case ShortcutAction.undo:
        editor.undo();
      case ShortcutAction.redo:
        editor.redo();
      case ShortcutAction.duplicate:
        editor.duplicateSelected();
      case ShortcutAction.addMarker:
        editor.addMarker();
      case ShortcutAction.trimStart:
        editor.trimStartToPlayhead();
      case ShortcutAction.trimEnd:
        editor.trimEndToPlayhead();
      case ShortcutAction.frameBack:
        preview.seek(editor.playheadMs - editor.frameMs);
      case ShortcutAction.frameForward:
        preview.seek(editor.playheadMs + editor.frameMs);
      case ShortcutAction.secondBack:
        preview.seek(editor.playheadMs - 1000);
      case ShortcutAction.secondForward:
        preview.seek(editor.playheadMs + 1000);
      case ShortcutAction.toStart:
        preview.seek(0);
      case ShortcutAction.toEnd:
        preview.seek(editor.totalMs);
      case ShortcutAction.prevMarker:
        editor.jumpMarker(-1);
        preview.seek(editor.playheadMs);
      case ShortcutAction.nextMarker:
        editor.jumpMarker(1);
        preview.seek(editor.playheadMs);
      case ShortcutAction.copyAdjust:
        editor.copyAdjust();
      case ShortcutAction.pasteAdjust:
        editor.pasteAdjust();
      case ShortcutAction.freeze:
        editor.freezeFrame();
      case ShortcutAction.toggleSnap:
        editor.snapEnabled = !editor.snapEnabled;
        editor.touch();
      case ShortcutAction.zoomIn:
        editor.setZoom(editor.pxPerSecond * 1.25);
      case ShortcutAction.zoomOut:
        editor.setZoom(editor.pxPerSecond / 1.25);
    }
    return KeyEventResult.handled;
  }

  Future<void> _addOverlay() async {
    final res = await FilePicker.pickFiles(
      dialogTitle: 'Añadir capa (vídeo o foto)',
      type: FileType.custom,
      allowedExtensions: [
        ..._videoExt,
        ...imageExtensions.map((e) => e.substring(1)),
      ],
    );
    for (final f in res) {
      if (f.path != null) await editor.addOverlay(f.path!);
    }
  }

  Future<void> _replaceClip() async {
    final res = await FilePicker.pickFiles(
      dialogTitle: 'Reemplazar clip',
      type: FileType.custom,
      allowedExtensions: [
        ..._videoExt,
        ...imageExtensions.map((e) => e.substring(1)),
      ],
    );
    final path = res.isEmpty ? null : res.first.path;
    if (path != null) {
      await editor.replaceSelectedClip(path);
      await preview.syncTo(editor.playheadMs);
    }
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
      allowedExtensions: [
        ..._videoExt,
        ...imageExtensions.map((e) => e.substring(1)),
      ],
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
        'mp4',
        'mov',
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
    final n = await askText(
      context,
      title: 'Nombre del proyecto',
      initial: editor.project.name,
      multiline: false,
    );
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
        return Focus(
          autofocus: true,
          onKeyEvent: _onKey,
          child: PopScope(
            onPopInvokedWithResult: (_, _) => editor.saveNow(),
            child: Scaffold(
              appBar: AppBar(
                title: GestureDetector(
                  onTap: _rename,
                  child: Text(
                    editor.project.name,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                actions: [
                  IconButton(
                    tooltip: 'Deshacer',
                    icon: const Icon(Icons.undo),
                    onPressed: editor.canUndo ? editor.undo : null,
                  ),
                  IconButton(
                    tooltip: 'Rehacer',
                    icon: const Icon(Icons.redo),
                    onPressed: editor.canRedo ? editor.redo : null,
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) {
                      switch (v) {
                        case 'history':
                          showHistorySheet(context, editor);
                        case 'trash':
                          showTrashSheet(context, editor);
                        case 'project':
                          showProjectSheet(context, editor);
                        case 'keys':
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const ShortcutsPage(),
                            ),
                          );
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'project',
                        child: Text('Ajustes del proyecto'),
                      ),
                      const PopupMenuItem(
                        value: 'history',
                        child: Text('Historial de cambios'),
                      ),
                      PopupMenuItem(
                        value: 'trash',
                        child: Text(
                          'Papelera (${editor.project.trash.length})',
                        ),
                      ),
                      if (Platform.isWindows)
                        const PopupMenuItem(
                          value: 'keys',
                          child: Text('Atajos de teclado'),
                        ),
                    ],
                  ),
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
                    onAddOverlay: _addOverlay,
                    onReplace: _replaceClip,
                  ),
                  if (editor.busy) const LinearProgressIndicator(minHeight: 2),
                  SizedBox(
                    height: (MediaQuery.sizeOf(context).height * 0.36)
                        .clamp(230.0, 420.0),
                    child: Timeline(
                      editor: editor,
                      preview: preview,
                      onMarkerTap: (m) => showMarkerDialog(context, editor, m),
                      onTransitionTap: (i) =>
                          showTransitionSheet(context, editor, i),
                    ),
                  ),
                ],
              ),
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
            icon: Icon(
              preview.playing ? Icons.pause_circle : Icons.play_circle,
              color: kAccent,
            ),
            onPressed: editor.project.clips.isEmpty ? null : preview.toggle,
          ),
          ValueListenableBuilder<int>(
            valueListenable: editor.playhead,
            builder: (_, ms, _) => Text(
              '${formatTimecode(ms, editor.project.fps)} / ${formatTimecode(editor.totalMs, editor.project.fps)}',
              style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()],
                fontSize: 13,
              ),
            ),
          ),
          const Spacer(),
          const Icon(Icons.zoom_out, size: 16, color: Colors.white54),
          SizedBox(
            width: 140,
            child: Slider(
              min: 15,
              max: 600,
              value: editor.pxPerSecond.clamp(15, 600).toDouble(),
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
  final VoidCallback onAddOverlay;
  final VoidCallback onReplace;
  const _Toolbar({
    required this.editor,
    required this.preview,
    required this.onAddMedia,
    required this.onAddAudio,
    required this.onAddText,
    required this.onAddOverlay,
    required this.onReplace,
  });

  @override
  Widget build(BuildContext context) {
    final ctx = context;
    final ed = editor;
    final tools = <_Tool>[
      _Tool(Icons.video_library_outlined, 'Medios', onAddMedia),
      _Tool(Icons.layers_outlined, 'Capa', onAddOverlay),
      _Tool(Icons.music_note_outlined, 'Audio', onAddAudio),
      _Tool(Icons.title, 'Texto', onAddText),
      _Tool(Icons.text_fields, 'Más texto', () => showTextMenuSheet(ctx, ed, () => askText(ctx, title: 'Texto'))),
    ];
    final sel = ed.selection.type;
    final locked = ed.selectionLocked;

    void seekSelf() => preview.syncTo(ed.playheadMs);

    if (sel == SelectionType.none || sel == SelectionType.clip) {
      tools.add(
        _Tool(Icons.content_cut, 'Dividir', () {
          ed.splitAtPlayhead();
          seekSelf();
        }),
      );
      tools.add(_Tool(Icons.ac_unit, 'Congelar', ed.freezeFrame));
      if (ed.multi.length >= 2) {
        tools.add(_Tool(Icons.layers, 'Compuesto', () async {
          final err = await ed.makeCompound();
          if (err != null && ctx.mounted) {
            ScaffoldMessenger.of(ctx)
                .showSnackBar(SnackBar(content: Text(err)));
          }
        }));
      }
    }
    tools.add(_Tool(Icons.flag_outlined, 'Marcador', ed.addMarker));

    if (sel == SelectionType.none) {
      tools.add(_Tool(Icons.tune, 'Proyecto', () => showProjectSheet(ctx, ed)));
      tools.add(
        _Tool(
          ed.multiMode ? Icons.check_box : Icons.select_all,
          'Varios',
          () => ed.setMultiMode(!ed.multiMode),
        ),
      );
      if (ed.adjustClipboard != null && ed.multi.isNotEmpty) {
        tools.add(_Tool(Icons.paste, 'Pegar ajustes', ed.pasteAdjust));
      }
    }

    if (locked) {
      tools.add(const _Tool(Icons.lock, 'Pista bloqueada', null));
    } else {
      if (sel == SelectionType.clip) {
        final c = ed.selectedClip!;
        final i = ed.project.clips.indexWhere((e) => e.id == c.id);
        tools.addAll([
          _Tool(
            ed.multiMode ? Icons.check_box : Icons.select_all,
            'Varios',
            () => ed.setMultiMode(!ed.multiMode),
          ),
          _Tool(Icons.speed, 'Velocidad', () => showSpeedSheet(ctx, ed)),
          if (c.kind == ClipKind.video && c.hasAudio) ...[
            _Tool(Icons.graphic_eq, 'Audio pro', () => showAudioProSheet(ctx, ed)),
            _Tool(Icons.call_split, 'Separar audio', ed.detachAudio),
          ],
          if (c.kind == ClipKind.video)
            _Tool(
              Icons.volume_up_outlined,
              'Volumen',
              () => showClipVolumeSheet(ctx, ed),
            ),
          _Tool(Icons.tune, 'Ajustes', () => showAdjustSheet(ctx, ed)),
          _Tool(
            Icons.animation,
            'Movimiento',
            () => showMotionSheet(ctx, ed),
          ),
          _Tool(Icons.auto_awesome, 'Filtros', () => showFilterSheet(ctx, ed)),
          _Tool(Icons.palette, 'Color pro', () => showColorProSheet(ctx, ed)),
          if (i < ed.project.clips.length - 1)
            _Tool(
              Icons.swap_horiz,
              'Transición',
              () => showTransitionSheet(ctx, ed, i),
            ),
          _Tool(
            Icons.rotate_right,
            'Rotar',
            () => ed.editClip((c) => c.rotation = (c.rotation + 90) % 360),
          ),
          _Tool(
            Icons.flip,
            'Espejo H',
            () => ed.editClip((c) => c.flipH = !c.flipH),
          ),
          _Tool(
            Icons.flip_camera_android,
            'Espejo V',
            () => ed.editClip((c) => c.flipV = !c.flipV),
          ),
          _Tool(
            c.fill ? Icons.fit_screen : Icons.crop_free,
            c.fill ? 'Ajustar' : 'Rellenar',
            () => ed.editClip((c) => c.fill = !c.fill),
          ),
          _Tool(Icons.gradient, 'Fundidos', () => showFadeSheet(ctx, ed)),
          if (c.kind == ClipKind.video)
            _Tool(Icons.swipe, 'Slip', () => showSlipSheet(ctx, ed)),
          if (i < ed.project.clips.length - 1)
            _Tool(Icons.compare_arrows, 'Roll', () => showRollSheet(ctx, ed)),
          _Tool(Icons.copy_all, 'Copiar ajustes', ed.copyAdjust),
          if (ed.adjustClipboard != null)
            _Tool(Icons.paste, 'Pegar ajustes', ed.pasteAdjust),
          _Tool(Icons.find_replace, 'Reemplazar', onReplace),
          _Tool(Icons.arrow_back, 'Mover ◀', () => ed.moveSelectedClip(-1)),
          _Tool(Icons.arrow_forward, 'Mover ▶', () => ed.moveSelectedClip(1)),
        ]);
      }
      if (sel == SelectionType.text) {
        tools.addAll([
          _Tool(Icons.edit, 'Editar', () async {
            final t = ed.selectedText!;
            final s = await askText(
              ctx,
              title: 'Editar texto',
              initial: t.text,
            );
            if (s != null && s.trim().isNotEmpty)
              ed.editText((t) => t.text = s);
          }),
          _Tool(
            Icons.palette_outlined,
            'Estilo',
            () => showTextProSheet(ctx, ed),
          ),
        ]);
      }
      if (sel == SelectionType.audio) {
        tools.add(_Tool(Icons.graphic_eq, 'Audio pro', () => showAudioProSheet(ctx, ed)));
        tools.add(
          _Tool(
            Icons.volume_up_outlined,
            'Volumen',
            () => showAudioVolumeSheet(ctx, ed),
          ),
        );
      }
      if (sel == SelectionType.overlay) {
        tools.add(
          _Tool(Icons.open_with, 'Posición', () => showOverlaySheet(ctx, ed)),
        );
      }
      if (sel != SelectionType.none) {
        tools.addAll([
          if (sel != SelectionType.clip || ed.selectedClip != null) ...[
            _Tool(
              Icons.vertical_align_top,
              'Inicio aquí',
              ed.trimStartToPlayhead,
            ),
            _Tool(
              Icons.vertical_align_bottom,
              'Fin aquí',
              ed.trimEndToPlayhead,
            ),
          ],
          _Tool(Icons.copy, 'Duplicar', ed.duplicateSelected),
          _Tool(Icons.delete_outline, 'Eliminar', () {
            ed.deleteSelected();
            seekSelf();
          }, danger: true),
        ]);
      }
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
                  Icon(
                    t.icon,
                    size: 22,
                    color: t.danger ? Colors.redAccent : Colors.white,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    t.label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11,
                      color: t.danger ? Colors.redAccent : Colors.white70,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
