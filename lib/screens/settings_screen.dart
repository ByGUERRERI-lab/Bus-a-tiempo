import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/emt_api.dart';
import '../config/emt_keys.dart';
import '../services/notification_service.dart';
import '../services/prefs_store.dart';
import 'home_shortcuts.dart';
import 'onboarding_screen.dart';
import '../services/web_push.dart';
import '../services/recents_store.dart';
import '../theme.dart';
import 'widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _demo = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _demo = p.getBool(EmtApi.demoPrefKey) ?? false);
    });
  }

  Future<void> _setDemo(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(EmtApi.demoPrefKey, v);
    setState(() => _demo = v);
  }

  @override
  Widget build(BuildContext context) {
    final gps = kIsWeb || EmtKeys.configured;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 120),
      children: [
        const BigTitle('Ajustes', size: 36),
        const SizedBox(height: 18),

        // Estado del servicio
        _Card(
          icon: gps ? Icons.gps_fixed_rounded : Icons.schedule_rounded,
          title: gps ? 'Seguimiento GPS activado' : 'Tiempos en tiempo real',
          text: gps
              ? 'La aplicación se conecta directamente con EMT Madrid y muestra '
                  'la posición real de los autobuses. No es necesario registrarse.'
              : 'Los tiempos de llegada proceden del Consorcio Regional de '
                  'Transportes de Madrid. No es necesario registrarse.',
        ),
        const SizedBox(height: 14),

        // Modo demo
        Container(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(Rosa.radio),
            boxShadow: Rosa.sombra,
          ),
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            activeThumbColor: Colors.white,
            activeTrackColor: Rosa.principal,
            title: const Text('Modo demostración',
                style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Datos simulados para presentaciones sin conexión'),
            value: _demo,
            onChanged: _setDemo,
          ),
        ),
        const SizedBox(height: 14),

        // Avisos: con cuánta antelación
        ListenableBuilder(
          listenable: PrefsStore.instance,
          builder: (context, _) => Container(
            padding: const EdgeInsets.fromLTRB(20, 18, 16, 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(Rosa.radio),
              boxShadow: Rosa.sombra,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(children: [
                  Icon(Icons.alarm_rounded, color: Rosa.principal),
                  SizedBox(width: 10),
                  Text('Avisarme antes de que llegue',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5)),
                ]),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final m in const [1, 3, 5, 10])
                    ChoiceChip(
                      label: Text('$m min'),
                      selected: PrefsStore.instance.alertMinutes == m,
                      showCheckmark: false,
                      selectedColor: Rosa.principal,
                      backgroundColor: Rosa.fondo,
                      side: BorderSide.none,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      labelStyle: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: PrefsStore.instance.alertMinutes == m ? Colors.white : Rosa.texto,
                      ),
                      onSelected: (_) => PrefsStore.instance.setAlertMinutes(m),
                    ),
                ]),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  activeTrackColor: Rosa.principal,
                  value: PrefsStore.instance.addWalk,
                  onChanged: PrefsStore.instance.setAddWalk,
                  title: const Text('Contar el tiempo andando',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
                  subtitle: const Text(
                      'Suma lo que tarda en llegar a pie a la parada, para avisarle '
                      'justo cuando tenga que salir.'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // Casa y universidad
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(Rosa.radio),
            boxShadow: Rosa.sombra,
          ),
          padding: const EdgeInsets.only(bottom: 12),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 2),
                child: Text('Casa y universidad',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5)),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 0),
                child: Text('Mantenga pulsado un botón para cambiar o quitar la dirección.',
                    style: TextStyle(fontSize: 12.5, color: Colors.black54)),
              ),
              TripShortcuts(),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Guía
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(Rosa.radio),
            boxShadow: Rosa.sombra,
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(20, 6, 12, 6),
            leading: const Icon(Icons.auto_stories_rounded, color: Rosa.principal),
            title: const Text('Ver la guía de inicio',
                style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Cómo funciona la aplicación, en cuatro pasos.'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const OnboardingScreen(replay: true))),
          ),
        ),
        const SizedBox(height: 14),

        // Prueba de avisos
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(Rosa.radio),
            boxShadow: Rosa.sombra,
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(20, 6, 12, 6),
            leading: const Icon(Icons.notifications_active_rounded,
                color: Rosa.principal),
            title: const Text('Probar avisos',
                style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Envía un aviso ahora y otro a los 30 segundos. '
                'Cierre la app o bloquee el móvil para comprobar el segundo.'),
            onTap: () async {
              String state;
              if (kIsWeb) {
                // El permiso se pide justo al tocar (lo exige Safari).
                final perm = WebPush.instance.beginPermission();
                state = await WebPush.instance.test(perm);
              } else {
                await NotificationService.instance.testAlerts();
                state = await NotificationService.instance.diagnose();
              }
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                duration: const Duration(seconds: 8),
                content: Text(state),
              ));
            },
          ),
        ),
        const SizedBox(height: 14),

        // Historial
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(Rosa.radio),
            boxShadow: Rosa.sombra,
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(20, 6, 12, 6),
            leading: const Icon(Icons.history_rounded, color: Rosa.principal),
            title: const Text('Borrar paradas recientes',
                style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Elimina el historial de consultas de este dispositivo'),
            onTap: () async {
              await RecentsStore.instance.clear();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Historial eliminado.')));
            },
          ),
        ),
        const SizedBox(height: 14),

        // Fuentes de datos
        const _Card(
          icon: Icons.info_outline_rounded,
          title: 'Fuentes de datos',
          text: 'EMT Madrid (MobilityLabs) · Metro y autobuses: Consorcio Regional de Transportes '
              'de Madrid · Mapa: © colaboradores de OpenStreetMap · Rutas a pie: OSRM · Lugares y direcciones: Photon y Nominatim (OpenStreetMap).',
        ),
        const SizedBox(height: 28),
        Center(
          child: Text('Bus a Tiempo · Versión 6.9',
              style: TextStyle(fontSize: 12, color: Rosa.texto.withValues(alpha: 0.45))),
        ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  const _Card({required this.icon, required this.title, required this.text});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(Rosa.radio),
          boxShadow: Rosa.sombra,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: const BoxDecoration(color: Rosa.claro, shape: BoxShape.circle),
              child: Icon(icon, color: Rosa.principal, size: 21),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text(text,
                      style: TextStyle(color: Rosa.texto.withValues(alpha: 0.7))),
                ],
              ),
            ),
          ],
        ),
      );
}
