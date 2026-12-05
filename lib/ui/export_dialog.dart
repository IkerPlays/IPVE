import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/project.dart';
import '../services/app_settings.dart';
import '../services/export/export_models.dart';
import '../services/export/desktop_exporter.dart';
import '../services/export/exporter.dart';
import 'theme.dart';

Future<void> showExportDialog(BuildContext context, Project project) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ExportDialog(project: project),
  );
}

enum _Phase { config, running, done, failed }

class _ExportDialog extends StatefulWidget {
  final Project project;
  const _ExportDialog({required this.project});

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  final settings = ExportSettings(
    threads: AppSettings.cpuPercent < 100 ? AppSettings.threads : 0,
  );
  final exporter = Exporter.create();
  _Phase phase = _Phase.config;
  double progress = 0;
  String? message;
  String? resultPath;
  EncoderChoice? encoder;
  final _watch = Stopwatch();

  @override
  void initState() {
    super.initState();
    _detect();
  }

  Future<void> _detect() async {
    final e = await exporter.resolveEncoder(settings);
    if (mounted) setState(() => encoder = e);
  }

  Future<String?> _pickOutput() async {
    final base = widget.project.name.replaceAll(RegExp(r'[^\w\- ]'), '_');
    if (Platform.isAndroid) {
      final dir = await getTemporaryDirectory();
      final d = await Directory(p.join(dir.path, 'ipve_export'))
          .create(recursive: true);
      return p.join(d.path, '$base.mp4');
    }
    final dir = await FilePicker.pickDirectory(
      dialogTitle: 'Carpeta donde guardar el vídeo',
    );
    if (dir == null) return null;
    final folder = dir.toFilePath(windows: Platform.isWindows);
    final ext = settings.container;
    var candidate = p.join(folder, '$base.$ext');
    for (var i = 2; File(candidate).existsSync(); i++) {
      candidate = p.join(folder, '$base ($i).$ext');
    }
    return candidate;
  }

