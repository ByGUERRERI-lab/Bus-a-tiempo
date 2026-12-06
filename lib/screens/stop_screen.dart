import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/crtm_api.dart';
import '../api/emt_api.dart';
import '../api/route_service.dart';
import '../api/walk_api.dart';
import '../models.dart';
import '../services/favorites_store.dart';
import '../services/arrival_watcher.dart';
import '../services/notification_service.dart';
import '../services/recents_store.dart';
import '../services/web_push.dart';
import '../theme.dart';
import '../utils/geo.dart';
import 'line_screen.dart';
import 'widgets.dart';

/// Cada cuánto se piden datos nuevos (tiempo real).
const _refreshEvery = Duration(seconds: 10);

/// A partir de cuántos segundos sin datos nuevos se avisa de que
/// la información puede no estar al día.
const _staleAfter = 45;

class StopScreen extends StatefulWidget {
  final BusStop initialStop;
  const StopScreen({super.key, required this.initialStop});

  @override
  State<StopScreen> createState() => _StopScreenState();
}

class _StopScreenState extends State<StopScreen> with WidgetsBindingObserver {
  /// Evita lanzar una consulta si la anterior aún no ha terminado.
  bool _fetching = false;

  /// Posición mostrada de cada bus en la consulta anterior, para moverlo
  /// suavemente hasta la nueva en vez de dar un salto.
  final Map<String, LatLng> _prevPos = {};
  StopArrivals? _data;
  String? _error;
  bool _loading = true;
  Timer? _refreshTimer;
  Timer? _tickTimer;

  final _cardMap = MapController();
  final _fullMap = MapController();
  final Set<MapController> _ready = {};
  final Set<MapController> _fitted = {};
  bool _mapExpanded = false;

  /// true mientras el usuario toca el mapa (para que no se mueva la página).
  bool _touchingMap = false;

  /// Línea seleccionada en el filtro (null = todas).
  String? _lineFilter;

  /// Recorrido completo de cada línea que pasa por la parada
  /// (el sentido que pasa por aquí), para dibujarlo en el mapa.
  final Map<String, LineItinerary> _lineRoutes = {};
  final Set<String> _routesRequested = {};

  /// Ubicación del usuario y su ruta andando hasta la parada.
  LatLng? _me;
  WalkRoute? _walk;
  bool _locateTried = false;

