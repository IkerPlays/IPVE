import 'package:material_ui/material_ui.dart';

const kAccent = Color(0xFF00E5C3);
const kAccent2 = Color(0xFF7C5CFF);
const kBg = Color(0xFF0E0F13);
const kPanel = Color(0xFF171921);
const kPanelHi = Color(0xFF20232E);
const kVideoTrack = Color(0xFF2B3A67);
const kAudioTrack = Color(0xFF1F6F5C);
const kTextTrack = Color(0xFF8A5A14);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: kAccent,
    brightness: Brightness.dark,
  ).copyWith(surface: kPanel, primary: kAccent, secondary: kAccent2);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: kBg,
    appBarTheme: const AppBarTheme(
      backgroundColor: kBg,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    dialogTheme: const DialogThemeData(backgroundColor: kPanelHi),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: kPanelHi,
      showDragHandle: true,
    ),
    sliderTheme: const SliderThemeData(
      trackHeight: 3,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
      overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        foregroundColor: Colors.black,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: kPanel,
      selectedColor: kAccent.withValues(alpha: 0.22),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      labelStyle: const TextStyle(fontSize: 12.5),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: kPanelHi,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white12),
      ),
      textStyle: const TextStyle(color: Colors.white, fontSize: 12),
      waitDuration: const Duration(milliseconds: 500),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: kPanelHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: WidgetStateProperty.all(5),
      radius: const Radius.circular(3),
      thumbColor: WidgetStateProperty.all(Colors.white24),
    ),
    dividerTheme: const DividerThemeData(color: Colors.white10, space: 16),
    visualDensity: VisualDensity.adaptivePlatformDensity,
  );
}

String formatMs(int ms, {bool fraction = false}) {
  final total = ms < 0 ? 0 : ms;
  final m = total ~/ 60000;
  final s = (total ~/ 1000) % 60;
  final base =
      '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  if (!fraction) return base;
  final cs = (total % 1000) ~/ 10;
  return '$base.${cs.toString().padLeft(2, '0')}';
}

/// Timecode con fotogramas: MM:SS:FF.
String formatTimecode(int ms, int fps) {
  final total = ms < 0 ? 0 : ms;
  final m = total ~/ 60000;
  final s = (total ~/ 1000) % 60;
  final f = ((total % 1000) * fps / 1000).floor();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(m)}:${two(s)}:${two(f)}';
}
