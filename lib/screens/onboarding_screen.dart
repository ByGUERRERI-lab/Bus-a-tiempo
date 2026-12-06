import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../services/notification_service.dart';
import '../services/prefs_store.dart';
import '../services/web_push.dart';
import '../theme.dart';
import 'home_screen.dart';
import 'widgets.dart';

/// Guía de la primera vez: qué hace la app y por qué pide permisos.
class OnboardingScreen extends StatefulWidget {
  /// true si se abre desde Ajustes ("Ver la guía"): al terminar, vuelve atrás.
  final bool replay;
  const OnboardingScreen({super.key, this.replay = false});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _Page {
  final IconData icon;
  final String title;
  final String text;
  const _Page(this.icon, this.title, this.text);
}

const _pages = [
  _Page(Icons.directions_bus_rounded, 'Bienvenido a\nBus a Tiempo',
      'Sepa exactamente cuándo llega su autobús o su metro, en tiempo real y sin registrarse.'),
  _Page(Icons.favorite_rounded, 'Todo a un toque',
      'Guarde sus paradas con el corazón, su casa y su universidad: al abrir la app '
          'tendrá su próximo autobús y la ruta para volver.'),
  _Page(Icons.notifications_active_rounded, 'Le avisamos a tiempo',
      'Toque la campana de un autobús y le avisaremos antes de que llegue, '
          'aunque tenga la app cerrada.'),
];

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _controller = PageController();
  int _page = 0;
  bool _asking = false;

  int get _total => _pages.length + 1; // + página de permisos

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    _controller.nextPage(
        duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
  }

  Future<void> _finish() async {
    await PrefsStore.instance.setOnboarded(true);
    if (!mounted) return;
    if (widget.replay) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).pushReplacement(PageRouteBuilder(
        pageBuilder: (_, __, ___) => const HomeScreen(),
        transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
      ));
    }
  }

  Future<void> _allow() async {
    // En la web, el permiso de notificaciones hay que pedirlo en este mismo toque.
    final webPerm = kIsWeb ? WebPush.instance.beginPermission() : null;
    setState(() => _asking = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        await Geolocator.requestPermission();
      }
    } catch (_) {}
    try {
      if (kIsWeb) {
        await webPerm;
      } else {
        await NotificationService.instance.requestPermission();
      }
    } catch (_) {}
    await _finish();
  }

  @override
  Widget build(BuildContext context) {
    final last = _page == _total - 1;
    return Scaffold(
      backgroundColor: Rosa.fondo,
      body: SafeArea(
        child: Column(children: [
          // Saltar
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 8, 12, 0),
              child: TextButton(
                onPressed: last ? null : _finish,
                child: Text(last ? '' : 'Saltar',
                    style: const TextStyle(color: Rosa.texto, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
          Expanded(
            child: PageView(
              controller: _controller,
              onPageChanged: (i) => setState(() => _page = i),
              children: [
                for (final p in _pages) _info(p),
                _permissions(),
              ],
            ),
          ),
          // Puntos
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < _total; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                margin: const EdgeInsets.symmetric(horizontal: 4),
                width: i == _page ? 26 : 8,
                height: 8,
                decoration: BoxDecoration(
                  color: i == _page ? Rosa.principal : Rosa.claro,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
          ]),
          const SizedBox(height: 22),
          // Botón principal
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
            child: SizedBox(
              width: double.infinity,
              height: 58,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: last ? Rosa.principal : Rosa.oscuro,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                ),
                onPressed: _asking ? null : (last ? _allow : _next),
                child: _asking
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                    : Text(last ? 'Activar y empezar' : 'Siguiente',
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
          SizedBox(
            height: 44,
            child: last
                ? TextButton(
                    onPressed: _asking ? null : _finish,
                    child: Text('Ahora no',
                        style: TextStyle(color: Rosa.texto.withValues(alpha: 0.6))),
                  )
                : null,
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  Widget _info(_Page p) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 150,
              height: 150,
              decoration: BoxDecoration(
                gradient: Rosa.degradado,
                borderRadius: BorderRadius.circular(44),
                boxShadow: [
                  BoxShadow(
                    color: Rosa.principal.withValues(alpha: 0.3),
                    blurRadius: 30,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Icon(p.icon, size: 72, color: Colors.white),
            ),
            const SizedBox(height: 40),
            BigTitle(p.title, size: 32, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Text(p.text,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 17, height: 1.45, color: Rosa.texto.withValues(alpha: 0.75))),
          ],
        ),
      );

  Widget _permissions() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Center(child: BigTitle('Dos permisos\ny listo', size: 32, textAlign: TextAlign.center)),
            const SizedBox(height: 10),
            Center(
              child: Text('Puede cambiarlos cuando quiera en los ajustes del móvil.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: Rosa.texto.withValues(alpha: 0.6))),
            ),
            const SizedBox(height: 30),
            _perm(Icons.my_location_rounded, 'Ubicación',
                'Para mostrarle las paradas que tiene cerca y la ruta a pie.'),
            const SizedBox(height: 14),
            _perm(Icons.notifications_rounded, 'Notificaciones',
                'Para avisarle cuando su autobús esté a punto de llegar.'),
          ],
        ),
      );

  Widget _perm(IconData icon, String title, String text) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(Rosa.radio),
          boxShadow: Rosa.sombra,
        ),
        child: Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(color: Rosa.claro, shape: BoxShape.circle),
            child: Icon(icon, color: Rosa.principal),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 3),
              Text(text,
                  style: TextStyle(
                      fontSize: 14, height: 1.35, color: Rosa.texto.withValues(alpha: 0.7))),
            ]),
          ),
        ]),
      );
}
