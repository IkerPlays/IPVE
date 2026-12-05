import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'dart:io';

import '../../models/audio_fx.dart';
import '../../services/app_settings.dart';
import '../../models/keyframes.dart';
import '../../services/fonts.dart';
import '../../models/project.dart';
import '../../state/editor_state.dart';
import '../theme.dart';
import 'panel.dart';

Future<void> _sheet(BuildContext context, WidgetBuilder builder) {
  return showAdaptivePanel(context, builder);
}

Widget _slider(
  String label,
  String value,
  double v,
  double min,
  double max,
  void Function(double) onChanged,
  VoidCallback onEnd, {
  int? divisions,
}) {
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label),
            const Spacer(),
            Text(value, style: const TextStyle(color: kAccent)),
          ],
        ),
        Slider(
          min: min,
          max: max,
          divisions: divisions,
          value: v.clamp(min, max).toDouble(),
          onChanged: onChanged,
          onChangeEnd: (_) => onEnd(),
        ),
      ],
    ),
  );
}

// ---- Transiciones ---------------------------------------------------------------

Future<void> showTransitionSheet(
  BuildContext context,
  EditorState ed,
  int index,
) {
  ed.select(SelectionType.clip, ed.project.clips[index].id);
  return _sheet(
    context,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        if (index >= ed.project.clips.length - 1) return const SizedBox();
        final c = ed.project.clips[index];
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Transición con el clip siguiente',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in transitionLabels.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: c.transition == e.key,
                      onSelected: (_) {
                        ed.setTransition(e.key, c.transitionMs);
                        setS(() {});
                      },
                    ),
                ],
              ),
            ),
            if (c.transition != 'none')
              _slider(
                'Duración',
                '${(c.transitionMs / 1000).toStringAsFixed(1)} s',
                c.transitionMs.toDouble(),
                200,
                2000,
                (v) {
                  c.transitionMs = (v / 100).round() * 100;
                  ed.touch();
                  setS(() {});
                },
                () => ed.commit(label: 'Duración de transición'),
                divisions: 18,
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Text(
                'La vista previa muestra un corte; la transición se aplica al exportar. '
                'En Android se exporta como fundido a negro.',
                style: TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ),
          ],
        );
      },
    ),
  );
}

// ---- Capa (PiP) --------------------------------------------------------------------

Future<void> showOverlaySheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final o = ed.selectedOverlay;
        if (o == null) return const SizedBox();
        void set(void Function() f) {
          f();
          ed.touch();
          setS(() {});
        }

        void end() => ed.commit(label: 'Editar capa');
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _slider(
              'Tamaño',
              '${(o.scale * 100).round()}%',
              o.scale,
              0.05,
              1.5,
              (v) => set(() => o.scale = v),
              end,
            ),
            _slider(
              'Posición horizontal',
              '${(o.x * 100).round()}%',
              o.x,
              0,
              1,
              (v) => set(() => o.x = v),
              end,
            ),
            _slider(
              'Posición vertical',
              '${(o.y * 100).round()}%',
              o.y,
              0,
              1,
              (v) => set(() => o.y = v),
              end,
            ),
            _slider(
              'Opacidad',
              '${(o.opacity * 100).round()}%',
              o.opacity,
              0,
              1,
              (v) => set(() => o.opacity = v),
              end,
            ),
            if (o.kind == ClipKind.video && o.hasAudio)
              _slider(
                'Volumen',
                '${(o.volume * 100).round()}%',
                o.volume,
                0,
                2,
                (v) => set(() => o.volume = v),
                end,
              ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  const Text(
                    'Fotogramas clave',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('En el cursor'),
                    onPressed: () {
                      final rel = (ed.playheadMs - o.startMs).clamp(
                        0,
                        o.durationMs,
                      );
                      o.keys.removeWhere((k) => (k.ms - rel).abs() < 40);
                      o.keys.add(
                        Keyframe(
                          ms: rel,
                          x: o.x,
                          y: o.y,
                          scale: o.scale,
                          opacity: o.opacity,
                        ),
                      );
                      o.keys.sort((a, b) => a.ms.compareTo(b.ms));
                      ed.touch();
                      ed.commit(label: 'Fotograma clave');
                      setS(() {});
                    },
                  ),
                ],
              ),
            ),
            for (final k in o.keys)
              ListTile(
                dense: true,
                leading: const Icon(Icons.diamond, size: 16),
                title: Text(
                  '${(k.ms / 1000).toStringAsFixed(2)} s · '
                  'x ${(k.x * 100).round()}% y ${(k.y * 100).round()}% '
                  '· ${(k.scale * 100).round()}% · op ${(k.opacity * 100).round()}%',
                ),
                subtitle: Wrap(
                  spacing: 6,
                  children: [
                    for (final c in curveLabels.entries)
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          c.value,
                          style: const TextStyle(fontSize: 11),
                        ),
                        selected: k.curve == c.key,
                        onSelected: (_) {
                          k.curve = c.key;
                          ed.commit(label: 'Curva de interpolación');
                          setS(() {});
                        },
                      ),
                  ],
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () {
                    o.keys.remove(k);
                    ed.commit(label: 'Quitar fotograma clave');
                    setS(() {});
                  },
                ),
                onTap: () => ed.seek(o.startMs + k.ms),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Text(
                'Ajusta los deslizadores y pulsa "En el cursor" en cada instante; con 2 o más fotogramas la capa se anima. Las capas se exportan en Windows. En Android aún no.',
                style: TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ),
          ],
        );
      },
    ),
  );
}

// ---- Slip / Roll ----------------------------------------------------------------------

