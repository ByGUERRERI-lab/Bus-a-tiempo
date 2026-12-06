import 'dart:async';

import 'package:flutter/material.dart';

import '../api/emt_api.dart';
import '../api/geocode_api.dart';
import '../models.dart';
import '../services/favorites_store.dart';
import '../services/prefs_store.dart';
import '../theme.dart';
import 'home_screen.dart';
import 'place_picker.dart';

/// Pide a la pestaña "Cómo llegar" una ruta desde la ubicación actual hasta
/// este sitio (la pantalla principal cambia de pestaña al recibirlo).
final ValueNotifier<Place?> plannerRequest = ValueNotifier(null);

/// Pide a la pestaña "Cerca" que muestre las paradas de este sitio.
final ValueNotifier<Place?> mapFocusRequest = ValueNotifier(null);

/// "Mi parada": la primera favorita, con su próxima llegada en grande.
/// Así, al abrir la app, la respuesta ya está en pantalla.
class MyBusCard extends StatefulWidget {
  const MyBusCard({super.key});

  @override
  State<MyBusCard> createState() => _MyBusCardState();
}

class _MyBusCardState extends State<MyBusCard> with WidgetsBindingObserver {
  StopArrivals? _data;
  String? _forId;
  Timer? _poll;
  Timer? _tick;
  bool _loading = false;

  BusStop? get _stop {
    final favs = FavoritesStore.instance.items;
    return favs.isEmpty ? null : favs.first;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FavoritesStore.instance.addListener(_onFavs);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FavoritesStore.instance.removeListener(_onFavs);
    _stopTimers();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _start();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _stopTimers();
    }
  }

  void _onFavs() {
    if (_stop?.id != _forId) {
      _data = null;
      _refresh();
    }
    if (mounted) setState(() {});
  }

  void _start() {
    _stopTimers();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 25), (_) => _refresh());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _data != null) setState(() {});
    });
  }

  void _stopTimers() {
    _poll?.cancel();
    _tick?.cancel();
  }

  Future<void> _refresh() async {
    final s = _stop;
    if (s == null || _loading) return;
    _loading = true;
    try {
      final d = await EmtApi.instance.arrivals(s.id);
      if (!mounted) return;
      setState(() {
        _data = d;
        _forId = s.id;
      });
    } catch (_) {
      // Se queda con los últimos datos.
    } finally {
      _loading = false;
    }
  }

  int _left(Arrival a) {
    final d = _data!;
    if (a.isFar) return 1 << 30;
    final passed = DateTime.now().difference(d.fetchedAt).inSeconds;
    return (a.seconds - passed).clamp(0, 1 << 30);
  }

  String _fmt(int s) {
    if (s >= 1 << 29) return '+20 min';
    if (s < 60) return 'Llegando';
    return '${(s / 60).floor()} min';
  }

  @override
  Widget build(BuildContext context) {
    final s = _stop;
    if (s == null) return _hint();
    final arr = (_data != null && _forId == s.id)
        ? (_data!.arrivals.toList()..sort((a, b) => _left(a).compareTo(_left(b))))
        : <Arrival>[];
    final next = arr.isNotEmpty ? arr.first : null;
    final more = arr.skip(1).take(3).toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(Rosa.radio),
          onTap: () => openStop(context, s),
          child: Ink(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            decoration: BoxDecoration(
              gradient: Rosa.degradado,
              borderRadius: BorderRadius.circular(Rosa.radio),
              boxShadow: [
                BoxShadow(
                  color: Rosa.principal.withValues(alpha: 0.28),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.favorite_rounded, color: Colors.white, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('Mi parada · ${s.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14)),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: Colors.white),
                ]),
                const SizedBox(height: 10),
                if (next == null)
                  Text(_data == null ? 'Consultando…' : 'Sin llegadas previstas',
                      style: const TextStyle(color: Colors.white, fontSize: 18))
                else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(30),
                        ),
                        child: Text(next.line,
                            style: const TextStyle(
                                color: Rosa.principal,
                                fontWeight: FontWeight.w700,
                                fontSize: 18)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(_fmt(_left(next)),
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 34,
                                fontWeight: FontWeight.w300,
                                height: 1.1)),
                      ),
                    ],
                  ),
                if (next != null) ...[
                  const SizedBox(height: 4),
                  Text('Dirección ${next.destination}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85), fontSize: 13)),
                ],
                if (more.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final a in more)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text('${a.line} · ${_fmt(_left(a))}',
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 13)),
                      ),
                  ]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Sin favoritas: explica cómo tener aquí su parada.
  Widget _hint() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Rosa.claro.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(Rosa.radio),
          ),
          child: const Row(children: [
            Icon(Icons.favorite_border_rounded, color: Rosa.principal),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'Marque una parada con el corazón y aparecerá aquí, con su '
                'próximo autobús, nada más abrir la app.',
                style: TextStyle(fontSize: 13.5, height: 1.35),
              ),
            ),
          ]),
        ),
      );
}

