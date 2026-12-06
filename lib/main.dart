import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_fonts/google_fonts.dart';

import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';
import 'services/favorites_store.dart';
import 'services/notification_service.dart';
import 'services/prefs_store.dart';
import 'services/recents_store.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FavoritesStore.instance.load();
  await RecentsStore.instance.load();
  await PrefsStore.instance.load();
  try {
    await NotificationService.instance.init();
  } catch (_) {/* sin notificaciones, la app sigue funcionando */}
  runApp(const BusApp());
}

class BusApp extends StatelessWidget {
  const BusApp({super.key});

  @override
  Widget build(BuildContext context) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: Rosa.principal,
        primary: Rosa.principal,
        secondary: Rosa.oscuro,
        surface: Rosa.fondo,
      ),
      scaffoldBackgroundColor: Rosa.fondo,
      dividerColor: Rosa.tarjeta,
    );
    return MaterialApp(
      title: 'Bus a Tiempo',
      debugShowCheckedModeBanner: false,
      // Calendario, reloj y textos del sistema en español.
      locale: const Locale('es', 'ES'),
      supportedLocales: const [Locale('es', 'ES')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      themeMode: ThemeMode.light,
      theme: base.copyWith(
        // Inter, la misma tipografía que usa Pilo
        textTheme: GoogleFonts.interTextTheme(base.textTheme).apply(
          bodyColor: Rosa.texto,
          displayColor: Rosa.texto,
        ),
      ),
      home: PrefsStore.instance.onboarded ? const HomeScreen() : const OnboardingScreen(),
    );
  }
}
