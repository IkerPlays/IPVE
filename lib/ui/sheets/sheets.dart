import 'package:material_ui/material_ui.dart';

import '../../models/project.dart';
import '../../state/editor_state.dart';
import '../theme.dart';

Future<String?> askText(
  BuildContext context, {
  required String title,
  String initial = '',
  bool multiline = true,
}) {
  final ctl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctl,
        autofocus: true,
        minLines: 1,
        maxLines: multiline ? 5 : 1,
        decoration: const InputDecoration(border: OutlineInputBorder()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, ctl.text),
          child: const Text('Aceptar'),
        ),
      ],
    ),
  );
}

Widget _labeled(String label, String value, Widget slider) => Padding(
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
      slider,
    ],
  ),
);

Future<void> _sheet(
  BuildContext context,
  EditorState ed,
  WidgetBuilder builder,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: builder(ctx),
      ),
    ),
  );
}

Future<void> showSpeedSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    ed,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final c = ed.selectedClip;
        if (c == null) return const SizedBox();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _labeled(
              'Velocidad',
              '${c.speed.toStringAsFixed(2)}×',
              Slider(
                min: 0.1,
                max: 8,
                divisions: 79,
                value: c.speed.clamp(0.1, 8),
                onChanged: (v) {
                  ed.editClip(
                    (c) => c.speed = (v * 20).round() / 20,
                    commitNow: false,
                  );
                  setS(() {});
                },
                onChangeEnd: (_) => ed.commit(),
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final s in [0.25, 0.5, 1.0, 1.5, 2.0, 4.0])
                  ActionChip(
                    label: Text('$s×'),
                    onPressed: () {
                      ed.editClip((c) => c.speed = s);
                      setS(() {});
                    },
                  ),
              ],
            ),
          ],
        );
      },
    ),
  );
}

Future<void> showClipVolumeSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    ed,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final c = ed.selectedClip;
        if (c == null) return const SizedBox();
        return _labeled(
          'Volumen',
          '${(c.volume * 100).round()}%',
          Slider(
            min: 0,
            max: 2,
            value: c.volume.clamp(0, 2),
            onChanged: (v) {
              ed.editClip((c) => c.volume = v, commitNow: false);
              setS(() {});
            },
            onChangeEnd: (_) => ed.commit(),
          ),
        );
      },
    ),
  );
}

Future<void> showAudioVolumeSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    ed,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final a = ed.selectedAudio;
        if (a == null) return const SizedBox();
        return _labeled(
          'Volumen',
          '${(a.volume * 100).round()}%',
          Slider(
            min: 0,
            max: 2,
            value: a.volume.clamp(0, 2),
            onChanged: (v) {
              ed.editAudio((a) => a.volume = v, commitNow: false);
              setS(() {});
            },
            onChangeEnd: (_) => ed.commit(),
          ),
        );
      },
    ),
  );
}

Future<void> showAdjustSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    ed,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final c = ed.selectedClip;
        if (c == null) return const SizedBox();
        Widget row(
          String label,
          double value,
          double min,
          double max,
          void Function(Adjustments a, double v) set,
        ) {
          return _labeled(
            label,
            value.toStringAsFixed(2),
            Slider(
              min: min,
              max: max,
              value: value.clamp(min, max),
              onChanged: (v) {
                ed.editClip((c) => set(c.adjust, v), commitNow: false);
                setS(() {});
              },
              onChangeEnd: (_) => ed.commit(),
            ),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            row(
              'Brillo',
              c.adjust.brightness,
              -1,
              1,
              (a, v) => a.brightness = v,
            ),
            row(
              'Contraste',
              c.adjust.contrast,
              -1,
              1,
              (a, v) => a.contrast = v,
            ),
            row(
              'Saturación',
              c.adjust.saturation,
              -1,
              1,
              (a, v) => a.saturation = v,
            ),
            row('Desenfoque', c.adjust.blur, 0, 20, (a, v) => a.blur = v),
            TextButton(
              onPressed: () {
                ed.editClip(
                  (c) => c.adjust = Adjustments(preset: c.adjust.preset),
                );
                setS(() {});
              },
              child: const Text('Restablecer'),
            ),
          ],
        );
      },
    ),
  );
}