Future<void> showSlipSheet(BuildContext context, EditorState ed) {
  var last = 0.0;
  return _sheet(
    context,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Deslizar contenido (slip)',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            _slider('Desplazamiento', '${last.round()} ms', last, -3000, 3000, (
              v,
            ) {
              ed.slipSelected((v - last).round(), commitNow: false);
              last = v;
              setS(() {});
            }, () => ed.commit(label: 'Deslizar contenido (slip)')),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Cambia qué parte del vídeo se ve, sin mover el clip ni su duración.',
                style: TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ),
          ],
        );
      },
    ),
  );
}

Future<void> showRollSheet(BuildContext context, EditorState ed) {
  var last = 0.0;
  return _sheet(
    context,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Ajustar corte con el clip siguiente (roll)',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            _slider('Mover el corte', '${last.round()} ms', last, -3000, 3000, (
              v,
            ) {
              ed.rollWithNext((v - last).round(), commitNow: false);
              last = v;
              setS(() {});
            }, () => ed.commit(label: 'Ajustar corte (roll)')),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Alarga un clip y acorta el otro: la duración total no cambia.',
                style: TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ),
          ],
        );
      },
    ),
  );
}

// ---- Proyecto -----------------------------------------------------------------------------

Future<void> showProjectSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final p = ed.project;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: ListView(
          shrinkWrap: true,
          children: [
            const Text(
              'Ajustes del proyecto',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final a in aspectPresets)
                      ChoiceChip(
                        label: Text(a.label),
                        selected: p.aspectW == a.w && p.aspectH == a.h,
                        onSelected: (_) {
                          ed.setAspect(a.w, a.h);
                          setS(() {});
                        },
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final f in const [24, 25, 30, 50, 60, 120])
                      ChoiceChip(
                        label: Text('$f fps'),
                        selected: p.fps == f,
                        onSelected: (_) {
                          ed.setFps(f);
                          setS(() {});
                        },
                      ),
                  ],
                ),
              ),
            ),
            SwitchListTile(
              title: const Text('Ripple al eliminar clips'),
              subtitle: const Text(
                'Cierra el hueco también en texto, audio y capas',
              ),
              value: p.ripple,
              onChanged: (v) {
                ed.setRipple(v);
                setS(() {});
              },
            ),
            if (Platform.isWindows) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 4),
                child: Text('Rendimiento', style: TextStyle(color: kAccent, fontWeight: FontWeight.w700)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Wrap(spacing: 8, children: [
                  for (final h in const [0, 360, 480, 720])
                    ChoiceChip(
                      label: Text(h == 0 ? 'Sin proxys' : 'Proxy ${h}p'),
                      selected: AppSettings.proxyHeight == h,
                      onSelected: (_) {
                        AppSettings.proxyHeight = h;
                        AppSettings.save();
                        for (final c in p.clips) {
                          c.proxyPath = null;
                        }
                        ed.ensureProxies();
                        setS(() {});
                      },
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Wrap(spacing: 8, children: [
                  for (final pc in const [25, 50, 75, 100])
                    ChoiceChip(
                      label: Text('CPU $pc%'),
                      selected: AppSettings.cpuPercent == pc,
                      onSelected: (_) {
                        AppSettings.cpuPercent = pc;
                        AppSettings.save();
                        setS(() {});
                      },
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                child: Text(AppSettings.recommendation,
                    style: const TextStyle(color: Colors.white54, fontSize: 11)),
              ),
            ],
            ListTile(
              dense: true,
              title: const Text('Marca de agua'),
              subtitle: Text(
                p.watermark == null ? 'Ninguna' : p.watermark!.split(RegExp(r'[\\/]')).last,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                TextButton(
                  onPressed: () async {
                    final r = await FilePicker.pickFiles(type: FileType.image);
                    final path = r.isEmpty ? null : r.first.path;
                    if (path != null) {
                      p.watermark = path;
                      ed.touch();
                      ed.commit(label: 'Marca de agua');
                      setS(() {});
                    }
                  },
                  child: const Text('Elegir'),
                ),
                if (p.watermark != null)
                  IconButton(
                    icon: const Icon(Icons.close, size: 16),
                    onPressed: () {
                      p.watermark = null;
                      ed.commit(label: 'Quitar marca de agua');
                      setS(() {});
                    },
                  ),
              ]),
            ),
            if (p.watermark != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Wrap(spacing: 8, children: [
                  for (final e in const {0: 'Sup. izq.', 1: 'Sup. der.', 2: 'Inf. izq.', 3: 'Inf. der.'}.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: p.wmCorner == e.key,
                      onSelected: (_) {
                        p.wmCorner = e.key;
                        ed.commit(label: 'Marca de agua');
                        setS(() {});
                      },
                    ),
                ]),
              ),
              _slider('Tamaño de la marca', '${(p.wmScale * 100).round()}%', p.wmScale, 0.05, 0.5,
                  (v) {
                p.wmScale = v;
                ed.touch();
                setS(() {});
              }, () => ed.commit(label: 'Marca de agua')),
              _slider('Opacidad de la marca', '${(p.wmOpacity * 100).round()}%', p.wmOpacity, 0.1, 1,
                  (v) {
                p.wmOpacity = v;
                ed.touch();
                setS(() {});
              }, () => ed.commit(label: 'Marca de agua')),
            ],
          ],
        ));
      },
    ),
  );
}

// ---- Historial y papelera ----------------------------------------------------------------------

