import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../api/cercanias_api.dart';
import '../api/crtm_api.dart';
import '../api/emt_api.dart';
import '../models.dart';
import '../services/recents_store.dart';
import '../theme.dart';
import 'home_screen.dart';
import 'home_shortcuts.dart';
import 'cercanias_station_screen.dart';
import 'metro_station_screen.dart';
import 'widgets.dart';

/// Puerta del Sol, por si no hay permiso de ubicación.
const _madridCenter = LatLng(40.4169, -3.7035);

class NearbyTab extends StatefulWidget {
  final VoidCallback onOpenSettings;
  const NearbyTab({super.key, required this.onOpenSettings});

  @override
  State<NearbyTab> createState() => _NearbyTabState();
}

class _NearbyTabState extends State<NearbyTab> {
  final _map = MapController();
  LatLng? _me;
  List<BusStop> _stops = [];

  /// Estaciones cercanas y modo de la lista (0 = bus, 1 = metro,
  /// 2 = Cercanías).
  List<MetroStation> _metro = [];
  List<CercaniasStation> _cercanias = [];
  int _mode = 0;
  BusStop? _selected;
  bool _loading = true;
  String? _error;
  String? _locationNote;

  /// Dónde se buscaron las paradas por última vez (para buscar solas al
  /// mover el mapa) y si el usuario ya ha tocado alguna (para la pista).
  LatLng? _lastLoad;
  Timer? _autoLoad;
  bool _touchedAStop = false;

  /// Todas las paradas ya descargadas (para no volver a pedirlas al volver
  /// a una zona) y el centro del mapa ahora mismo. En el mapa solo se
  /// dibujan las más cercanas a ese centro: va más fluido y se ve más limpio.
  final Map<String, BusStop> _stopCache = {};
  final Map<String, MetroStation> _metroCache = {};
  LatLng _view = _madridCenter;
  double _zoom = 15;
  Timer? _viewTimer;

  int get _maxBus => _zoom >= 17 ? 18 : (_zoom >= 15 ? 12 : 8);
  int get _maxMetro => _zoom >= 15 ? 5 : 4;

  List<T> _nearest<T>(Iterable<T> items, LatLng? Function(T) pos, int n) {
    const d = Distance();
    final withPos = items.where((e) => pos(e) != null).toList()
      ..sort((a, b) => d
          .as(LengthUnit.Meter, pos(a)!, _view)
          .compareTo(d.as(LengthUnit.Meter, pos(b)!, _view)));
    return withPos.take(n).toList();
  }

  List<BusStop> get _visibleStops {
    final list = _nearest<BusStop>(_stopCache.values, (s) => s.position, _maxBus);
    final sel = _selected;
    if (sel != null && !list.any((s) => s.id == sel.id)) list.add(sel);
    return list;
  }

  /// Estaciones de Cercanías que se dibujan en el mapa (las de la zona).
  List<CercaniasStation> _allCercanias = [];
  List<CercaniasStation> get _visibleCercanias => _nearest<CercaniasStation>(
      _allCercanias, (c) => c.position, _zoom >= 13 ? 6 : 3);

  List<MetroStation> get _visibleMetro =>
      _nearest<MetroStation>(_metroCache.values, (m) => m.position, _maxMetro);

  @override
  void initState() {
    super.initState();
    mapFocusRequest.addListener(_onFocusRequest);
    _load();
  }

  /// Desde el buscador: "Paradas aquí".
  void _onFocusRequest() {
    final p = mapFocusRequest.value;
    if (p == null) return;
    Future.microtask(() => mapFocusRequest.value = null);
    _load(at: p.position);
  }

