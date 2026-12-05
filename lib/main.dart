import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'services/app_settings.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await AppSettings.load();
  // Límite de caché de imágenes (miniaturas, ondas): evita crecer sin control.
  PaintingBinding.instance.imageCache
    ..maximumSize = 120
    ..maximumSizeBytes = 48 << 20;
  runApp(const IpveApp());
}

class IpveApp extends StatelessWidget {
  const IpveApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'IPVE',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const HomePage(),
    );
  }
}