Future<void> showHistorySheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final labels = ed.historyLabels;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Historial de cambios',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  reverse: false,
                  itemCount: labels.length,
                  itemBuilder: (_, i) {
                    final idx = labels.length - 1 - i;
                    final current = idx == ed.historyIndex;
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        current
                            ? Icons.radio_button_checked
                            : Icons.circle_outlined,
                        size: 16,
                        color: current ? kAccent : Colors.white38,
                      ),
                      title: Text(
                        labels[idx],
                        style: TextStyle(
                          color: idx > ed.historyIndex
                              ? Colors.white38
                              : Colors.white,
                        ),
                      ),
                      onTap: () {
                        ed.jumpToHistory(idx);
                        setS(() {});
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Future<void> showTrashSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final items = ed.project.trash;
        const icons = {
          'clip': Icons.movie,
          'text': Icons.title,
          'audio': Icons.music_note,
          'overlay': Icons.layers,
        };
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const SizedBox(width: 20),
                  const Text(
                    'Papelera',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: items.isEmpty
                        ? null
                        : () {
                            ed.emptyTrash();
                            setS(() {});
                          },
                    child: const Text('Vaciar'),
                  ),
                ],
              ),
              if (items.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'La papelera está vacía',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final e in items)
                      ListTile(
                        dense: true,
                        leading: Icon(icons[e.type]),
                        title: Text(
                          (e.data['name'] ?? e.data['text'] ?? e.type)
                              .toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          e.deletedAt.toLocal().toString().substring(0, 16),
                        ),
                        trailing: TextButton(
                          onPressed: () {
                            ed.restoreFromTrash(e);
                            setS(() {});
                          },
                          child: const Text('Restaurar'),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

// ---- Marcadores --------------------------------------------------------------------------------

const _markerColors = <int>[
  0xFFFFD60A,
  0xFFFF453A,
  0xFF30D158,
  0xFF0A84FF,
  0xFFBF5AF2,
  0xFFFFFFFF,
];

Future<void> showMarkerDialog(BuildContext context, EditorState ed, Marker m) {
  final ctl = TextEditingController(text: m.name);
  var color = m.color;
  return showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text('Marcador · ${formatMs(m.ms, fraction: true)}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ctl,
              decoration: const InputDecoration(labelText: 'Nombre'),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              children: [
                for (final c in _markerColors)
                  GestureDetector(
                    onTap: () => setS(() => color = c),
                    child: CircleAvatar(
                      radius: 14,
                      backgroundColor: Color(c),
                      child: color == c
                          ? const Icon(
                              Icons.check,
                              size: 16,
                              color: Colors.black,
                            )
                          : null,
                    ),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              ed.deleteMarker(m);
              Navigator.pop(ctx);
            },
            child: const Text('Eliminar'),
          ),
          TextButton(
            onPressed: () {
              ed.seek(m.ms);
              Navigator.pop(ctx);
            },
            child: const Text('Ir aquí'),
          ),
          FilledButton(
            onPressed: () {
              ed.editMarker(m, name: ctl.text.trim(), color: color);
              Navigator.pop(ctx);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
}


// ---- Movimiento y efectos (tanda 2) ---------------------------------------------------

Future<void> showMotionSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final c = ed.selectedClip;
        if (c == null) return const SizedBox();
        final fx = c.fx;
        void set(void Function() f) {
          f();
          ed.touch();
          setS(() {});
        }

        void end() => ed.commit(label: 'Movimiento y efectos');
        String pct(double v) => '${(v * 100).round()}%';
        const colors = [0x1E3A8A, 0x7C3AED, 0xBE123C, 0x047857, 0xF59E0B, 0xFFFFFF];
        Widget swatches(int current, void Function(int) pick) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(
            spacing: 8,
            children: [
              for (final col in colors)
                GestureDetector(
                  onTap: () {
                    set(() => pick(col));
                    end();
                  },
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Color(0xFF000000 | col),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: current == col ? kAccent : Colors.white24,
                        width: current == col ? 3 : 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.75,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Center(
                child: Text(
                  'Movimiento y efectos',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (c.kind == ClipKind.video)
                SwitchListTile(
                  dense: true,
                  title: const Text('Reproducir al revés'),
                  subtitle: const Text(
                    'Solo en la exportación (usa RAM: ideal para clips cortos)',
                    style: TextStyle(fontSize: 11),
                  ),
                  value: fx.reverse,
                  onChanged: (v) {
                    set(() => fx.reverse = v);
                    end();
                  },
                ),
              _slider('Rotación libre', '${fx.angle.round()}°', fx.angle, -180, 180,
                  (v) => set(() => fx.angle = v), end),
              _slider('Opacidad', pct(fx.opacity), fx.opacity, 0, 1,
                  (v) => set(() => fx.opacity = v), end),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Text('Zoom y desplazamiento (Ken Burns: de inicio a fin)',
                    style: TextStyle(color: Colors.white70, fontSize: 12)),
              ),
              _slider('Zoom inicial', '${fx.zoom0.toStringAsFixed(2)}×', fx.zoom0, 1, 4,
                  (v) => set(() => fx.zoom0 = v), end),
              _slider('Zoom final', '${fx.zoom1.toStringAsFixed(2)}×', fx.zoom1, 1, 4,
                  (v) => set(() => fx.zoom1 = v), end),
              _slider('Posición inicial X', pct(fx.px0), fx.px0, -1, 1,
                  (v) => set(() => fx.px0 = v), end),
              _slider('Posición inicial Y', pct(fx.py0), fx.py0, -1, 1,
                  (v) => set(() => fx.py0 = v), end),
              _slider('Posición final X', pct(fx.px1), fx.px1, -1, 1,
                  (v) => set(() => fx.px1 = v), end),
              _slider('Posición final Y', pct(fx.py1), fx.py1, -1, 1,
                  (v) => set(() => fx.py1 = v), end),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: Text('Fondo (cuando el clip no rellena el encuadre)',
                    style: TextStyle(color: Colors.white70, fontSize: 12)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Wrap(spacing: 8, children: [
                  for (final b in const {
                    'black': 'Negro',
                    'blur': 'Desenfocado',
                    'color': 'Color',
                  }.entries)
                    ChoiceChip(
                      label: Text(b.value),
                      selected: fx.bg == b.key,
                      onSelected: (_) {
                        set(() => fx.bg = b.key);
                        end();
                      },
                    ),
                ]),
              ),
              if (fx.bg == 'color')
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: swatches(fx.bgColor, (col) => fx.bgColor = col),
                ),
              _slider('Borde', fx.border == 0 ? 'Sin borde' : pct(fx.border * 20),
                  fx.border, 0, 0.05, (v) => set(() => fx.border = v), end),
              if (fx.border > 0)
                swatches(fx.borderColor, (col) => fx.borderColor = col),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: Text('Recorte por proporción',
                    style: TextStyle(color: Colors.white70, fontSize: 12)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Wrap(spacing: 8, children: [
                  for (final a in const ['', '1:1', '9:16', '16:9', '4:5', '4:3', '21:9'])
                    ChoiceChip(
                      label: Text(a.isEmpty ? 'Original' : a),
                      selected: fx.cropAspect == a,
                      onSelected: (_) {
                        set(() => fx.cropAspect = a);
                        end();
                      },
                    ),
                ]),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: Text('Máscara',
                    style: TextStyle(color: Colors.white70, fontSize: 12)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Wrap(spacing: 8, children: [
                  for (final m in const {
                    'none': 'Ninguna',
                    'circle': 'Círculo',
                    'rect': 'Rectángulo',
                  }.entries)
                    ChoiceChip(
                      label: Text(m.value),
                      selected: fx.maskShape == m.key,
                      onSelected: (_) {
                        set(() => fx.maskShape = m.key);
                        end();
                      },
                    ),
                ]),
              ),
              if (fx.maskShape != 'none') ...[
                _slider('Tamaño de máscara', pct(fx.maskSize), fx.maskSize, 0.1, 1.2,
                    (v) => set(() => fx.maskSize = v), end),
                _slider('Borde difuminado', pct(fx.maskFeather), fx.maskFeather, 0, 1,
                    (v) => set(() => fx.maskFeather = v), end),
                if (fx.maskShape == 'rect')
                  _slider('Esquinas redondeadas', pct(fx.maskRound), fx.maskRound, 0, 1,
                      (v) => set(() => fx.maskRound = v), end),
              ],
              SwitchListTile(
                dense: true,
                title: const Text('Croma (quitar color de fondo)'),
                value: fx.chroma,
                onChanged: (v) {
                  set(() => fx.chroma = v);
                  end();
                },
              ),
              if (fx.chroma) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Wrap(spacing: 8, children: [
                    for (final col in const [0x00FF00, 0x0000FF, 0xFFFFFF, 0x000000])
                      GestureDetector(
                        onTap: () {
                          set(() => fx.chromaColor = col);
                          end();
                        },
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(0xFF000000 | col),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: fx.chromaColor == col ? kAccent : Colors.white24,
                              width: fx.chromaColor == col ? 3 : 1,
                            ),
                          ),
                        ),
                      ),
                  ]),
                ),
                _slider('Tolerancia', pct(fx.chromaSim), fx.chromaSim, 0.01, 0.8,
                    (v) => set(() => fx.chromaSim = v), end),
                _slider('Suavizado', pct(fx.chromaBlend), fx.chromaBlend, 0, 0.5,
                    (v) => set(() => fx.chromaBlend = v), end),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                      'El color quitado deja ver el fondo elegido arriba (negro o color).',
                      style: TextStyle(color: Colors.white54, fontSize: 11)),
                ),
              ],
              if (c.kind == ClipKind.video)
                SwitchListTile(
                  dense: true,
                  title: const Text('Estabilizar imagen'),
                  subtitle: const Text('Solo al exportar',
                      style: TextStyle(fontSize: 11)),
                  value: fx.stabilize,
                  onChanged: (v) {
                    set(() => fx.stabilize = v);
                    end();
                  },
                ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: Text('Multiplicar en cuadrícula',
                    style: TextStyle(color: Colors.white70, fontSize: 12)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Wrap(spacing: 8, children: [
                  for (final n in const [1, 2, 3, 4])
                    ChoiceChip(
                      label: Text(n == 1 ? 'No' : '$n×$n'),
                      selected: fx.grid == n,
                      onSelected: (_) {
                        set(() => fx.grid = n);
                        end();
                      },
                    ),
                ]),
              ),
              if (c.kind == ClipKind.video)
                SwitchListTile(
                  dense: true,
                  title: const Text('Rampa de velocidad'),
                  subtitle: const Text('Cambia la velocidad gradualmente de inicio a fin',
                      style: TextStyle(fontSize: 11)),
                  value: fx.ramp,
                  onChanged: (v) {
                    set(() {
                      fx.ramp = v;
                      c.speed = v ? (fx.rampFrom + fx.rampTo) / 2 : 1;
                    });
                    end();
                  },
                ),
              if (fx.ramp) ...[
                _slider('Velocidad inicial', '${fx.rampFrom.toStringAsFixed(2)}×',
                    fx.rampFrom, 0.1, 8, (v) => set(() {
                          fx.rampFrom = v;
                          c.speed = (fx.rampFrom + fx.rampTo) / 2;
                        }), end),
                _slider('Velocidad final', '${fx.rampTo.toStringAsFixed(2)}×',
                    fx.rampTo, 0.1, 8, (v) => set(() {
                          fx.rampTo = v;
                          c.speed = (fx.rampFrom + fx.rampTo) / 2;
                        }), end),
              ],
              if (c.kind == ClipKind.video && c.speed < 1)
                SwitchListTile(
                  dense: true,
                  title: const Text('Cámara lenta suave (interpolar fotogramas)'),
                  subtitle: const Text('Más lento al exportar',
                      style: TextStyle(fontSize: 11)),
                  value: fx.smooth,
                  onChanged: (v) {
                    set(() => fx.smooth = v);
                    end();
                  },
                ),
              _slider('Mosaico (pixelar)', pct(fx.pixelate), fx.pixelate, 0, 1,
                  (v) => set(() => fx.pixelate = v), end),
              TextButton(
                onPressed: () {
                  c.fx = ClipFx();
                  ed.touch();
                  end();
                  setS(() {});
                },
                child: const Text('Restablecer'),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text(
                  'La vista previa muestra el encuadre inicial; el movimiento completo se ve al exportar. En Android estos efectos aún no se exportan.',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}


// ---- Color profesional (tanda 3) ------------------------------------------------------

Future<void> showColorProSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final c = ed.selectedClip;
        if (c == null) return const SizedBox();
        final a = c.adjust;
        void set(void Function() f) {
          f();
          ed.touch();
          setS(() {});
        }

        void end() => ed.commit(label: 'Color');
        Widget sl(String label, String key, double min, double max, [double def = 0]) =>
            _slider(label, a.get(key, def).toStringAsFixed(2), a.get(key, def), min, max,
                (v) => set(() => a.put(key, v, def)), end);
        Widget head(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text(t, style: const TextStyle(color: kAccent, fontWeight: FontWeight.w700)),
        );
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Center(
                child: Text('Color profesional', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
              SwitchListTile(
                dense: true,
                title: const Text('Autocorrección de color'),
                value: a.auto,
                onChanged: (v) {
                  set(() => a.auto = v);
                  end();
                },
              ),
              head('Exposición y tono'),
              sl('Exposición', 'exposure', -1, 1),
              sl('Luces', 'highlights', -1, 1),
              sl('Sombras', 'shadows', -1, 1),
              sl('Blancos', 'whites', -1, 1),
              sl('Negros', 'blacks', -1, 1),
              head('Balance de color'),
              sl('Temperatura (frío ↔ cálido)', 'temp', -1, 1),
              sl('Tinte (verde ↔ magenta)', 'tint', -1, 1),
              head('Rueda de color: sombras (lift)'),
              sl('Rojo', 'lr', -0.5, 0.5),
              sl('Verde', 'lg', -0.5, 0.5),
              sl('Azul', 'lb', -0.5, 0.5),
              head('Medios (gamma)'),
              sl('Rojo', 'gr', -0.5, 0.5),
              sl('Verde', 'gg', -0.5, 0.5),
              sl('Azul', 'gb', -0.5, 0.5),
              head('Luces (gain)'),
              sl('Rojo', 'hr', -0.5, 0.5),
              sl('Verde', 'hg', -0.5, 0.5),
              sl('Azul', 'hb', -0.5, 0.5),
              head('Acabado'),
              sl('Viñeta', 'vignette', 0, 1),
              sl('Grano de película', 'grain', 0, 1),
              sl('Nitidez', 'sharpen', 0, 1),
              sl('Aberración cromática', 'aberration', 0, 1),
              sl('Limpiar ruido de vídeo', 'vdenoise', 0, 1),
              if (a.preset != FilterPreset.none)
                sl('Intensidad del filtro', 'intensity', 0, 1, 1),
              head('LUT (.cube)'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      a.lut == null ? 'Ninguna' : a.lut!.split(RegExp(r'[\\/]')).last,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final r = await FilePicker.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: ['cube'],
                      );
                      final path = r.isEmpty ? null : r.first.path;
                      if (path != null) {
                        set(() => a.lut = path);
                        end();
                      }
                    },
                    child: const Text('Importar'),
                  ),
                  if (a.lut != null)
                    IconButton(
                      icon: const Icon(Icons.close, size: 16),
                      onPressed: () {
                        set(() => a.lut = null);
                        end();
                      },
                    ),
                ]),
              ),
              head('Efectos de lente'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Wrap(spacing: 8, children: [
                  for (final e in const {
                    'none': 'Ninguno',
                    'fisheye': 'Ojo de pez',
                    'glitch': 'Glitch / RGB',
                    'vhs': 'VHS',
                  }.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: a.lens == e.key,
                      onSelected: (_) {
                        set(() => a.lens = e.key);
                        end();
                      },
                    ),
                ]),
              ),
              TextButton(
                onPressed: () {
                  c.adjust = Adjustments(preset: a.preset);
                  ed.touch();
                  end();
                  setS(() {});
                },
                child: const Text('Restablecer color'),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text('Se ve en la vista previa y en la exportación de Windows; en Android aún no.',
                    style: TextStyle(color: Colors.white54, fontSize: 11)),
              ),
            ],
          ),
        );
      },
    ),
  );
}