  /// Al soltar el mapa en otra zona, busca las paradas de allí sin pedirlo.
  void _onMapEvent(MapEvent e) {
    final end = e is MapEventMoveEnd ||
        e is MapEventFlingAnimationEnd ||
        e is MapEventDoubleTapZoomEnd ||
        e is MapEventScrollWheelZoom;
    if (!end) return;
    // Recolocar los marcadores es instantáneo (no pide nada a internet).
    _viewTimer?.cancel();
    _viewTimer = Timer(const Duration(milliseconds: 120), () {
      if (!mounted) return;
      setState(() {
        _view = _map.camera.center;
        _zoom = _map.camera.zoom;
      });
    });
    if (e.source == MapEventSource.mapController) return;
    _autoLoad?.cancel();
    _autoLoad = Timer(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      final c = _map.camera.center;
      if (_lastLoad == null ||
          const Distance().as(LengthUnit.Meter, c, _lastLoad!) > 350) {
        _load(at: c, silent: true);
      }
    });
  }

  Future<LatLng> _getLocation() async {
    var serviceOn = true;
    try {
      serviceOn = await Geolocator.isLocationServiceEnabled();
    } catch (_) {}
    if (!serviceOn) {
      _locationNote = 'Ubicación desactivada · centro de Madrid';
      return _madridCenter;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      _locationNote = 'Sin ubicación · centro de Madrid';
      return _madridCenter;
    }
    // Si la ubicación tarda demasiado (pasa a veces en el navegador),
    // no dejamos la pantalla cargando: usamos el centro de Madrid.
    Position? p;
    try {
      p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      ).timeout(const Duration(seconds: 9));
    } catch (_) {
      try {
        p = await Geolocator.getLastKnownPosition();
      } catch (_) {}
    }
    if (p == null) {
      _locationNote = 'Ubicación no disponible · centro de Madrid';
      return _madridCenter;
    }
    final me = LatLng(p.latitude, p.longitude);
    if (const Distance().as(LengthUnit.Kilometer, me, _madridCenter) > 25) {
      _locationNote = 'Fuera de Madrid · centro de Madrid';
      return _madridCenter;
    }
    _locationNote = null;
    _me = me;
    return me;
  }

  Future<void> _load({LatLng? at, bool silent = false}) async {
    setState(() {
      _loading = true;
      _error = null;
      if (!silent) _selected = null;
    });
    try {
      final pos = at ?? await _getLocation();
      // Si fallan los autobuses, el metro y Cercanías se muestran igual.
      Object? busError;
      final results = await Future.wait([
        EmtApi.instance.stopsAround(pos, radius: 700).catchError((Object e) {
          busError = e;
          return <BusStop>[];
        }),
        CrtmApi.instance
            .metroStationsAround(pos, radius: 1500)
            .catchError((_) => <MetroStation>[]),
        CercaniasApi.instance
            .around(pos, radius: 2500)
            .catchError((_) => <CercaniasStation>[]),
      ]);
      CercaniasApi.instance.stations().then((all) {
        if (mounted) setState(() => _allCercanias = all);
      }).catchError((_) {});
      if (!mounted) return;
      setState(() {
        _stops = results[0] as List<BusStop>;
        _metro = results[1] as List<MetroStation>;
        _cercanias = results[2] as List<CercaniasStation>;
        _error = busError?.toString();
        _loading = false;
        _lastLoad = pos;
        for (final s in _stops) {
          _stopCache[s.id] = s;
        }
        for (final m in _metro) {
          _metroCache[m.key] = m;
        }
        // Que la memoria no crezca sin fin.
        if (_stopCache.length > 600) {
          final keep = _nearest<BusStop>(_stopCache.values, (s) => s.position, 300);
          _stopCache
            ..clear()
            ..addEntries(keep.map((s) => MapEntry(s.id, s)));
        }
        if (!silent) _view = pos;
      });
      if (!silent) {
        try {
          _map.move(pos, 15);
        } catch (_) {}
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _select(BusStop s) {
    setState(() {
      _selected = s;
      _touchedAStop = true;
    });
    _collapseSheet();
    if (s.position != null) {
      try {
        _map.move(s.position!, _map.camera.zoom < 16 ? 16 : _map.camera.zoom);
      } catch (_) {}
    }
  }

  /// Panel deslizable de la lista: el mapa queda fijo detrás y sigue
  /// siendo interactivo; el panel sube y baja entero con el dedo.
  final _sheet = DraggableScrollableController();
  final _sheetSize = ValueNotifier<double>(0.46);
  static const _sheetMid = 0.46;
  static const _sheetMax = 0.93;

  @override
  void dispose() {
    _autoLoad?.cancel();
    _viewTimer?.cancel();
    mapFocusRequest.removeListener(_onFocusRequest);
    _sheet.dispose();
    _sheetSize.dispose();
    super.dispose();
  }

  void _collapseSheet() {
    if (_sheet.isAttached && _sheet.size > _sheetMid + 0.02) {
      _sheet.animateTo(_sheetMid,
          duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final h = box.maxHeight;
      final bottomInset = MediaQuery.of(context).padding.bottom;
      // Altura mínima: asa + selector visibles por encima de la barra de abajo.
      final minSize = ((bottomInset + 78 + 92) / h).clamp(0.12, 0.35).toDouble();
      return Stack(
        children: [
          Positioned.fill(child: _mapLayer()),
          // Degradado para que se lea la cabecera sobre el mapa.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 190,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Rosa.fondo,
                      Rosa.fondo.withValues(alpha: 0.85),
                      Rosa.fondo.withValues(alpha: 0),
                    ],
                    stops: const [0, 0.55, 1],
                  ),
                ),
              ),
            ),
          ),
          Positioned(top: 0, left: 0, right: 0, child: _header()),
          // Tarjeta de la parada tocada (con sus próximos autobuses en
          // directo), siempre justo encima del panel. Si aún no ha tocado
          // ninguna, una pista de qué hacer.
          if (_selected != null || (!_touchedAStop && _stops.isNotEmpty))
            ValueListenableBuilder<double>(
              valueListenable: _sheetSize,
              builder: (context, size, child) => Positioned(
                left: 14,
                right: 14,
                bottom: size * h + 10,
                child: child!,
              ),
              child: _selected != null
                  ? StopPreview(
                      key: ValueKey(_selected!.id),
                      stop: _selected!,
                      onOpen: () => openStop(context, _selected!),
                      onClose: () => setState(() => _selected = null),
                    )
                  : const _MapHint(),
            ),
          NotificationListener<DraggableScrollableNotification>(
            onNotification: (n) {
              _sheetSize.value = n.extent;
              return false;
            },
            child: DraggableScrollableSheet(
              controller: _sheet,
              initialChildSize: _sheetMid,
              minChildSize: minSize,
              maxChildSize: _sheetMax,
              snap: true,
              snapSizes: const [_sheetMid],
              builder: (context, controller) => _sheetBody(controller),
            ),
          ),
        ],
      );
    });
  }

  Widget _sheetBody(ScrollController controller) {
    return Container(
      decoration: BoxDecoration(
        color: Rosa.fondo,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        boxShadow: [
          BoxShadow(
            color: Rosa.oscuro.withValues(alpha: 0.14),
            blurRadius: 24,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        child: CustomScrollView(
          controller: controller,
          slivers: [
            SliverToBoxAdapter(
              child: Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 10, bottom: 2),
                  width: 42,
                  height: 5,
                  decoration: BoxDecoration(
                    color: Rosa.texto.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
            const SliverToBoxAdapter(child: MyBusCard()),
            const SliverToBoxAdapter(child: TripShortcuts()),
            SliverToBoxAdapter(child: _modeSelector()),
            ...switch (_mode) {
              0 => _busSlivers(),
              1 => _metroSlivers(),
              _ => _cercaniasSlivers(),
            },
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 110),
                child: Text(
                  'Mapa: © colaboradores de OpenStreetMap',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 11, color: Rosa.texto.withValues(alpha: 0.4)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final status = EmtApi.instance.lastWasDemo
        ? 'Modo demo'
        : (_locationNote ?? 'En directo');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: Rosa.principal,
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(Icons.directions_bus_rounded,
                  color: Colors.white, size: 19),
            ),
            const SizedBox(width: 10),
            const Text('Bus a Tiempo',
                style: TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 17, letterSpacing: -0.3)),
            const Spacer(),
            Flexible(child: StatusPill(status, live: !EmtApi.instance.lastWasDemo)),
          ]),
          const SizedBox(height: 12),
          // Buscador
          Material(
            color: Colors.white,
            elevation: 0,
            borderRadius: BorderRadius.circular(40),
            shadowColor: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(40),
              onTap: () => openSearch(context),
              child: Container(
                height: 52,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(40),
                  boxShadow: Rosa.sombra,
                ),
                child: const Row(children: [
                  SizedBox(width: 18),
                  Icon(Icons.search_rounded, color: Rosa.texto),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text('Calle, sitio o nº de parada',
                        style: TextStyle(color: Colors.black45, fontSize: 15)),
                  ),
                ]),
              ),
            ),
          ),
          // Paradas consultadas recientemente
          ListenableBuilder(
            listenable: RecentsStore.instance,
            builder: (context, _) {
              final recents = RecentsStore.instance.items;
              if (recents.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 10),
                child: SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final r in recents)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Material(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(30),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(30),
                              onTap: () => openStop(context, r),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                child: Row(mainAxisSize: MainAxisSize.min, children: [
                                  const Icon(Icons.history_rounded,
                                      size: 16, color: Rosa.principal),
                                  const SizedBox(width: 6),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 170),
                                    child: Text(r.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w500, fontSize: 13)),
                                  ),
                                ]),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          // Controles del mapa
          Row(children: [
            Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(30),
              child: InkWell(
                borderRadius: BorderRadius.circular(30),
                onTap: () => _load(at: _map.camera.center),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    _loading
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Rosa.principal))
                        : const Icon(Icons.travel_explore_rounded,
                            size: 16, color: Rosa.texto),
                    const SizedBox(width: 6),
                    const Text('Buscar en esta zona',
                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  ]),
                ),
              ),
            ),
            const Spacer(),
            CircleButton(
              icon: Icons.my_location_rounded,
              size: 42,
              tooltip: 'Mi ubicación',
              onTap: () => _load(),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _mapLayer() {
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: _me ?? _madridCenter,
        initialZoom: 15,
        backgroundColor: Rosa.tarjeta,
        onTap: (_, __) => setState(() => _selected = null),
        onLongPress: (_, point) => _load(at: point),
        onPointerDown: (_, __) => _collapseSheet(),
        onMapEvent: _onMapEvent,
      ),
      children: [
        darkMapLayer(),
        MarkerLayer(markers: [
          if (_me != null)
            Marker(
              point: _me!,
              width: 64,
              height: 64,
              child: const PulsingMeMarker(),
            ),
          // Autobús y metro a la vez en el mapa (la lista sí se filtra).
          for (final s in _visibleStops)
            if (s.position != null)
              Marker(
                key: ValueKey('b${s.id}'),
                point: s.position!,
                width: 38,
                height: 38,
                child: GestureDetector(
                  onTap: () => _select(s),
                  child: StopMarker(selected: _selected?.id == s.id),
                ),
              ),
          for (final m in _visibleMetro)
              if (m.position != null)
                Marker(
                  key: ValueKey('m${m.key}'),
                  point: m.position!,
                  width: 34,
                  height: 34,
                  child: GestureDetector(
                    onTap: () => _openMetro(m),
                    child: const MetroMarker(),
                  ),
                ),
          for (final c in _visibleCercanias)
            Marker(
              key: ValueKey('c${c.id}'),
              point: c.position,
              width: 32,
              height: 32,
              child: GestureDetector(
                onTap: () => _openCercanias(c),
                child: const CercaniasMarker(),
              ),
            ),
        ]),
      ],
    );
  }

  void _openMetro(MetroStation m) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MetroStationScreen(station: m),
    ));
  }

  void _openCercanias(CercaniasStation c) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CercaniasStationScreen(station: c),
    ));
  }

  /// Selector "Autobús / Metro / Cercanías" encima de la lista.
  Widget _modeSelector() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Row(children: [
          for (final (i, label, icon, n) in [
            (0, 'Bus', Icons.directions_bus_rounded, _stops.length),
            (1, 'Metro', Icons.subway_rounded, _metro.length),
            (2, 'Cercanías', Icons.train_rounded, _cercanias.length),
          ])
            Expanded(
              flex: i == 2 ? 5 : 4,
              child: Padding(
                padding: EdgeInsets.only(right: i < 2 ? 6 : 0),
                child: Material(
                  color: _mode == i ? Rosa.oscuro : Colors.white,
                  borderRadius: BorderRadius.circular(30),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(30),
                    onTap: () => setState(() {
                      _mode = i;
                      _selected = null;
                    }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(icon, size: 17, color: _mode == i ? Colors.white : Rosa.texto),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text('$label ($n)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: _mode == i ? Colors.white : Rosa.texto)),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );

  Widget _message(Widget child) => Padding(
        padding: const EdgeInsets.only(top: 24),
        child: child,
      );

  List<Widget> _metroSlivers() {
    if (_loading && _metro.isEmpty) {
      return [
        SliverToBoxAdapter(
            child: _message(const Center(
                child: CircularProgressIndicator(color: Rosa.principal)))),
      ];
    }
    if (_metro.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: _message(const EmptyState(
            icon: Icons.subway_outlined,
            title: 'No hay estaciones de metro cerca',
            subtitle: 'Desplace el mapa y pulse "Buscar en esta zona".',
          )),
        ),
      ];
    }
    return [
      const SliverToBoxAdapter(child: SizedBox(height: 10)),
      SliverList.builder(
        itemCount: _metro.length,
        itemBuilder: (context, i) {
          final m = _metro[i];
          return PinkCard(
            onTap: () => _openMetro(m),
            child: Row(children: [
              const SizedBox(width: 34, height: 34, child: MetroMarker()),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 15.5)),
                    if (m.meters != null)
                      Text('a ${m.meters} m',
                          style: TextStyle(
                              fontSize: 12.5,
                              color: Rosa.texto.withValues(alpha: 0.55))),
                    const SizedBox(height: 8),
                    Wrap(spacing: 4, runSpacing: 4, children: [
                      for (final l in m.lines) MetroBadge(l, size: 24),
                    ]),
                  ],
                ),
              ),
              const CircleButton(
                icon: Icons.arrow_forward_rounded,
                background: Rosa.oscuro,
                foreground: Colors.white,
                size: 42,
              ),
            ]),
          );
        },
      ),
    ];
  }

  List<Widget> _cercaniasSlivers() {
    if (_loading && _cercanias.isEmpty) {
      return [
        SliverToBoxAdapter(
            child: _message(const Center(
                child: CircularProgressIndicator(color: Rosa.principal)))),
      ];
    }
    if (_cercanias.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: _message(const EmptyState(
            icon: Icons.train_outlined,
            title: 'No hay estaciones de Cercanías cerca',
            subtitle: 'Desplace el mapa y pulse "Buscar en esta zona".',
          )),
        ),
      ];
    }
    return [
      const SliverToBoxAdapter(child: SizedBox(height: 10)),
      SliverList.builder(
        itemCount: _cercanias.length,
        itemBuilder: (context, i) {
          final c = _cercanias[i];
          return PinkCard(
            onTap: () => _openCercanias(c),
            child: Row(children: [
              const SizedBox(width: 34, height: 34, child: CercaniasMarker()),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 15.5)),
                    if (c.meters != null)
                      Text(c.meters! >= 1000
                              ? 'a ${(c.meters! / 1000).toStringAsFixed(1)} km'
                              : 'a ${c.meters} m',
                          style: TextStyle(
                              fontSize: 12.5,
                              color: Rosa.texto.withValues(alpha: 0.55))),
                    const SizedBox(height: 8),
                    Wrap(spacing: 4, runSpacing: 4, children: [
                      for (final l in c.lines) CercaniasBadge(l, size: 22),
                    ]),
                  ],
                ),
              ),
              const CircleButton(
                icon: Icons.arrow_forward_rounded,
                background: Rosa.oscuro,
                foreground: Colors.white,
                size: 42,
              ),
            ]),
          );
        },
      ),
    ];
  }

  List<Widget> _busSlivers() {
    if (_loading && _stops.isEmpty) {
      return [
        SliverToBoxAdapter(
            child: _message(const Center(
                child: CircularProgressIndicator(color: Rosa.principal)))),
      ];
    }
    if (_error != null) {
      return [SliverToBoxAdapter(child: _message(ErrorView(_error!, onRetry: _load)))];
    }
    if (_stops.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: _message(EmptyState(
            icon: Icons.location_off_outlined,
            title: 'No hay paradas en esta zona',
            subtitle: 'Desplace el mapa y pulse "Buscar en esta zona".',
            action: SizedBox(
              width: 260,
              child: ArrowPill(
                text: 'Ir al centro de Madrid',
                onTap: () => _load(at: _madridCenter),
              ),
            ),
          )),
        ),
      ];
    }
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Row(children: [
            const BigTitle('Paradas cercanas', size: 22),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
              decoration: BoxDecoration(
                  color: Rosa.principal, borderRadius: BorderRadius.circular(20)),
              child: Text('${_stops.length}',
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, color: Colors.white)),
            ),
          ]),
        ),
      ),
      SliverList.builder(
        itemCount: _stops.length,
        itemBuilder: (context, i) {
          final s = _stops[i];
          final selected = _selected?.id == s.id;
          return PinkCard(
            color: selected ? Rosa.oscuro : Colors.white,
            onTap: () => s.position != null ? _select(s) : openStop(context, s),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 15.5,
                              color: selected ? Colors.white : Rosa.texto)),
                      const SizedBox(height: 2),
                      Text(
                        'Parada ${s.id}${s.meters != null ? ' · ${s.meters} m' : ''}',
                        style: TextStyle(
                            fontSize: 12.5,
                            color: (selected ? Colors.white : Rosa.texto)
                                .withValues(alpha: 0.55)),
                      ),
                      if (s.lines.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        LineChips(s.lines, max: 7),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                CircleButton(
                  icon: Icons.arrow_forward_rounded,
                  background: selected ? Rosa.principal : Rosa.oscuro,
                  foreground: Colors.white,
                  size: 42,
                  tooltip: 'Ver llegadas',
                  onTap: () => openStop(context, s),
                ),
              ],
            ),
          );
        },
      ),
    ];
  }
}