  Future<void> _start() async {
    final out = await _pickOutput();
    if (out == null) return;
    final ext = Platform.isAndroid ? 'mp4' : settings.container;
    final path = out.toLowerCase().endsWith('.$ext') ? out : '$out.$ext';
    setState(() {
      phase = _Phase.running;
      progress = 0;
      message = null;
    });
    _watch
      ..reset()
      ..start();
    try {
      final res = await exporter.export(
        widget.project,
        settings,
        outputPath: path,
        onProgress: (v) {
          if (mounted) setState(() => progress = v);
        },
      );
      if (!mounted) return;
      setState(() {
        phase = _Phase.done;
        resultPath = res;
        progress = 1;
      });
    } on ExportCancelled {
      if (mounted) setState(() => phase = _Phase.config);
    } catch (e) {
      if (mounted) {
        setState(() {
          phase = _Phase.failed;
          message = '$e';
        });
      }
    } finally {
      _watch.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final (w, h) = settings.dimensions(widget.project);
    return AlertDialog(
      title: const Text('Exportar vídeo'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: switch (phase) {
            _Phase.config => _config(w, h),
            _Phase.running => _running(),
            _Phase.done => _done(),
            _Phase.failed => _failed(),
          },
        ),
      ),
      actions: switch (phase) {
        _Phase.config => [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: _start,
            icon: const Icon(Icons.movie_creation_outlined),
            label: const Text('Exportar'),
          ),
        ],
        _Phase.running => [
          TextButton(onPressed: exporter.cancel, child: const Text('Cancelar')),
        ],
        _ => [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cerrar'),
          ),
        ],
      },
    );
  }

  Widget _drop<T>(
    String label,
    T value,
    List<DropdownMenuItem<T>> items,
    ValueChanged<T?> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DropdownButtonFormField<T>(
        initialValue: value,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        items: items,
        onChanged: onChanged,
      ),
    );
  }

  String _estimate(int w, int h) {
    final dur = settings.rangeMs(widget.project.totalMs);
    double bytes;
    if (settings.audioOnly) {
      bytes = dur / 1000 * (settings.container == 'wav' ? 192000 : 40000);
    } else {
      final br = settings.bitrate(w, h, settings.codec, durationMs: dur);
      bytes = (br + 256000) / 8 * dur / 1000;
    }
    final mb = bytes / 1048576;
    return mb >= 1024 ? '${(mb / 1024).toStringAsFixed(2)} GB' : '${mb.toStringAsFixed(1)} MB';
  }

  Widget _config(int w, int h) {
    final tooBig = settings.shortSide >= 2160;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!Platform.isAndroid) ...[
          const Text('Presets', style: TextStyle(color: Colors.white70, fontSize: 12)),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final pr in exportPresets)
              ActionChip(
                label: Text(pr.label),
                onPressed: () {
                  setState(() => settings.applyPreset(pr));
                  _detect();
                },
              ),
          ]),
          const SizedBox(height: 12),
          _drop<String>('Formato', settings.container, [
            for (final e in containerLabels.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ], (v) => setState(() => settings.container = v!)),
        ],
        _drop<int>('Resolución', settings.shortSide, [
          for (final r in resolutionPresets)
            DropdownMenuItem(value: r.shortSide, child: Text(r.label)),
        ], (v) => setState(() => settings.shortSide = v!)),
        _drop<int>('Fotogramas por segundo', settings.fps, [
          for (final f in fpsPresets)
            DropdownMenuItem(value: f, child: Text('$f fps')),
        ], (v) => setState(() => settings.fps = v!)),
        _drop<VideoCodec>(
          'Códec',
          settings.codec,
          [
            DropdownMenuItem(
              value: VideoCodec.h264,
              child: Text('H.264 (compatible)'),
            ),
            DropdownMenuItem(
              value: VideoCodec.hevc,
              child: Text('H.265 / HEVC (menor tamaño, 8K)'),
            ),
            if (!Platform.isAndroid)
              DropdownMenuItem(
                value: VideoCodec.av1,
                child: Text('AV1 (el más pequeño, más lento)'),
              ),
          ],
          (v) {
            setState(() => settings.codec = v!);
            _detect();
          },
        ),
        _drop<Quality>('Calidad', settings.quality, [
          for (final q in Quality.values)
            DropdownMenuItem(value: q, child: Text(q.label)),
        ], (v) => setState(() => settings.quality = v!)),
        if (!Platform.isAndroid)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Aceleración por hardware (GPU)'),
            value: settings.hardware,
            onChanged: (v) {
              setState(() => settings.hardware = v);
              _detect();
            },
          ),
        if (!Platform.isAndroid) ...[
          Row(children: [
            Expanded(
              child: TextFormField(
                initialValue: settings.bitrateKbps == 0 ? '' : '${settings.bitrateKbps}',
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Bitrate manual (kbps)',
                  hintText: 'Auto',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => settings.bitrateKbps = int.tryParse(v) ?? 0),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextFormField(
                initialValue: settings.targetMb == 0 ? '' : '${settings.targetMb}',
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Tamaño máx. (MB)',
                  hintText: 'Sin límite',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => settings.targetMb = int.tryParse(v) ?? 0),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextFormField(
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Desde (s)',
                  hintText: 'Inicio',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() {
                  final n = double.tryParse(v);
                  settings.rangeStartMs = n == null ? null : (n * 1000).round();
                }),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextFormField(
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Hasta (s)',
                  hintText: 'Final',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() {
                  final n = double.tryParse(v);
                  settings.rangeEndMs = n == null ? null : (n * 1000).round();
                }),
              ),
            ),
          ]),
          if (widget.project.watermark != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Incluir marca de agua'),
              value: settings.watermark,
              onChanged: (v) => setState(() => settings.watermark = v),
            ),
        ],
        const SizedBox(height: 4),
        Text(
          'Tamaño estimado: ${_estimate(w, h)}',
          style: const TextStyle(color: Colors.white70),
        ),
        Text(
          'Salida: $w×$h · ${settings.fps} fps',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        Text(
          'Encoder: ${encoder?.label ?? 'detectando…'}',
          style: const TextStyle(color: kAccent, fontSize: 13),
        ),
        if (tooBig)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              '4K/8K exigen mucha GPU, RAM y tiempo. Para 8K usa HEVC. '
              'En móvil dependerá de lo que soporte el chip del dispositivo.',
              style: TextStyle(color: Colors.amber, fontSize: 12),
            ),
          ),
        if (Platform.isAndroid)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'En Android los fps finales no superan los de los clips originales.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
      ],
    );
  }

  Widget _running() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const SizedBox(height: 8),
      LinearProgressIndicator(
        value: progress > 0 ? progress : null,
        minHeight: 8,
      ),
      const SizedBox(height: 12),
      Text(
        '${(progress * 100).toStringAsFixed(1)}%',
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
      ),
      Text(
        'Transcurrido: ${formatMs(_watch.elapsedMilliseconds)}'
        '${progress > 0.03 ? ' · Restante ≈ ${formatMs((_watch.elapsedMilliseconds * (1 - progress) / progress).round())}' : ''}',
        style: const TextStyle(color: Colors.white54),
      ),
      const SizedBox(height: 8),
      if (Platform.isWindows)
        Text(
          DesktopExporter.liveStats,
          style: const TextStyle(color: kAccent, fontSize: 12),
        ),
      Text(
        'Codificando con ${encoder?.label ?? ''}',
        style: const TextStyle(color: Colors.white54, fontSize: 12),
      ),
    ],
  );

  Widget _done() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.check_circle, color: kAccent, size: 56),
      const SizedBox(height: 8),
      const Text(
        '¡Exportación completada!',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 8),
      SelectableText(
        resultPath ?? '',
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white70, fontSize: 12),
      ),
      Text(
        'Tiempo: ${formatMs(_watch.elapsedMilliseconds)}',
        style: const TextStyle(color: Colors.white54),
      ),
      if (Platform.isWindows && resultPath != null)
        TextButton.icon(
          onPressed: () => Process.run('explorer.exe', [
            '/select,',
            resultPath!.replaceAll('/', '\\'),
          ]),
          icon: const Icon(Icons.folder_open),
          label: const Text('Mostrar en carpeta'),
        ),
    ],
  );

  Widget _failed() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Row(
        children: [
          Icon(Icons.error_outline, color: Colors.redAccent),
          SizedBox(width: 8),
          Text(
            'La exportación falló',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
      const SizedBox(height: 8),
      SelectableText(
        message ?? '',
        style: const TextStyle(fontSize: 11, color: Colors.white70),
      ),
    ],
  );
}