// ---- Texto profesional (tanda 4) ------------------------------------------------------

const _tColors = [
  0xFFFFFFFF, 0xFF000000, 0xFFFFD60A, 0xFFFF453A, 0xFF30D158,
  0xFF0A84FF, 0xFFBF5AF2, 0xFFFF9F0A, 0xFF00E5C3,
];

Widget _colorRow(int current, void Function(int) pick) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
  child: Wrap(spacing: 8, runSpacing: 8, children: [
    for (final c in _tColors)
      GestureDetector(
        onTap: () => pick(c),
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: Color(c),
            shape: BoxShape.circle,
            border: Border.all(
              color: current == c ? kAccent : Colors.white24,
              width: current == c ? 3 : 1,
            ),
          ),
        ),
      ),
  ]),
);

Future<void> showTextProSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final t = ed.selectedText;
        if (t == null) return const SizedBox();
        void set(void Function() f) {
          f();
          ed.touch();
          setS(() {});
        }

        void end() => ed.commit(label: 'Estilo de texto');
        Widget chips<T>(Map<T, String> opts, T cur, void Function(T) pick) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(spacing: 8, children: [
            for (final e in opts.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: cur == e.key,
                onSelected: (_) {
                  set(() => pick(e.key));
                  end();
                },
              ),
          ]),
        );
        Widget head(String x) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Text(x, style: const TextStyle(color: kAccent, fontWeight: FontWeight.w700)),
        );
        String pct(double v) => '${(v * 100).round()}%';
        final isBar = t.kind == 'bar';
        return DefaultTabController(
          length: 3,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.75),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const TabBar(tabs: [Tab(text: 'Estilo'), Tab(text: 'Fuente'), Tab(text: 'Animación')]),
              Flexible(
                child: TabBarView(children: [
                  ListView(children: [
                    _slider('Tamaño', pct(t.size), t.size, 0.02, 0.3, (v) => set(() => t.size = v), end),
                    _slider('Posición horizontal', pct(t.x), t.x, 0, 1, (v) => set(() => t.x = v), end),
                    _slider('Posición vertical', pct(t.y), t.y, 0, 1, (v) => set(() => t.y = v), end),
                    if (!isBar)
                      _slider('Rotación', '${t.rotation.round()}°', t.rotation, -180, 180,
                          (v) => set(() => t.rotation = v), end),
                    if (isBar) ...[
                      _slider('Ancho', pct(t.barW), t.barW, 0.1, 1, (v) => set(() => t.barW = v), end),
                      _slider('Alto', pct(t.barH), t.barH, 0.005, 0.1, (v) => set(() => t.barH = v), end),
                    ],
                    head('Color'),
                    _colorRow(t.color, (c) {
                      set(() => t.color = c);
                      end();
                    }),
                    if (!isBar) ...[
                      head('Alineación'),
                      chips<int>({0: 'Izquierda', 1: 'Centro', 2: 'Derecha'}, t.align, (v) => t.align = v),
                      _slider('Interlineado', pct(t.lineSpacing), t.lineSpacing, 0, 1,
                          (v) => set(() => t.lineSpacing = v), end),
                      _slider('Contorno', pct(t.outline), t.outline, 0, 0.15,
                          (v) => set(() => t.outline = v), end),
                      if (t.outline > 0)
                        _colorRow(t.outlineColor, (c) {
                          set(() => t.outlineColor = c);
                          end();
                        }),
                      SwitchListTile(
                        dense: true,
                        title: const Text('Sombra'),
                        value: t.shadow,
                        onChanged: (v) {
                          set(() => t.shadow = v);
                          end();
                        },
                      ),
                      SwitchListTile(
                        dense: true,
                        title: const Text('Fondo'),
                        value: t.box,
                        onChanged: (v) {
                          set(() => t.box = v);
                          end();
                        },
                      ),
                    ],
                  ]),
                  ListView(children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                      child: Row(children: [
                        const Expanded(child: Text('Fuente (se aplica al exportar en Windows)',
                            style: TextStyle(color: Colors.white54, fontSize: 11))),
                        TextButton(
                          onPressed: () async {
                            final r = await FilePicker.pickFiles(
                              type: FileType.custom,
                              allowedExtensions: ['ttf', 'otf'],
                            );
                            final path = r.isEmpty ? null : r.first.path;
                            if (path != null) {
                              await loadCustomFont(path);
                              set(() => t.font = path);
                              end();
                            }
                          },
                          child: const Text('Importar .ttf'),
                        ),
                      ]),
                    ),
                    ListTile(
                      dense: true,
                      title: const Text('Predeterminada'),
                      trailing: t.font.isEmpty ? const Icon(Icons.check, color: kAccent) : null,
                      onTap: () {
                        set(() => t.font = '');
                        end();
                      },
                    ),
                    for (final e in fontCatalog.entries)
                      ListTile(
                        dense: true,
                        title: Text(
                          '${e.value.$1}  —  Aa Bb 123',
                          style: TextStyle(fontFamily: previewFamily(e.key), fontSize: 16),
                        ),
                        trailing: t.font == e.key ? const Icon(Icons.check, color: kAccent) : null,
                        onTap: () {
                          set(() => t.font = e.key);
                          end();
                        },
                      ),
                    if (t.font.isNotEmpty && !fontCatalog.containsKey(t.font))
                      ListTile(
                        dense: true,
                        title: Text('Importada: ${t.font.split(RegExp(r'[\\/]')).last}'),
                        trailing: const Icon(Icons.check, color: kAccent),
                      ),
                  ]),
                  ListView(children: [
                    head('Entrada'),
                    chips<String>({
                      'none': 'Ninguna',
                      'fade': 'Fundido',
                      'slide': 'Deslizar',
                      'type': 'Máquina de escribir',
                      'scroll': 'Créditos (scroll)',
                    }, t.animIn, (v) => t.animIn = v),
                    head('Salida'),
                    chips<String>({'none': 'Ninguna', 'fade': 'Fundido', 'slide': 'Deslizar'},
                        t.animOut, (v) => t.animOut = v),
                    _slider('Duración de la animación', '${t.animMs} ms', t.animMs.toDouble(), 100, 2000,
                        (v) => set(() => t.animMs = v.round()), end),
                  ]),
                ]),
              ),
            ]),
          ),
        );
      },
    ),
  );
}