/// Pista para quien abre la app por primera vez.
class _MapHint extends StatelessWidget {
  const _MapHint();

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(30),
            boxShadow: Rosa.sombra,
          ),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.touch_app_rounded, size: 18, color: Rosa.principal),
            SizedBox(width: 8),
            Flexible(
              child: Text('Toque una parada para ver cuándo llega su autobús',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            ),
          ]),
        ),
      );
}

/// Tarjeta rápida de la parada tocada en el mapa, con los próximos
/// autobuses en directo, sin tener que entrar en ella.
class StopPreview extends StatefulWidget {
  final BusStop stop;
  final VoidCallback onOpen;
  final VoidCallback onClose;
  const StopPreview(
      {super.key, required this.stop, required this.onOpen, required this.onClose});

  @override
  State<StopPreview> createState() => _StopPreviewState();
}

class _StopPreviewState extends State<StopPreview> {
  StopArrivals? _data;
  Timer? _poll;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => _refresh());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _data != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final d = await EmtApi.instance.arrivals(widget.stop.id);
      if (mounted) setState(() => _data = d);
    } catch (_) {}
  }

  int _left(Arrival a) {
    if (a.isFar) return 1 << 30;
    final passed = DateTime.now().difference(_data!.fetchedAt).inSeconds;
    return (a.seconds - passed).clamp(0, 1 << 30);
  }

  String _fmt(int s) =>
      s >= 1 << 29 ? '+20 min' : (s < 60 ? 'Ya' : '${(s / 60).floor()} min');

  @override
  Widget build(BuildContext context) {
    final s = widget.stop;
    final arr = _data == null
        ? <Arrival>[]
        : (_data!.arrivals.toList()..sort((a, b) => _left(a).compareTo(_left(b))));
    return Material(
      color: Colors.white,
      elevation: 0,
      borderRadius: BorderRadius.circular(Rosa.radio),
      child: InkWell(
        borderRadius: BorderRadius.circular(Rosa.radio),
        onTap: widget.onOpen,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Rosa.radio),
            boxShadow: Rosa.sombra,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(color: Rosa.principal, shape: BoxShape.circle),
                  child: const Icon(Icons.directions_bus_rounded, color: Colors.white, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
                    Text(
                        'Parada ${s.id}${s.meters != null ? ' · a ${s.meters} m' : ''}',
                        style: TextStyle(
                            fontSize: 12, color: Rosa.texto.withValues(alpha: 0.55))),
                  ]),
                ),
                IconButton(
                  tooltip: 'Cerrar',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: widget.onClose,
                ),
              ]),
              const SizedBox(height: 10),
              SizedBox(
                height: 40,
                child: _data == null
                    ? Row(children: [
                        const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Rosa.principal)),
                        const SizedBox(width: 10),
                        Text('Consultando llegadas…',
                            style: TextStyle(color: Rosa.texto.withValues(alpha: 0.6))),
                      ])
                    : arr.isEmpty
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: Text('Sin llegadas previstas ahora mismo',
                                style: TextStyle(color: Rosa.texto.withValues(alpha: 0.6))),
                          )
                        : ListView(
                            scrollDirection: Axis.horizontal,
                            children: [
                              for (final a in arr.take(6))
                                Container(
                                  margin: const EdgeInsets.only(right: 8),
                                  padding: const EdgeInsets.fromLTRB(6, 4, 12, 4),
                                  decoration: BoxDecoration(
                                    color: Rosa.fondo,
                                    borderRadius: BorderRadius.circular(30),
                                  ),
                                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                                    LineBadge(a.line, height: 28),
                                    const SizedBox(width: 8),
                                    Text(_fmt(_left(a)),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w800, fontSize: 16)),
                                  ]),
                                ),
                            ],
                          ),
              ),
              const SizedBox(height: 6),
              Row(children: [
                Text('Toque para ver todo y activar el aviso',
                    style: TextStyle(
                        fontSize: 12,
                        color: Rosa.principal,
                        fontWeight: FontWeight.w600)),
                const Icon(Icons.chevron_right_rounded, color: Rosa.principal, size: 18),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
