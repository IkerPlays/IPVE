import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ShortcutAction {
  playPause('Reproducir / Pausar', 'space'),
  split('Dividir en el cabezal', 's'),
  delete('Eliminar selección', 'delete'),
  undo('Deshacer', 'ctrl+z'),
  redo('Rehacer', 'ctrl+y'),
  duplicate('Duplicar', 'ctrl+d'),
  addMarker('Añadir marcador', 'm'),
  trimStart('Recortar inicio al cabezal', 'i'),
  trimEnd('Recortar final al cabezal', 'o'),
  frameBack('Fotograma atrás', 'arrow left'),
  frameForward('Fotograma adelante', 'arrow right'),
  secondBack('1 segundo atrás', 'shift+arrow left'),
  secondForward('1 segundo adelante', 'shift+arrow right'),
  toStart('Ir al inicio', 'home'),
  toEnd('Ir al final', 'end'),
  prevMarker('Marcador anterior', 'ctrl+arrow left'),
  nextMarker('Marcador siguiente', 'ctrl+arrow right'),
  copyAdjust('Copiar ajustes del clip', 'ctrl+shift+c'),
  pasteAdjust('Pegar ajustes', 'ctrl+shift+v'),
  freeze('Congelar fotograma', 'f'),
  toggleSnap('Activar/desactivar imán', 'n'),
  zoomIn('Acercar línea de tiempo', 'ctrl+equal'),
  zoomOut('Alejar línea de tiempo', 'ctrl+minus');

  final String label;
  final String defaultKey;
  const ShortcutAction(this.label, this.defaultKey);
}

/// Atajos de teclado personalizables (Windows).
class ShortcutService {
  static final Map<ShortcutAction, String> bindings = {
    for (final a in ShortcutAction.values) a: a.defaultKey,
  };

  static Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    for (final a in ShortcutAction.values) {
      final v = sp.getString('shortcut_${a.name}');
      if (v != null) bindings[a] = v;
    }
  }

  static Future<void> set(ShortcutAction a, String combo) async {
    bindings[a] = combo;
    await (await SharedPreferences.getInstance()).setString(
      'shortcut_${a.name}',
      combo,
    );
  }

  static Future<void> reset() async {
    final sp = await SharedPreferences.getInstance();
    for (final a in ShortcutAction.values) {
      await sp.remove('shortcut_${a.name}');
      bindings[a] = a.defaultKey;
    }
  }

  /// Convierte un evento en una combinación normalizada, p.ej. "ctrl+shift+z".
  static String? combo(KeyEvent e) {
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.controlLeft ||
        key == LogicalKeyboardKey.controlRight ||
        key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight ||
        key == LogicalKeyboardKey.altLeft ||
        key == LogicalKeyboardKey.altRight ||
        key == LogicalKeyboardKey.metaLeft ||
        key == LogicalKeyboardKey.metaRight) {
      return null;
    }
    final hk = HardwareKeyboard.instance;
    final label = key.keyLabel.isEmpty ? key.debugName ?? '' : key.keyLabel;
    final name = switch (key) {
      LogicalKeyboardKey.space => 'space',
      LogicalKeyboardKey.equal => 'equal',
      LogicalKeyboardKey.minus => 'minus',
      LogicalKeyboardKey.numpadAdd => 'equal',
      LogicalKeyboardKey.numpadSubtract => 'minus',
      _ => label.toLowerCase(),
    };
    return [
      if (hk.isControlPressed) 'ctrl',
      if (hk.isShiftPressed) 'shift',
      if (hk.isAltPressed) 'alt',
      name,
    ].join('+');
  }

  static ShortcutAction? match(KeyEvent e) {
    final c = combo(e);
    if (c == null) return null;
    for (final entry in bindings.entries) {
      if (entry.value == c) return entry.key;
    }
    return null;
  }
}
