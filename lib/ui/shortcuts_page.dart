import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/shortcuts.dart';
import 'theme.dart';

/// Pantalla para ver y cambiar los atajos de teclado (Windows).
class ShortcutsPage extends StatefulWidget {
  const ShortcutsPage({super.key});

  @override
  State<ShortcutsPage> createState() => _ShortcutsPageState();
}

class _ShortcutsPageState extends State<ShortcutsPage> {
  Future<void> _capture(ShortcutAction a) async {
    final combo = await showDialog<String>(
      context: context,
      builder: (ctx) => Focus(
        autofocus: true,
        onKeyEvent: (_, e) {
          if (e is! KeyDownEvent) return KeyEventResult.handled;
          final c = ShortcutService.combo(e);
          if (c != null) Navigator.pop(ctx, c);
          return KeyEventResult.handled;
        },
        child: AlertDialog(
          title: Text(a.label),
          content: const Text(
            'Pulsa la combinación de teclas que quieras usar…',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
          ],
        ),
      ),
    );
    if (combo != null) {
      await ShortcutService.set(a, combo);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Atajos de teclado'),
        actions: [
          TextButton(
            onPressed: () async {
              await ShortcutService.reset();
              if (mounted) setState(() {});
            },
            child: const Text('Restablecer'),
          ),
        ],
      ),
      body: ListView(
        children: [
          for (final a in ShortcutAction.values)
            ListTile(
              title: Text(a.label),
              trailing: Chip(
                label: Text(
                  ShortcutService.bindings[a]!.toUpperCase(),
                  style: const TextStyle(color: kAccent, fontSize: 12),
                ),
              ),
              onTap: () => _capture(a),
            ),
        ],
      ),
    );
  }
}
