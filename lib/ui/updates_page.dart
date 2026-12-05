import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../services/update/update_service.dart';
import 'theme.dart';

/// Pantalla de actualizaciones: permite instalar la última versión o
/// cualquier versión (dev/stable, nueva o anterior).
class UpdatesPage extends StatefulWidget {
  const UpdatesPage({super.key});

  @override
  State<UpdatesPage> createState() => _UpdatesPageState();
}

class _UpdatesPageState extends State<UpdatesPage> {
  AppVersion? _current;
  List<ReleaseInfo>? _releases;
  UpdateChannel _channel = UpdateChannel.stable;
  bool _auto = true;
  String? _error;
  String? _busyTag;
  double _progress = 0;
  String? _stage;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    _current = await UpdateService.currentVersion();
    _channel = await UpdateService.savedChannel();
    _auto = await UpdateService.autoCheck();
    if (mounted) setState(() {});
    await _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _error = null;
      _releases = null;
    });
    try {
      final r = await UpdateService.fetchReleases();
      if (mounted) setState(() => _releases = r);
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo comprobar: $e');
    }
  }

  Future<void> _install(ReleaseInfo r) async {
    final cur = _current!;
    final isDowngrade = r.build < cur.build;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          isDowngrade ? 'Instalar versión anterior' : 'Instalar ${r.label}',
        ),
        content: Text(
          isDowngrade && Platform.isAndroid
              ? 'Android no permite bajar de versión sin desinstalar antes.\n\n'
                    'Se descargará el APK de ${r.label} a la carpeta Descargas y '
                    'se abrirá el desinstalador. Después instala el APK descargado. '
                    'Tus proyectos guardados en la app se perderán al desinstalar.'
              : '¿Descargar e instalar ${r.label}? La app se reiniciará.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continuar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _busyTag = r.tag;
      _progress = 0;
    });
    try {
      final out = await UpdateService.install(
        r,
        cur,
        (p) {
          if (mounted) setState(() => _progress = p);
        },
        onStage: (s) {
          if (mounted) setState(() => _stage = s);
        },
      );
      if (!mounted) return;
      switch (out) {
        case InstallOutcome.started:
          break;
        case InstallOutcome.needsPermission:
          _snack(
            'Permite instalar apps desconocidas para IPVE y vuelve a pulsar Instalar.',
          );
        case InstallOutcome.downgradeSaved:
          _snack('APK guardado en Descargas. Desinstala IPVE e instálalo.');
          await UpdateService.openAndroidUninstall();
      }
    } catch (e) {
      _snack('Error: $e');
    } finally {
      if (mounted) setState(() => _busyTag = null);
    }
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    final cur = _current;
    final releases = _releases;
    final latest = (cur != null && releases != null)
        ? UpdateService.newest(releases, _channel, cur)
        : null;
    final shown = releases
        ?.where((r) => _channel == UpdateChannel.dev || !r.prerelease)
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Actualizaciones'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _refresh),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (cur != null)
            Card(
              color: kPanel,
              child: ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text('Versión instalada: ${cur.label}'),
                subtitle: Text('Build ${cur.build} · canal ${cur.channel}'),
              ),
            ),
          const SizedBox(height: 8),
          Card(
            color: kPanel,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Canal de actualizaciones',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<UpdateChannel>(
                    segments: const [
                      ButtonSegment(
                        value: UpdateChannel.stable,
                        label: Text('Stable'),
                        icon: Icon(Icons.verified_outlined),
                      ),
                      ButtonSegment(
                        value: UpdateChannel.dev,
                        label: Text('Dev'),
                        icon: Icon(Icons.science_outlined),
                      ),
                    ],
                    selected: {_channel},
                    onSelectionChanged: (s) async {
                      setState(() => _channel = s.first);
                      await UpdateService.saveChannel(s.first);
                    },
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _channel == UpdateChannel.stable
                        ? 'Solo versiones estables (v1.2.0).'
                        : 'Incluye builds de desarrollo con novedades anticipadas.',
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Buscar al abrir la app'),
                    value: _auto,
                    onChanged: (v) async {
                      setState(() => _auto = v);
                      await UpdateService.setAutoCheck(v);
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (_busyTag != null)
            Card(
              color: kAccent.withValues(alpha: 0.12),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _stage ?? 'Descargando… ${(_progress * 100).round()}%',
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: _stage != null
                          ? null
                          : (_progress > 0 ? _progress : null),
                    ),
                  ],
                ),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent),
              ),
            )
          else if (releases == null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            if (latest != null)
              Card(
                color: kAccent.withValues(alpha: 0.12),
                child: ListTile(
                  leading: const Icon(Icons.rocket_launch, color: kAccent),
                  title: Text('Actualización disponible: ${latest.label}'),
                  trailing: FilledButton(
                    onPressed: _busyTag == null ? () => _install(latest) : null,
                    child: const Text('Actualizar'),
                  ),
                ),
              )
            else
              const Card(
                color: kPanel,
                child: ListTile(
                  leading: Icon(Icons.check_circle, color: kAccent),
                  title: Text('Estás en la última versión'),
                ),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
              child: Text(
                'Todas las versiones',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ),
            for (final r in shown!)
              _ReleaseTile(
                release: r,
                current: cur,
                busy: _busyTag == r.tag,
                progress: _progress,
                disabled: _busyTag != null,
                onInstall: () => _install(r),
              ),
            if (shown.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Aún no hay versiones publicadas para este canal.',
                  style: TextStyle(color: Colors.white54),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _ReleaseTile extends StatelessWidget {
  final ReleaseInfo release;
  final AppVersion? current;
  final bool busy;
  final bool disabled;
  final double progress;
  final VoidCallback onInstall;
  const _ReleaseTile({
    required this.release,
    required this.current,
    required this.busy,
    required this.disabled,
    required this.progress,
    required this.onInstall,
  });

  @override
  Widget build(BuildContext context) {
    final isCurrent = current != null && release.build == current!.build;
    final isOlder = current != null && release.build < current!.build;
    final d = release.publishedAt.toLocal();
    final date =
        '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    return Card(
      color: kPanel,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        leading: Icon(
          release.prerelease ? Icons.science_outlined : Icons.verified,
          color: release.prerelease ? kAccent2 : kAccent,
        ),
        title: Text(release.label),
        subtitle: Text(
          '${release.prerelease ? 'Dev' : 'Stable'} · $date · ${(release.assetSize / 1048576).toStringAsFixed(0)} MB',
        ),
        trailing: busy
            ? SizedBox(
                width: 40,
                height: 40,
                child: CircularProgressIndicator(
                  value: progress > 0 ? progress : null,
                ),
              )
            : isCurrent
            ? const Chip(label: Text('Instalada'))
            : TextButton(
                onPressed: disabled ? null : onInstall,
                child: Text(isOlder ? 'Volver' : 'Instalar'),
              ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedAlignment: Alignment.centerLeft,
        children: [
          Text(
            release.body.trim().isEmpty ? 'Sin notas.' : release.body.trim(),
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
