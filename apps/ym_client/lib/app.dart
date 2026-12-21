import 'package:material_ui/material_ui.dart';

import 'screens/home_screen.dart';
import 'services/storage_service.dart';

class YmControlApp extends StatelessWidget {
  final StorageService? storage;

  const YmControlApp({super.key, this.storage});

  @override
  Widget build(BuildContext context) {
    final store = storage ?? StorageService();
    return MaterialApp(
      title: 'YM Control',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0EA5E9),
          brightness: Brightness.dark,
        ),
      ),
      home: HomeScreen(storage: store),
    );
  }
}