  Future<void> _locateMe() async {
    final stopPos = _stop.position;
    if (_locateTried || stopPos == null) return;
    _locateTried = true;
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }
      Position? p;
      try {
        p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 8)),
        ).timeout(const Duration(seconds: 9));
      } catch (_) {
        try {
          p = await Geolocator.getLastKnownPosition();
        } catch (_) {}
      }
      if (p == null || !mounted) return;
      final me = LatLng(p.latitude, p.longitude);
      // Solo mostramos el camino si está razonablemente cerca (≤ 3 km).
      if (const Distance()(me, stopPos) > 3000) return;
      setState(() => _me = me);
      final walk = await WalkApi.route(me, stopPos);
      if (!mounted) return;
      setState(() => _walk = walk);
      for (final c in _ready.toList()) {
        _fit(c, force: true);
      }
    } catch (_) {/* sin ubicación: el mapa funciona igual */}
  }

  /// Puntos de la ruta (completa) de una línea, para dibujarla.
  List<LatLng> _routePoints(String line) {
    final it = _lineRoutes[line];
    if (it != null && it.drawPoints.length > 1) return it.drawPoints;
    return _data?.routes[line] ?? const [];
  }

  /// Paradas (sin repetir) de todas las rutas que se están dibujando.
  List<BusStop> get _routeStops {
    final seen = <String>{};
    final out = <BusStop>[];
    for (final l in _drawnLines) {
      for (final st in _lineRoutes[l]?.stops ?? const <BusStop>[]) {
        if (st.position != null && seen.add(st.id)) out.add(st);
      }
    }
    return out;
  }

  /// Líneas cuya ruta se dibuja (todas o solo la filtrada).
  Iterable<String> get _drawnLines {
    final all = {..._lineRoutes.keys, ...?_data?.routes.keys};
    return _lineFilter == null ? all : all.where((l) => l == _lineFilter);
  }

  /// Descarga (una sola vez) el recorrido de las líneas de la parada.
  void _loadRoutes() {
    final lines = {..._linesWithArrivals, ..._stop.lines}.take(8);
    for (final line in lines) {
      if (!_routesRequested.add(line)) continue;
      RouteService.load(line).then((its) {
        if (!mounted || its.isEmpty) return;
        final here = its.firstWhere(
          (it) => it.stops.any((st) => st.id == widget.initialStop.id),
          orElse: () => its.first,
        );
        setState(() => _lineRoutes[line] = here);
      }).catchError((_) {});
    }
  }


  BusStop get _stop {
    final fromApi = _data?.stop;
    final base = widget.initialStop;
    if (fromApi == null) return base;
    return BusStop(
      id: base.id,
      name: fromApi.name.startsWith('Parada ') ? base.name : fromApi.name,
      address: fromApi.address ?? base.address,
      position: fromApi.position ?? base.position,
      lines: fromApi.lines.isNotEmpty ? fromApi.lines : base.lines,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ArrivalWatcher.instance.addListener(_onWatcher);
    _fetch();
    _startTimers();
  }

  void _onWatcher() {
    if (mounted) setState(() {});
  }

  void _startTimers() {
    _refreshTimer?.cancel();
    _tickTimer?.cancel();
    _refreshTimer = Timer.periodic(_refreshEvery, (_) => _fetch(silent: true));
    // Cada segundo: cuenta atrás, buses moviéndose en el mapa y avisos.
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _data != null) {
        setState(() {});
      }
    });
  }

  void _stopTimers() {
    _refreshTimer?.cancel();
    _tickTimer?.cancel();
    _refreshTimer = null;
    _tickTimer = null;
  }

  /// Si la app pasa a segundo plano dejamos de consultar (ahorra batería y
  /// datos); al volver, actualizamos al momento.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _fetch(silent: true);
      _startTimers();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _stopTimers();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ArrivalWatcher.instance.removeListener(_onWatcher);
    _stopTimers();
    super.dispose();
  }

  Future<void> _fetch({bool silent = false}) async {
    if (_fetching) return;
    _fetching = true;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final d = await EmtApi.instance.arrivals(widget.initialStop.id);
      if (!mounted) return;
      // Guardamos dónde se veía cada bus justo ahora, para animar el cambio.
      _prevPos
        ..clear()
        ..addEntries(_busesOnMap.map((b) => MapEntry(_busKey(b.$1), b.$2)));
      setState(() {
        _data = d;
        _error = null;
        _loading = false;
      });
      for (final c in _ready.toList()) {
        _fit(c);
      }
      RecentsStore.instance.update(_stop);
      _loadRoutes();
      _locateMe();
      // Pasa los datos nuevos al seguimiento en segundo plano.
      await ArrivalWatcher.instance.feed(widget.initialStop.id, d);
      final fav = FavoritesStore.instance;
      if (fav.isFavorite(_stop.id) &&
          fav.items.firstWhere((s) => s.id == _stop.id).name != _stop.name) {
        await fav.update(_stop);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (!silent || _data == null) _error = e.toString();
        _loading = false;
      });
    } finally {
      _fetching = false;
    }
  }

  /// Segundos desde la última actualización correcta.
  int get _age =>
      _data == null ? 0 : DateTime.now().difference(_data!.fetchedAt).inSeconds;

  String _busKey(Arrival a) =>
      a.busId.isNotEmpty && a.busId != '0' ? a.busId : '${a.line}-${a.destination}';

  /// Posición del bus en ESTE segundo:
  ///  · posición aproximada: se recalcula sobre el recorrido con el tiempo
  ///    que le queda, así avanza de forma continua hacia la parada;
  ///  · posición GPS: se desliza desde la posición anterior a la nueva.
  LatLng? _livePos(Arrival a) {
    final p = a.busPosition;
    if (p == null || a.isFar) return null;
    if (a.positionIsEstimated) {
      final route = _data?.routes[a.line];
      if (route != null && route.length > 1) {
        return CrtmApi.walkBack(route, _remaining(a) * CrtmApi.busSpeedMs);
      }
      return p;
    }
    final prev = _prevPos[_busKey(a)];
    if (prev == null) return p;
    final t = (_age / 3).clamp(0.0, 1.0).toDouble(); // 3 s de transición
    return LatLng(prev.latitude + (p.latitude - prev.latitude) * t,
        prev.longitude + (p.longitude - prev.longitude) * t);
  }

  // ───────────────────────── utilidades ─────────────────────────

  /// Llegadas teniendo en cuenta el filtro de línea.
  List<Arrival> get _arrivals {
    final all = _data?.arrivals ?? const <Arrival>[];
    if (_lineFilter == null) return all;
    return all.where((a) => a.line == _lineFilter).toList();
  }

  /// Líneas que tienen llegadas ahora (para los chips del filtro).
  List<String> get _linesWithArrivals {
    final seen = <String>{};
    return [
      for (final a in _data?.arrivals ?? const <Arrival>[])
        if (seen.add(a.line)) a.line,
    ];
  }

  /// Hora absoluta de llegada de un bus según la última consulta.
  DateTime _etaOf(Arrival a) => _data!.fetchedAt.add(Duration(seconds: a.seconds));

  /// ¿Es este el autobús que se está siguiendo en segundo plano?
  bool _isWatched(Arrival a) {
    final t = ArrivalWatcher.instance.target;
    if (t == null || _data == null) return false;
    final m = ArrivalWatcher.match(t, widget.initialStop.id, _data!.arrivals, _data!.fetchedAt);
    return identical(m, a);
  }

  /// Activa o cancela el seguimiento de ESTE autobús.
  Future<void> _toggleWatch(Arrival a) async {
    final watcher = ArrivalWatcher.instance;
    if (_isWatched(a)) {
      await watcher.stop();
      _snack('Seguimiento cancelado.');
      return;
    }
    // En la web el permiso de notificaciones se pide en este mismo toque.
    final webPerm = kIsWeb ? WebPush.instance.beginPermission() : null;
    if (NotificationService.instance.supported) {
      final granted = await NotificationService.instance.requestPermission();
      if (!granted) {
        if (mounted) showNotificationsDeniedHint(context);
        return;
      }
    }
    await watcher.start(WatchTarget(
      stopId: widget.initialStop.id,
      stopPosition: _stop.position,
      stopName: _stop.name,
      line: a.line,
      busId: a.busId == '0' ? '' : a.busId,
      destination: a.destination,
      eta: _etaOf(a),
    ));
    if (!watcher.active) return; // ya estaba a menos de 3 min: aviso enviado
    if (kIsWeb) {
      final t = watcher.target;
      if (t != null) _snack(await WebPush.instance.watch(t, webPerm!));
      return;
    }
    _snack(NotificationService.instance.supported
        ? 'Siguiendo este autobús de la línea ${a.line}. Le avisaremos '
            '${ArrivalWatcher.whenText(watcher.target)} aunque cierre la aplicación.'
        : 'Siguiendo este autobús. En el navegador, mantenga la página abierta.');
  }

  /// Abre Google Maps con la ruta a pie hasta la parada.
  Future<void> _walkTo() async {
    final p = _stop.position;
    if (p == null) {
      _snack('No se conoce la ubicación de esta parada.');
      return;
    }
    final url = Uri.parse('https://www.google.com/maps/dir/?api=1'
        '&destination=${p.latitude},${p.longitude}&travelmode=walking');
    try {
      final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
      if (!ok) _snack('No se ha podido abrir el mapa.');
    } catch (_) {
      _snack('No se ha podido abrir el mapa.');
    }
  }

  /// Copia al portapapeles las próximas llegadas, para compartirlas.
  Future<void> _copyInfo() async {
    final list = _arrivals.take(3).toList();
    final b = StringBuffer('Parada ${_stop.id} · ${_stop.name}\n');
    if (list.isEmpty) {
      b.write('Sin llegadas previstas en este momento.');
    } else {
      for (final a in list) {
        final secs = _remaining(a);
        final eta = DateTime.now().add(Duration(seconds: secs));
        b.writeln(a.isFar
            ? 'Línea ${a.line} → ${a.destination}: más de 20 min'
            : 'Línea ${a.line} → ${a.destination}: ${(secs / 60).floor()} min (${_clock(eta)})');
      }
    }
    await Clipboard.setData(ClipboardData(text: b.toString().trim()));
    _snack('Información copiada al portapapeles.');
  }

  void _openLine(String line) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => LineScreen(line: line, currentStopId: widget.initialStop.id),
    ));
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  int _remaining(Arrival a) {
    final elapsed = DateTime.now().difference(_data!.fetchedAt).inSeconds;
    final left = a.seconds - elapsed;
    return left < 0 ? 0 : left;
  }

  String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  String _minShort(Arrival a) {
    if (a.isFar) return '+20′';
    final s = _remaining(a);
    return s < 60 ? 'ya' : '${(s / 60).floor()}′';
  }

  /// Buses con posición en el mapa, ya colocados en su posición de este segundo.
  List<(Arrival, LatLng)> get _busesOnMap => [
        for (final a in _arrivals)
          if (_livePos(a) case final p?) (a, p),
      ];

  List<LatLng> get _mapPoints => [
        if (_stop.position != null) _stop.position!,
        for (final b in _busesOnMap) b.$2,
        if (_me != null) _me!,
      ];

  void _fit(MapController c, {bool force = false}) {
    if (!_ready.contains(c) || (_fitted.contains(c) && !force)) return;
    final pts = _mapPoints;
    if (pts.isEmpty) return;
    try {
      if (pts.length == 1) {
        c.move(pts.first, 16);
      } else {
        c.fitCamera(CameraFit.coordinates(
          coordinates: pts,
          padding: const EdgeInsets.all(56),
          maxZoom: 17,
        ));
      }
      _fitted.add(c);
    } catch (_) {
      _ready.remove(c);
    }
  }

  // ───────────────────────── pantalla ─────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Rosa.fondo,
      body: Stack(children: [
        SafeArea(child: _content()),
        if (_mapExpanded)
          Positioned.fill(
            child: Stack(children: [
              _map(_fullMap, expanded: true),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(children: [
                    CircleButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Cerrar mapa',
                      onTap: () => setState(() {
                        _mapExpanded = false;
                        _ready.remove(_fullMap);
                        _fitted.remove(_fullMap);
                      }),
                    ),
                    const Spacer(),
                    StatusPill(_busesLabel()),
                  ]),
                ),
              ),
            ]),
          ),
      ]),
    );
  }

  String _busesLabel() {
    final n = _busesOnMap.length;
    return n == 0 ? 'Sin buses cerca' : '$n ${n == 1 ? 'bus' : 'buses'} de camino';
  }

  Widget _content() {
    final stop = _stop;
    return RefreshIndicator(
      color: Rosa.principal,
      onRefresh: _fetch,
      child: ListView(
        // Mientras el dedo está sobre el mapa, la página no se desplaza,
        // así el mapa se puede mover libremente.
        physics: _touchingMap
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 30),
        children: [
          // Barra superior: atrás · favorita · actualizar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Row(children: [
              CircleButton(
                icon: Icons.arrow_back_rounded,
                tooltip: 'Atrás',
                onTap: () => Navigator.of(context).maybePop(),
              ),
              const Spacer(),
              CircleButton(
                icon: Icons.directions_walk_rounded,
                tooltip: 'Cómo llegar andando',
                onTap: _walkTo,
              ),
              const SizedBox(width: 8),
              CircleButton(
                icon: Icons.copy_rounded,
                tooltip: 'Copiar próximas llegadas',
                onTap: _copyInfo,
              ),
              const SizedBox(width: 8),
              ListenableBuilder(
                listenable: FavoritesStore.instance,
                builder: (context, _) {
                  final fav = FavoritesStore.instance.isFavorite(stop.id);
                  return CircleButton(
                    icon: fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    background: fav ? Rosa.principal : Colors.white,
                    foreground: fav ? Colors.white : Rosa.texto,
                    tooltip: fav ? 'Quitar de favoritas' : 'Añadir a favoritas',
                    onTap: () => FavoritesStore.instance.toggle(stop),
                  );
                },
              ),
              const SizedBox(width: 8),
              CircleButton(
                icon: Icons.refresh_rounded,
                tooltip: 'Actualizar',
                onTap: () => _fetch(),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('PARADA ${stop.id}',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.6,
                        color: Rosa.texto.withValues(alpha: 0.5))),
                const SizedBox(height: 4),
                BigTitle(stop.name, size: 28),
              ],
            ),
          ),
          if (_loading && _data == null)
            const Padding(
              padding: EdgeInsets.only(top: 80),
              child: Center(child: CircularProgressIndicator(color: Rosa.principal)),
            )
          else if (_error != null && _data == null)
            ErrorView(_error!, onRetry: _fetch)
          else ...[
            _filterChips(),
            _hero(),
            const SizedBox(height: 12),
            _mapCard(),
            _nextList(),
            _routesSection(),
          ],
        ],
      ),
    );
  }

  /// Chips para filtrar por línea.
  Widget _filterChips() {
    final lines = _linesWithArrivals;
    if (lines.length < 2) return const SizedBox.shrink();
    Widget chip(String label, String? value) {
      final sel = _lineFilter == value;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Material(
          color: sel ? Rosa.oscuro : Colors.white,
          borderRadius: BorderRadius.circular(30),
          child: InkWell(
            borderRadius: BorderRadius.circular(30),
            onTap: () => setState(() => _lineFilter = value),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              child: Text(label,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: sel ? Colors.white : Rosa.texto)),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 0, 8, 12),
        children: [
          chip('Todas', null),
          for (final l in lines) chip('Línea $l', l),
        ],
      ),
    );
  }

  /// Bloque rosa grande: "Tu 27 llega en 4 min" (como "Car arriving" de Pilo).
  Widget _hero() {
    final arrivals = _arrivals;
    final source = switch (EmtApi.instance.lastSource) {
      DataSource.demo => 'Modo demo',
      DataSource.emt => 'En directo · EMT',
      DataSource.crtm => 'En directo',
    };
    final stale = _age > _staleAfter;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
      decoration: BoxDecoration(
        gradient: Rosa.degradado,
        borderRadius: BorderRadius.circular(Rosa.radio + 4),
      ),
      child: arrivals.isEmpty
          ? const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BigTitle('Sin llegadas\nprevistas', size: 30, color: Colors.white),
                SizedBox(height: 8),
                Text('Es posible que las líneas de esta parada no presten servicio a esta hora.',
                    style: TextStyle(color: Colors.white)),
              ],
            )
          : Builder(builder: (context) {
              final a = arrivals.first;
              final secs = _remaining(a);
              final eta = DateTime.now().add(Duration(seconds: secs));
              final big = a.isFar
                  ? '+20 min'
                  : secs < 60
                      ? 'Llegando'
                      : '${(secs / 60).floor()} min';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    StatusPill(stale ? 'Reconectando…' : source,
                        live: !stale && EmtApi.instance.lastSource != DataSource.demo),
                    const Spacer(),
                    if (!a.isFar)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: CircleButton(
                          icon: _isWatched(a)
                              ? Icons.notifications_active_rounded
                              : Icons.notifications_none_rounded,
                          size: 40,
                          background: _isWatched(a) ? Rosa.oscuro : Colors.white,
                          foreground: _isWatched(a) ? Colors.white : Rosa.texto,
                          tooltip: _isWatched(a) ? 'Cancelar aviso' : 'Avisarme cuando llegue',
                          onTap: () => _toggleWatch(a),
                        ),
                      ),
                    InkWell(
                      onTap: () => _openLine(a.line),
                      borderRadius: BorderRadius.circular(40),
                      child: LineBadge(a.line, height: 40),
                    ),
                  ]),
                  const SizedBox(height: 16),
                  BigTitle('Próxima llegada · línea ${a.line}',
                      size: 20, color: Colors.white),
                  const SizedBox(height: 2),
                  Text(
                    big,
                    style: const TextStyle(
                      fontSize: 58,
                      fontWeight: FontWeight.w300,
                      height: 1.05,
                      letterSpacing: -2,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Pastilla negra con destino y hora
                  Container(
                    padding: const EdgeInsets.fromLTRB(18, 10, 10, 10),
                    decoration: BoxDecoration(
                      color: Rosa.oscuro,
                      borderRadius: BorderRadius.circular(40),
                    ),
                    child: Row(children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Dirección',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white.withValues(alpha: 0.5))),
                            Text(a.destination,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 15)),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(30),
                        ),
                        child: Text(a.isFar ? '—' : 'a las ${_clock(eta)}',
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13)),
                      ),
                    ]),
                  ),
                ],
              );
            }),
    );
  }

  /// Tarjeta con el mapa oscuro y los buses en directo.
  Widget _mapCard() {
    final buses = _busesOnMap;
    final anyEstimated = buses.any((b) => b.$1.positionIsEstimated);
    final anyGps = buses.any((b) => !b.$1.positionIsEstimated);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SizedBox(
            height: 280,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Rosa.radio + 4),
              child: Stack(children: [
                Listener(
                  onPointerDown: (_) => setState(() => _touchingMap = true),
                  onPointerUp: (_) => setState(() => _touchingMap = false),
                  onPointerCancel: (_) => setState(() => _touchingMap = false),
                  child: _map(_cardMap, expanded: false),
                ),
                Positioned(left: 12, top: 12, child: StatusPill(_busesLabel())),
                if (_walk != null)
                  Positioned(
                    left: 12,
                    bottom: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(30),
                        boxShadow: Rosa.sombra,
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.directions_walk_rounded,
                            size: 16, color: Color(0xFF2F6BFF)),
                        const SizedBox(width: 6),
                        Text(
                          '${(_walk!.seconds / 60).ceil()} min andando · '
                          '${_walk!.meters >= 1000 ? '${(_walk!.meters / 1000).toStringAsFixed(1)} km' : '${_walk!.meters} m'}'
                          '${_walk!.straightLine ? ' (en línea recta)' : ''}',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ]),
                    ),
                  ),
                Positioned(
                  right: 10,
                  top: 8,
                  child: CircleButton(
                    icon: Icons.open_in_full_rounded,
                    size: 42,
                    tooltip: 'Pantalla completa',
                    onTap: () => setState(() => _mapExpanded = true),
                  ),
                ),
              ]),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: Text(
            [
              if (anyGps) 'Posición GPS en tiempo real',
              if (anyEstimated) '≈ Posición aproximada, calculada a partir del tiempo real de llegada',
            ].join('   ·   '),
            style: TextStyle(fontSize: 11.5, color: Rosa.texto.withValues(alpha: 0.55)),
          ),
        ),
      ],
    );
  }

  Widget _map(MapController controller, {required bool expanded}) {
    final stop = _stop;
    final lines = _drawnLines.toList();
    final buses = _busesOnMap;

    return FlutterMap(
      mapController: controller,
      options: MapOptions(
        initialCenter: stop.position ?? const LatLng(40.4169, -3.7035),
        initialZoom: 15,
        backgroundColor: Rosa.tarjeta,
        interactionOptions: InteractionOptions(
          // Mover y hacer zoom (sin girar), también en la tarjeta.
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
        onMapReady: () {
          _ready.add(controller);
          _fit(controller);
        },
      ),
      children: [
        darkMapLayer(),

        // 1) Camino andando del usuario a la parada (línea discontinua)
        if (_walk != null)
          PolylineLayer(polylines: [
            Polyline(
              points: _walk!.path,
              strokeWidth: 4,
              color: const Color(0xFF2F6BFF),
              pattern: StrokePattern.dashed(segments: const [10, 8]),
            ),
          ]),

        // 2) Ruta de las líneas: borde blanco + línea rosa
        PolylineLayer(polylines: [
          for (final l in lines)
            if (_routePoints(l).length > 1)
              Polyline(
                points: _routePoints(l),
                strokeWidth: 8,
                color: Colors.white,
              ),
          for (final l in lines)
            if (_routePoints(l).length > 1)
              Polyline(
                points: _routePoints(l),
                strokeWidth: 4.5,
                color: Rosa.principal.withValues(alpha: lines.length > 1 ? 0.75 : 1),
              ),
          // Si no hay ruta, al menos una línea de cada bus a la parada
          if (lines.every((l) => _routePoints(l).length < 2) && stop.position != null)
            for (final (_, pos) in buses)
              Polyline(
                points: [pos, stop.position!],
                strokeWidth: 3,
                color: Rosa.principal.withValues(alpha: 0.7),
                pattern: StrokePattern.dotted(),
              ),
        ]),

        // 3) Flechas de dirección sobre la ruta
        MarkerLayer(markers: [
          for (final l in lines)
            for (final (p, b) in arrowsAlong(_routePoints(l),
                spacing: lines.length > 1 ? 700 : 450))
              Marker(point: p, width: 18, height: 18, child: RouteArrow(b)),
        ]),

        // 4) Todas las paradas de las rutas dibujadas (con su nombre al acercar)
        _RouteStopsLayer(
          stops: _routeStops,
          currentStopId: widget.initialStop.id,
          onTap: openStopFromLine,
        ),

        // 5) Usuario, buses (puntero con dirección) y la parada
        MarkerLayer(markers: [
          if (_me != null)
            Marker(point: _me!, width: 22, height: 22, child: const MeMarker()),
          for (final (a, pos) in buses)
            Marker(
              point: pos,
              width: 96,
              height: 62,
              alignment: Alignment.center,
              child: BusMarker(
                line: a.line,
                minutes: _minShort(a),
                estimated: a.positionIsEstimated,
                bearing: headingOnRoute(pos, _routePoints(a.line)) ??
                    (stop.position != null ? bearingBetween(pos, stop.position!) : null),
              ),
            ),
          if (stop.position != null)
            Marker(
              point: stop.position!,
              width: 40,
              height: 50,
              alignment: Alignment.topCenter,
              child: const DestinationPin(),
            ),
        ]),
        osmAttribution(),
      ],
    );
  }

  /// Lista "Próximos buses".
  /// Recorrido a mostrar con sus paradas: el de la línea filtrada, o el
  /// único que haya si en la parada solo para una línea.
  LineItinerary? get _visibleRoute {
    if (_lineFilter != null) return _lineRoutes[_lineFilter];
    if (_lineRoutes.length == 1) return _lineRoutes.values.first;
    return null;
  }

  void openStopFromLine(BusStop st) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StopScreen(initialStop: st),
    ));
  }

  /// Sección con un botón por línea para ver su recorrido completo.
  Widget _routesSection() {
    final lines = {..._linesWithArrivals, ..._stop.lines}.toList();
    if (lines.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 24, 20, 4),
          child: BigTitle('Recorridos de las líneas', size: 22),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Text('Consulte todas las paradas de cada línea, en orden.',
              style: TextStyle(fontSize: 13, color: Rosa.texto.withValues(alpha: 0.55))),
        ),
        for (final line in lines)
          PinkCard(
            onTap: () => _openLine(line),
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Row(children: [
              LineBadge(line, height: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Builder(builder: (context) {
                  final it = _lineRoutes[line];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(it == null ? 'Línea $line' : '${it.from} → ${it.to}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                          it == null
                              ? 'Ver recorrido completo'
                              : '${it.stops.length} paradas · ver recorrido completo',
                          style: TextStyle(
                              fontSize: 12, color: Rosa.texto.withValues(alpha: 0.55))),
                    ],
                  );
                }),
              ),
              const Icon(Icons.route_rounded, color: Rosa.principal),
              const SizedBox(width: 4),
            ]),
          ),
      ],
    );
  }

  Widget _nextList() {
    final arrivals = _arrivals;
    if (arrivals.length <= 1) return const SizedBox(height: 10);
    final since = DateTime.now().difference(_data!.fetchedAt).inSeconds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 8),
          child: Row(children: [
            const BigTitle('Próximas llegadas', size: 22),
            const Spacer(),
            Text('hace $since s',
                style: TextStyle(fontSize: 12, color: Rosa.texto.withValues(alpha: 0.5))),
          ]),
        ),
        for (final a in arrivals.skip(1)) _arrivalRow(a),
      ],
    );
  }

  Widget _arrivalRow(Arrival a) {
    final secs = a.isFar ? 99999 : _remaining(a);
    final soon = secs < 180;
    final label = a.isFar
        ? '+20 min'
        : secs < 60
            ? 'ya'
            : '${(secs / 60).floor()} min';
    final eta = DateTime.now().add(Duration(seconds: secs));
    final details = <String>[
      if (!a.isFar) 'a las ${_clock(eta)}',
      if (a.distanceMeters != null && !a.isFar)
        a.distanceMeters! >= 1000
            ? '${a.positionIsEstimated ? '≈' : ''}${(a.distanceMeters! / 1000).toStringAsFixed(1)} km'
            : '${a.positionIsEstimated ? '≈' : ''}${a.distanceMeters} m',
    ];

    return PinkCard(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Row(children: [
        Tooltip(
          message: 'Ver recorrido de la línea ${a.line}',
          child: InkWell(
            onTap: () => _openLine(a.line),
            borderRadius: BorderRadius.circular(44),
            child: LineBadge(a.line, height: 44),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(a.destination,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 15)),
              if (details.isNotEmpty)
                Text(details.join(' · '),
                    style: TextStyle(fontSize: 12, color: Rosa.texto.withValues(alpha: 0.55))),
            ],
          ),
        ),
        IconButton(
          tooltip: _isWatched(a) ? 'Cancelar aviso' : 'Avisarme cuando llegue',
          icon: Icon(
            _isWatched(a)
                ? Icons.notifications_active_rounded
                : Icons.notifications_none_rounded,
            color: _isWatched(a) ? Rosa.principal : Rosa.texto.withValues(alpha: 0.45),
          ),
          onPressed: () => _toggleWatch(a),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: soon ? Rosa.principal : Rosa.oscuro,
            borderRadius: BorderRadius.circular(30),
          ),
          child: Text(label,
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13.5)),
        ),
      ]),
    );
  }
}