Future<void> showFilterSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    ed,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final c = ed.selectedClip;
        if (c == null) return const SizedBox();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final p in FilterPreset.values)
                ChoiceChip(
                  label: Text(p.label),
                  selected: c.adjust.preset == p,
                  onSelected: (_) {
                    ed.editClip((c) => c.adjust.preset = p);
                    setS(() {});
                  },
                ),
            ],
          ),
        );
      },
    ),
  );
}

Future<void> showFadeSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    ed,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final c = ed.selectedClip;
        if (c == null) return const SizedBox();
        final maxFade = (c.durationMs / 2).clamp(100, 5000).toDouble();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _labeled(
              'Fundido de entrada',
              '${(c.fadeInMs / 1000).toStringAsFixed(1)} s',
              Slider(
                min: 0,
                max: maxFade,
                value: c.fadeInMs.toDouble().clamp(0, maxFade),
                onChanged: (v) {
                  ed.editClip((c) => c.fadeInMs = v.round(), commitNow: false);
                  setS(() {});
                },
                onChangeEnd: (_) => ed.commit(),
              ),
            ),
            _labeled(
              'Fundido de salida',
              '${(c.fadeOutMs / 1000).toStringAsFixed(1)} s',
              Slider(
                min: 0,
                max: maxFade,
                value: c.fadeOutMs.toDouble().clamp(0, maxFade),
                onChanged: (v) {
                  ed.editClip((c) => c.fadeOutMs = v.round(), commitNow: false);
                  setS(() {});
                },
                onChangeEnd: (_) => ed.commit(),
              ),
            ),
          ],
        );
      },
    ),
  );
}

Future<void> showAspectSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    ed,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final a in aspectPresets)
                ChoiceChip(
                  label: Text(a.label),
                  selected:
                      ed.project.aspectW == a.w && ed.project.aspectH == a.h,
                  onSelected: (_) {
                    ed.setAspect(a.w, a.h);
                    setS(() {});
                  },
                ),
            ],
          ),
        );
      },
    ),
  );
}

const _textColors = <int>[
  0xFFFFFFFF,
  0xFF000000,
  0xFFFFD60A,
  0xFFFF453A,
  0xFF30D158,
  0xFF0A84FF,
  0xFFBF5AF2,
  0xFFFF9F0A,
  0xFF00E5C3,
];

Future<void> showTextStyleSheet(BuildContext context, EditorState ed) {
  return _sheet(
    context,
    ed,
    (_) => StatefulBuilder(
      builder: (ctx, setS) {
        final t = ed.selectedText;
        if (t == null) return const SizedBox();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _labeled(
              'Tamaño',
              '${(t.size * 100).round()}%',
              Slider(
                min: 0.02,
                max: 0.25,
                value: t.size.clamp(0.02, 0.25),
                onChanged: (v) {
                  ed.editText((t) => t.size = v, commitNow: false);
                  setS(() {});
                },
                onChangeEnd: (_) => ed.commit(),
              ),
            ),
            _labeled(
              'Posición horizontal',
              '${(t.x * 100).round()}%',
              Slider(
                min: 0,
                max: 1,
                value: t.x.clamp(0, 1),
                onChanged: (v) {
                  ed.editText((t) => t.x = v, commitNow: false);
                  setS(() {});
                },
                onChangeEnd: (_) => ed.commit(),
              ),
            ),
            _labeled(
              'Posición vertical',
              '${(t.y * 100).round()}%',
              Slider(
                min: 0,
                max: 1,
                value: t.y.clamp(0, 1),
                onChanged: (v) {
                  ed.editText((t) => t.y = v, commitNow: false);
                  setS(() {});
                },
                onChangeEnd: (_) => ed.commit(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final c in _textColors)
                          GestureDetector(
                            onTap: () {
                              ed.editText((t) => t.color = c);
                              setS(() {});
                            },
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: Color(c),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: t.color == c
                                      ? kAccent
                                      : Colors.white24,
                                  width: t.color == c ? 3 : 1,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilterChip(
                    label: const Text('Fondo'),
                    selected: t.box,
                    onSelected: (v) {
                      ed.editText((t) => t.box = v);
                      setS(() {});
                    },
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}