/// Botones "Casa" y "Universidad": un toque y le dice cómo llegar.
class TripShortcuts extends StatelessWidget {
  const TripShortcuts({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: PrefsStore.instance,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        child: Row(children: [
          Expanded(
            child: _ShortcutButton(
              icon: Icons.home_rounded,
              label: 'Casa',
              place: PrefsStore.instance.home,
              onSave: PrefsStore.instance.setHome,
              askTitle: '¿Dónde está su casa?',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _ShortcutButton(
              icon: Icons.school_rounded,
              label: 'Universidad',
              place: PrefsStore.instance.work,
              onSave: PrefsStore.instance.setWork,
              askTitle: '¿Dónde está su universidad?',
            ),
          ),
        ]),
      ),
    );
  }
}

class _ShortcutButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Place? place;
  final Future<void> Function(Place?) onSave;
  final String askTitle;
  const _ShortcutButton({
    required this.icon,
    required this.label,
    required this.place,
    required this.onSave,
    required this.askTitle,
  });

  Future<void> _choose(BuildContext context) async {
    final p = await Navigator.of(context).push<Place>(MaterialPageRoute(
      builder: (_) => PlacePicker(title: askTitle, allowMyLocation: true),
    ));
    if (p == null) return;
    // "Mi ubicación" se guarda con un nombre más claro.
    await onSave(p.name == 'Mi ubicación' ? Place(label, '', p.position) : p);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(label == 'Casa'
            ? 'Casa guardada. Tóquela cuando quiera volver.'
            : 'Universidad guardada. Tóquela cuando quiera ir.')));
  }

  Future<void> _options(BuildContext context) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.edit_location_alt_rounded),
            title: Text('Cambiar la dirección de ${label == 'Casa' ? 'casa' : 'la universidad'}'),
            onTap: () => Navigator.pop(ctx, 'edit'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded),
            title: Text('Quitar ${label == 'Casa' ? 'casa' : 'la universidad'}'),
            onTap: () => Navigator.pop(ctx, 'delete'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (!context.mounted) return;
    if (r == 'edit') await _choose(context);
    if (r == 'delete') await onSave(null);
  }

  @override
  Widget build(BuildContext context) {
    final set = place != null;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () {
          if (set) {
            plannerRequest.value = place;
          } else {
            _choose(context);
          }
        },
        onLongPress: set ? () => _options(context) : null,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            boxShadow: Rosa.sombra,
          ),
          child: Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: set ? Rosa.oscuro : Rosa.claro,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 20, color: set ? Colors.white : Rosa.principal),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                      label == 'Casa'
                          ? (set ? 'Ir a casa' : 'Añadir casa')
                          : (set ? 'Ir a la universidad' : 'Añadir universidad'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
                  Text(set ? 'Ver qué coger' : 'Un toque y listo',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11.5, color: Rosa.texto.withValues(alpha: 0.5))),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