/// Menú de elementos de texto: texto, plantillas, contador, barra, subtítulos.
Future<void> showTextMenuSheet(
  BuildContext context,
  EditorState ed,
  Future<String?> Function() askText,
) {
  return _sheet(
    context,
    (sheetCtx) {
      Widget item(IconData i, String t, String sub, Future<void> Function() f) => ListTile(
        dense: true,
        leading: Icon(i, color: kAccent),
        title: Text(t),
        subtitle: Text(sub, style: const TextStyle(fontSize: 11)),
        onTap: () async {
          Navigator.pop(sheetCtx);
          await f();
        },
      );
      Future<void> tpl(String label, TextItem Function(String) make, {String? ask}) async {
        final txt = ask == null ? '' : (await askText() ?? '');
        if (ask != null && txt.trim().isEmpty) return;
        ed.addTextItem(make(txt));
      }

      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.75),
        child: ListView(shrinkWrap: true, children: [
          const Center(child: Text('Añadir texto', style: TextStyle(fontWeight: FontWeight.w700))),
          item(Icons.title, 'Texto', 'Título o subtítulo normal', () => tpl('t', (s) => TextItem(text: s, startMs: 0, endMs: 0), ask: 'x')),
          item(Icons.view_headline, 'Título animado', 'Entra con fundido y desliza', () => tpl('t', (s) => TextItem(text: s, startMs: 0, endMs: 0, size: 0.11, animIn: 'slide', animOut: 'fade', outline: 0.04, color: 0xFFFFD60A), ask: 'x')),
          item(Icons.subtitles, 'Tercio inferior', 'Banda con nombre abajo a la izquierda', () => tpl('t', (s) => TextItem(text: s, startMs: 0, endMs: 0, x: 0.25, y: 0.85, size: 0.05, box: true, align: 0, animIn: 'slide', animOut: 'fade'), ask: 'x')),
          item(Icons.keyboard, 'Máquina de escribir', 'Aparece letra a letra', () => tpl('t', (s) => TextItem(text: s, startMs: 0, endMs: 0, animIn: 'type', outline: 0.03), ask: 'x')),
          item(Icons.movie_filter, 'Créditos que se desplazan', 'Sube por la pantalla', () => tpl('t', (s) => TextItem(text: s, startMs: 0, endMs: 0, animIn: 'scroll', size: 0.06), ask: 'x')),
          item(Icons.timer_outlined, 'Contador / cronómetro', 'MM:SS desde el inicio del elemento', () => tpl('t', (s) => TextItem(text: '', startMs: 0, endMs: 0, kind: 'counter', size: 0.09, y: 0.12, outline: 0.04))),
          item(Icons.linear_scale, 'Barra de progreso', 'Se llena durante su duración', () => tpl('t', (s) => TextItem(text: '', startMs: 0, endMs: 0, kind: 'bar', y: 0.94, color: 0xFF00E5C3))),
          const Divider(),
          item(Icons.file_open, 'Importar subtítulos (.srt / .vtt)', 'Crea un texto por cada línea', () async {
            final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['srt', 'vtt']);
            final path = r.isEmpty ? null : r.first.path;
            if (path == null) return;
            final n = ed.importSubtitles(await File(path).readAsString());
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$n subtítulos importados')));
            }
          }),
          item(Icons.save_alt, 'Exportar subtítulos (.srt)', 'Guarda los textos como archivo SRT', () async {
            final du = await FilePicker.pickDirectory();
            if (du == null) return;
            final dir = du.toFilePath(windows: Platform.isWindows);
            final f = File('$dir${Platform.pathSeparator}${ed.project.name}.srt');
            await f.writeAsString(ed.exportSrt());
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Guardado: ${f.path}')));
            }
          }),
        ]),
      );
    },
  );
}