/// Capa con las paradas del recorrido: puntos blancos con borde rosa y,
/// al acercar el mapa (zoom 16 o más), el nombre de cada parada.
class _RouteStopsLayer extends StatelessWidget {
  final List<BusStop> stops;
  final String currentStopId;
  final void Function(BusStop) onTap;
  const _RouteStopsLayer({
    required this.stops,
    required this.currentStopId,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final zoom = MapCamera.of(context).zoom;
    final showNames = zoom >= 16;
    return MarkerLayer(markers: [
      for (final st in stops)
        if (st.id != currentStopId)
          Marker(
            point: st.position!,
            width: showNames ? 150 : 16,
            height: showNames ? 46 : 16,
            alignment: showNames ? Alignment.topCenter : Alignment.center,
            child: GestureDetector(
              onTap: () => onTap(st),
              child: Tooltip(
                message: '${st.name} · parada ${st.id}',
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showNames)
                      Container(
                        constraints: const BoxConstraints(maxWidth: 150),
                        margin: const EdgeInsets.only(bottom: 3),
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.95),
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: [
                            BoxShadow(blurRadius: 4, color: Rosa.oscuro.withValues(alpha: 0.15)),
                          ],
                        ),
                        child: Text(st.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 10.5, fontWeight: FontWeight.w600, color: Rosa.texto)),
                      ),
                    Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: Rosa.principal, width: 3),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
    ]);
  }
}
