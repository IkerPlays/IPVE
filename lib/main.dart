import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'ui/home_page.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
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