// ---- Audio profesional (tanda 5) ------------------------------------------------------

Future<void> showAudioProSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final a = ed.selectedAudio;
        final c = ed.selectedClip;
        final fx = a?.fx ?? c?.afx;
        if (fx == null) return const SizedBox();
        void set(void Function() f) {
          f();
          ed.touch();
          setS(() {});
        }

        void end() => ed.commit(label: 'Audio');
        String db(double v) => '${v.toStringAsFixed(1)} dB';
        Widget head(String x) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text(x, style: const TextStyle(color: kAccent, fontWeight: FontWeight.w700)),
        );
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: ListView(shrinkWrap: true, children: [
            const Center(child: Text('Audio profesional', style: TextStyle(fontWeight: FontWeight.w700))),
            head('Ecualizador'),
            _slider('Graves', db(fx.bass), fx.bass, -12, 12, (v) => set(() => fx.bass = v), end),
            _slider('Medios', db(fx.mid), fx.mid, -12, 12, (v) => set(() => fx.mid = v), end),
            _slider('Agudos', db(fx.treble), fx.treble, -12, 12, (v) => set(() => fx.treble = v), end),
            head('Limpieza'),
            _slider('Reducción de ruido', '${(fx.denoise * 100).round()}%', fx.denoise, 0, 1,
                (v) => set(() => fx.denoise = v), end),
            SwitchListTile(
              dense: true,
              title: const Text('Compresor y limitador'),
              value: fx.compress,
              onChanged: (v) {
                set(() => fx.compress = v);
                end();
              },
            ),
            SwitchListTile(
              dense: true,
              title: const Text('Normalizar volumen (-16 LUFS)'),
              value: fx.normalize,
              onChanged: (v) {
                set(() => fx.normalize = v);
                end();
              },
            ),
            head('Voz y espacio'),
            _slider('Tono (semitonos)', fx.pitch.toStringAsFixed(1), fx.pitch, -12, 12,
                (v) => set(() => fx.pitch = v), end),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Wrap(spacing: 8, children: [
                for (final e in const {
                  'none': 'Normal',
                  'deep': 'Grave',
                  'high': 'Agudo',
                  'robot': 'Robot',
                  'telephone': 'Teléfono',
                  'radio': 'Radio',
                  'echo': 'Eco',
                }.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: fx.voice == e.key,
                    onSelected: (_) {
                      set(() => fx.voice = e.key);
                      end();
                    },
                  ),
              ]),
            ),
            _slider('Reverberación', '${(fx.reverb * 100).round()}%', fx.reverb, 0, 1,
                (v) => set(() => fx.reverb = v), end),
            _slider('Panorama (izq. ↔ der.)', fx.pan.toStringAsFixed(2), fx.pan, -1, 1,
                (v) => set(() => fx.pan = v), end),
            SwitchListTile(
              dense: true,
              title: const Text('Mezclar a mono'),
              value: fx.mono,
              onChanged: (v) {
                set(() => fx.mono = v);
                end();
              },
            ),
            if (a != null) ...[
              head('Música'),
              _slider('Velocidad del audio', '${fx.speed.toStringAsFixed(2)}×', fx.speed, 0.5, 2,
                  (v) => set(() => fx.speed = v), end),
              SwitchListTile(
                dense: true,
                title: const Text('Ducking automático'),
                subtitle: const Text('Baja esta pista cuando hay voz en el vídeo',
                    style: TextStyle(fontSize: 11)),
                value: a.duck,
                onChanged: (v) {
                  set(() => a.duck = v);
                  end();
                },
              ),
              ListTile(
                dense: true,
                title: Text('Volumen animado (${a.volKeys.length} puntos)'),
                subtitle: const Text('Pulsa para añadir un punto con el volumen actual en el cursor',
                    style: TextStyle(fontSize: 11)),
                trailing: a.volKeys.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () {
                          set(() => a.volKeys.clear());
                          end();
                        },
                      ),
                onTap: () {
                  final rel = (ed.playheadMs - a.startMs).clamp(0, a.durationMs);
                  a.volKeys.removeWhere((k) => (k.ms - rel).abs() < 40);
                  a.volKeys.add(Keyframe(ms: rel, opacity: a.volume));
                  a.volKeys.sort((x, y) => x.ms.compareTo(y.ms));
                  set(() {});
                  end();
                },
              ),
            ],
            TextButton(
              onPressed: () {
                if (a != null) {
                  a.fx = AudioFx();
                } else {
                  c!.afx = AudioFx();
                }
                ed.touch();
                end();
                setS(() {});
              },
              child: const Text('Restablecer'),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text('Los efectos se aplican al exportar en Windows (no se oyen en la vista previa). En Android aún no.',
                  style: TextStyle(color: Colors.white54, fontSize: 11)),
            ),
          ]),
        );
      },
    ),
  );
}


