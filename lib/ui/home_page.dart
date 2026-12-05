import 'dart:io';

import 'package:file_picker/file_picker.dart';

import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import '../services/project_store.dart';
import '../services/update/update_service.dart';
import 'editor_page.dart';
import 'help_dialog.dart';
import 'theme.dart';
import 'updates_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<Project>? _projects;
  AppVersion? _version;
  ReleaseInfo? _update;
  String? _tag;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showFirstRunTips(context);
    });
    _load();
    _checkUpdates();
  }

  Future<void> _load() async {
    final list = await ProjectStore.list();
    if (mounted) setState(() => _projects = list);
  }

  Future<void> _checkUpdates() async {
    final v = await UpdateService.currentVersion();
    if (mounted) setState(() => _version = v);
    if (!await UpdateService.autoCheck()) return;
    try {
      final all = await UpdateService.fetchReleases();
      final ch = await UpdateService.savedChannel();
      final n = UpdateService.newest(all, ch, v);
      if (mounted) setState(() => _update = n);
    } catch (_) {
      // Sin conexión: se ignora.
    }
  }

  Future<void> _newProject() async {
    final nameCtl = TextEditingController(
      text: 'Proyecto ${(_projects?.length ?? 0) + 1}',
    );
    var aspect = aspectPresets.first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Nuevo proyecto'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtl,
                  decoration: const InputDecoration(labelText: 'Nombre'),
                ),
                const SizedBox(height: 18),
                const Text('Formato'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final a in aspectPresets)
                      ChoiceChip(
                        label: Text(a.label),
                        selected: a == aspect,
                        onSelected: (_) => setS(() => aspect = a),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Crear'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final p = Project(
      name: nameCtl.text.trim().isEmpty ? 'Proyecto' : nameCtl.text.trim(),
      aspectW: aspect.w,
      aspectH: aspect.h,
    );
    await ProjectStore.save(p);
    await _open(p);
  }

  Future<void> _open(Project p) async {
    final missing = p.missingMedia();
    if (missing.isNotEmpty && mounted) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Faltan archivos'),
          content: Text(
            '${missing.length} archivo(s) del proyecto no están en su sitio '
            '(movidos o borrados):\n\n'
            '${missing.take(5).map((e) => '• ${e.split(RegExp(r'[\\/]')).last}').join('\n')}'
            '${missing.length > 5 ? '\n…' : ''}',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, 'skip'), child: const Text('Abrir igualmente')),
            FilledButton(onPressed: () => Navigator.pop(ctx, 'relink'), child: const Text('Buscar en una carpeta')),
          ],
        ),
      );
      if (choice == 'relink') {
        final du = await FilePicker.pickDirectory();
        if (du != null) {
          final n = await ProjectStore.relink(p, du.toFilePath(windows: Platform.isWindows));
          await ProjectStore.save(p);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$n archivo(s) enlazados de nuevo')));
          }
        }
      }
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => EditorPage(project: p)),
    );
    _load();
  }

  Future<void> _importProject() async {
    final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['json']);
    final path = r.isEmpty ? null : r.first.path;
    if (path == null) return;
    try {
      final proj = await ProjectStore.importPackage(path);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Proyecto importado: ${proj.name}')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo importar: $e')));
      }
    }
  }

  Future<void> _backup(Project p) async {
    final du = await FilePicker.pickDirectory();
    if (du == null) return;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Empaquetando proyecto…')));
    }
    final dir = await ProjectStore.package(p, du.toFilePath(windows: Platform.isWindows));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Copia guardada en ${dir.path}')));
    }
  }

  Future<void> _editTags(Project p) async {
    final ctl = TextEditingController(text: p.tags.join(', '));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Etiquetas / carpeta'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'viajes, youtube, cliente-x',
            helperText: 'Separadas por comas',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    p.tags = ctl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    await ProjectStore.save(p);
    _load();
  }

  Future<void> _delete(Project p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar proyecto'),
        content: Text(
          '¿Eliminar "${p.name}"? Los vídeos originales no se borran.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ProjectStore.delete(p);
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = _projects;
    final tags = {for (final p in all ?? <Project>[]) ...p.tags}.toList()
      ..sort();
    final projects = all == null
        ? null
        : (_tag == null
              ? all
              : all.where((p) => p.tags.contains(_tag)).toList());
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            ShaderMask(
              shaderCallback: (r) =>
                  const LinearGradient(colors: [kAccent, kAccent2])
                      .createShader(r),
              child: const Text(
                'IPVE',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 26,
                  letterSpacing: 2,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 10),
            if (_version != null)
              Text(
                'v${_version!.label}',
                style: const TextStyle(fontSize: 12, color: Colors.white54),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Importar proyecto (.ipve)',
            icon: const Icon(Icons.file_open_outlined),
            onPressed: _importProject,
          ),
          IconButton(
            tooltip: 'Ayuda y diagnóstico',
            icon: const Icon(Icons.help_outline),
            onPressed: () => showHelpDialog(context),
          ),
          IconButton(
            tooltip: 'Actualizaciones',
            icon: Badge(
              isLabelVisible: _update != null,
              child: const Icon(Icons.system_update_alt),
            ),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const UpdatesPage()),
              );
              _checkUpdates();
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newProject,
        icon: const Icon(Icons.add),
        label: const Text('Nuevo proyecto'),
      ),
      body: Column(
        children: [
          if (_update != null)
            MaterialBanner(
              backgroundColor: kPanelHi,
              leading: const Icon(Icons.rocket_launch, color: kAccent),
              content: Text('Nueva versión disponible: ${_update!.label}'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const UpdatesPage()),
                  ),
                  child: const Text('Ver'),
                ),
              ],
            ),
          if (tags.isNotEmpty)
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('Todos'),
                      selected: _tag == null,
                      onSelected: (_) => setState(() => _tag = null),
                    ),
                  ),
                  for (final t in tags)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(t),
                        selected: _tag == t,
                        onSelected: (_) =>
                            setState(() => _tag = _tag == t ? null : t),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: projects == null
                ? const Center(child: CircularProgressIndicator())
                : projects.isEmpty
                ? const Center(
                    child: Text(
                      'Crea tu primer proyecto para empezar a editar',
                      style: TextStyle(color: Colors.white54),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 260,
                          mainAxisSpacing: 14,
                          crossAxisSpacing: 14,
                          childAspectRatio: 1.15,
                        ),
                    itemCount: projects.length,
                    itemBuilder: (_, i) => _ProjectCard(
                      project: projects[i],
                      onTap: () => _open(projects[i]),
                      onDelete: () => _delete(projects[i]),
                      onTags: () => _editTags(projects[i]),
                      onBackup: () => _backup(projects[i]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ProjectCard extends StatelessWidget {
  final Project project;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final VoidCallback onTags;
  final VoidCallback onBackup;
  const _ProjectCard({
    required this.project,
    required this.onTap,
    required this.onDelete,
    required this.onTags,
    required this.onBackup,
  });

  @override
  Widget build(BuildContext context) {
    final thumb = project.clips.isEmpty ? null : project.clips.first.thumbPath;
    return Material(
      color: kPanel,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: thumb != null && File(thumb).existsSync()
                  ? Image.file(File(thumb), fit: BoxFit.cover)
                  : Container(
                      color: kPanelHi,
                      child: const Icon(
                        Icons.movie_creation_outlined,
                        size: 40,
                        color: Colors.white24,
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          project.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${formatMs(project.totalMs)} · ${project.aspectW}:${project.aspectH}'
                          '${project.tags.isEmpty ? '' : ' · ${project.tags.join(', ')}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white54,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert, size: 20),
                    onSelected: (v) => switch (v) {
                      'tags' => onTags(),
                      'backup' => onBackup(),
                      _ => onDelete(),
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'tags',
                        child: Text('Etiquetas / carpeta'),
                      ),
                      PopupMenuItem(
                        value: 'backup',
                        child: Text('Copia de seguridad (con medios)'),
                      ),
                      PopupMenuItem(value: 'del', child: Text('Eliminar')),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
