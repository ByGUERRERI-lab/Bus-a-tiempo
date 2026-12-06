import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../api/route_service.dart';
import '../models.dart';
import '../theme.dart';
import 'home_screen.dart';
import 'widgets.dart';

/// Recorrido completo de una línea: mapa + paradas en orden.
class LineScreen extends StatefulWidget {
  final String line;

  /// Parada desde la que se ha abierto (se resalta en el recorrido).
  final String? currentStopId;

  const LineScreen({super.key, required this.line, this.currentStopId});

  @override
  State<LineScreen> createState() => _LineScreenState();
}

class _LineScreenState extends State<LineScreen> {
  List<LineItinerary>? _its;
  int _dir = 0;
  String? _error;
  final _map = MapController();
  bool _mapReady = false;
  bool _touchingMap = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final its = await RouteService.load(widget.line);
      if (!mounted) return;
      // Empezamos por el sentido que pasa por la parada actual.
      var dir = 0;
      if (widget.currentStopId != null) {
        final i = its.indexWhere(
            (it) => it.stops.any((s) => s.id == widget.currentStopId));
        if (i >= 0) dir = i;
      }
      setState(() {
        _its = its;
        _dir = dir;
      });
      _fit();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _fit() {
    final its = _its;
    if (!_mapReady || its == null) return;
    final pts = its[_dir].drawPoints;
    if (pts.length < 2) return;
    try {
      _map.fitCamera(CameraFit.coordinates(
          coordinates: pts, padding: const EdgeInsets.all(40)));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Rosa.fondo,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: Row(children: [
                CircleButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: 'Atrás',
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 14),
                LineBadge(widget.line, height: 44, highlight: true),
                const SizedBox(width: 12),
                const Expanded(child: BigTitle('Recorrido', size: 26)),
              ]),
            ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_error != null) return ErrorView(_error!, onRetry: _load);
    final its = _its;
    if (its == null) {
      return const Center(child: CircularProgressIndicator(color: Rosa.principal));
    }
    final it = its[_dir];
    final pts = it.drawPoints;

    return ListView(
      physics: _touchingMap
          ? const NeverScrollableScrollPhysics()
          : const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 30),
      children: [
        // Selector de sentido
        if (its.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: Row(children: [
              for (var i = 0; i < its.length; i++)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: i == 0 ? 6 : 0, left: i == 0 ? 0 : 6),
                    child: Material(
                      color: i == _dir ? Rosa.principal : Colors.white,
                      borderRadius: BorderRadius.circular(30),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(30),
                        onTap: () {
                          setState(() => _dir = i);
                          _fit();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          child: Text('Hacia ${its[i].to}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: i == _dir ? Colors.white : Rosa.texto,
                              )),
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        // Mapa del recorrido
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SizedBox(
            height: 240,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Rosa.radio),
              child: Listener(
               onPointerDown: (_) => setState(() => _touchingMap = true),
               onPointerUp: (_) => setState(() => _touchingMap = false),
               onPointerCancel: (_) => setState(() => _touchingMap = false),
               child: FlutterMap(
                mapController: _map,
                options: MapOptions(
                  initialCenter: pts.isNotEmpty ? pts.first : const LatLng(40.4169, -3.7035),
                  initialZoom: 13,
                  backgroundColor: Rosa.tarjeta,
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                  ),
                  onMapReady: () {
                    _mapReady = true;
                    _fit();
                  },
                ),
                children: [
                  darkMapLayer(),
                  PolylineLayer(polylines: [
                    Polyline(points: pts, strokeWidth: 8, color: Colors.white),
                    Polyline(points: pts, strokeWidth: 4.5, color: Rosa.principal),
                  ]),
                  MarkerLayer(markers: [
                    for (final s in it.stops)
                      if (s.position != null)
                        Marker(
                          point: s.position!,
                          width: s.id == widget.currentStopId ? 22 : 12,
                          height: s.id == widget.currentStopId ? 22 : 12,
                          child: Container(
                            decoration: BoxDecoration(
                              color: s.id == widget.currentStopId
                                  ? Rosa.oscuro
                                  : Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(color: Rosa.principal, width: 2.5),
                            ),
                          ),
                        ),
                  ]),
                  osmAttribution(),
                ],
              ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
          child: Text('${it.stops.length} paradas · de ${it.from} a ${it.to}',
              style: TextStyle(color: Rosa.texto.withValues(alpha: 0.6))),
        ),
        // Paradas en orden, con una línea vertical tipo cronograma
        for (var i = 0; i < it.stops.length; i++)
          _stopRow(it.stops[i], first: i == 0, last: i == it.stops.length - 1),
      ],
    );
  }

  Widget _stopRow(BusStop s, {required bool first, required bool last}) {
    final current = s.id == widget.currentStopId;
    return InkWell(
      onTap: () => openStop(context, s),
      child: IntrinsicHeight(
        child: Row(children: [
          const SizedBox(width: 30),
          SizedBox(
            width: 20,
            child: Stack(alignment: Alignment.center, children: [
              Column(children: [
                Expanded(
                    child: Container(
                        width: 3, color: first ? Colors.transparent : Rosa.claro)),
                Expanded(
                    child: Container(
                        width: 3, color: last ? Colors.transparent : Rosa.claro)),
              ]),
              Container(
                width: current ? 18 : 12,
                height: current ? 18 : 12,
                decoration: BoxDecoration(
                  color: current || first || last ? Rosa.principal : Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: Rosa.principal, width: 2.5),
                ),
              ),
            ]),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.name,
                      style: TextStyle(
                        fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                        color: current ? Rosa.principal : Rosa.texto,
                      )),
                  Text(current ? 'Parada ${s.id} · está usted aquí' : 'Parada ${s.id}',
                      style: TextStyle(
                          fontSize: 12, color: Rosa.texto.withValues(alpha: 0.5))),
                ],
              ),
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: Rosa.texto.withValues(alpha: 0.3)),
          const SizedBox(width: 16),
        ]),
      ),
    );
  }
}