// ---- Automatización (tanda 8) -------------------------------------------------------

Future<void> showAutoSheet(BuildContext context, EditorState ed,
    Future<String?> Function() askText) {
  return _sheet(
    context,
    (sheetCtx) {
      void toast(String m) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
        }
      }

      Widget item(IconData i, String t, String sub, Future<void> Function() f) => ListTile(
        dense: true,
        leading: Icon(i, color: kAccent),
        title: Text(t),
        subtitle: Text(sub, style: const TextStyle(fontSize: 11)),
        onTap: () async {
          Navigator.pop(sheetCtx);
          await f();
        },
      );
      return Column(mainAxisSize: MainAxisSize.min, children: [
        const Center(child: Text('Automatización', style: TextStyle(fontWeight: FontWeight.w700))),
        item(Icons.content_cut, 'Cortar por escenas', 'Divide el clip en cada cambio de plano', () async {
          final n = await ed.autoSplitScenes();
          toast(n == 0 ? 'No se detectaron cambios de escena' : '$n cortes añadidos');
        }),
        item(Icons.volume_off, 'Quitar silencios', 'Elimina los tramos sin sonido del clip', () async {
          final n = await ed.removeSilences();
          toast(n == 0 ? 'No se encontraron silencios' : '$n silencios eliminados');
        }),
        item(Icons.music_note, 'Marcar el ritmo (beats)', 'Pone marcadores en los golpes del audio seleccionado', () async {
          final n = await ed.beatMarkers();
          toast(n == 0 ? 'No se detectaron golpes de ritmo' : '$n marcadores de ritmo');
        }),
        if (Platform.isWindows)
          item(Icons.record_voice_over, 'Texto a voz', 'Crea una locución con la voz de Windows', () async {
            final t = await askText();
            if (t == null || t.trim().isEmpty) return;
            final ok = await ed.addSpeech(t);
            toast(ok ? 'Locución añadida' : 'No se pudo generar la voz');
          }),
        item(Icons.photo_camera_outlined, 'Guardar fotograma como imagen', 'PNG del fotograma bajo el cabezal', () async {
          final du = await FilePicker.pickDirectory();
          if (du == null) return;
          final out = await ed.exportFrame(du.toFilePath(windows: Platform.isWindows));
          toast(out == null ? 'No se pudo guardar' : 'Guardado: $out');
        }),
      ]);
    },
  );
}
