import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../api/walk_api.dart';
import '../services/reminder.dart';
import '../services/trip_planner.dart';
import '../theme.dart';
import '../utils/geo.dart';
import 'home_screen.dart';
import 'metro_station_screen.dart';
import 'widgets.dart';

/// Detalle de una ruta: mapa con el recorrido completo y los pasos a seguir.
class TripScreen extends StatefulWidget {
  final TripOption option;
  final String fromName;
  final String toName;

  /// Hora a la que quiere llegar (null = salir ahora).
  final DateTime? arriveBy;
  const TripScreen(
      {super.key,
      required this.option,
      required this.fromName,
      required this.toName,
      this.arriveBy});

  @override
  State<TripScreen> createState() => _TripScreenState();
}

class _TripScreenState extends State<TripScreen> {
  final _map = MapController();
  WalkRoute? _walkStart, _walkEnd;
  List<WalkRoute?> _walkTransfers = const [];
  bool _touchingMap = false;

  TripOption get o => widget.option;

  @override
  void initState() {
    super.initState();
    _loadWalks();
  }

  Future<void> _loadWalks() async {
    final legs = o.legs;
    final results = await Future.wait([
      WalkApi.route(o.from, legs.first.board.position!),
      WalkApi.route(legs.last.alight.position!, o.to),
      // Transbordos andando por la calle (entre dos líneas de metro se va
      // por los pasillos de la estación: no hace falta ruta).
      for (var i = 0; i < legs.length - 1; i++)
        _walksOutside(i)
            ? WalkApi.route(legs[i].alight.position!, legs[i + 1].board.position!)
            : Future<WalkRoute?>.value(null),
    ]);
    if (!mounted) return;
    setState(() {
      _walkStart = results[0];
      _walkEnd = results[1];
      _walkTransfers = results.sublist(2);
    });
  }

  /// true si en el transbordo [i] se anda por la calle.
  bool _walksOutside(int i) => !(o.legs[i].metro && o.legs[i + 1].metro);

  WalkRoute? _walkTransfer(int i) =>
      i < _walkTransfers.length ? _walkTransfers[i] : null;

  List<LatLng> get _allPoints => [
        o.from,
        o.to,
        for (final l in o.legs) ...l.path,
      ];

  void _fit() {
    try {
      _map.fitCamera(CameraFit.coordinates(
          coordinates: _allPoints, padding: const EdgeInsets.all(48)));
    } catch (_) {}
  }

  static const _diasLargos = [
    'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'
  ];
  static const _meses = [
    'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto',
    'septiembre', 'octubre', 'noviembre', 'diciembre'
  ];

  static bool _isToday(DateTime d) {
    final n = DateTime.now();
    return d.year == n.year && d.month == n.month && d.day == n.day;
  }

  /// "viernes 28 de noviembre"
  static String _fecha(DateTime d) =>
      '${_diasLargos[d.weekday - 1]} ${d.day} de ${_meses[d.month - 1]}';

  static const _motes = ['mi amor', 'mi niña', 'baby', 'cariño', 'mi vida', 'bebé'];

  Future<void> _remind(DateTime leave, DateTime arrive) async {
    // El permiso (en la web) se pide en este mismo toque.
    final perm = Reminder.beginPermission();
    final first = o.legs.first;
    final mote = _motes[Random().nextInt(_motes.length)];
    final what = first.metro
        ? 'el metro (línea ${first.line}) en ${first.board.name}'
        : 'el ${first.line} en ${first.board.name}';
    final msg = await Reminder.schedule(
      leave,
      'Hora de salir, $mote',
      'Coge $what para llegar a ${widget.toName} a las ${_clock(arrive)}.',
      permission: perm,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _timeBox(String label, String value) => Column(children: [
        Text(label,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 12.5)),
        const SizedBox(height: 4),
        Text(value,
            style: const TextStyle(
                color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700)),
      ]);

  static String _clock(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  String _walkText(WalkRoute? w, int fallbackM) {
    final m = w?.meters ?? fallbackM;
    final secs = w?.seconds ?? TripOption.walkSecs(fallbackM);
    return '${(secs / 60).ceil()} min (${m >= 1000 ? '${(m / 1000).toStringAsFixed(1)} km' : '$m m'})';
  }

  @override
  Widget build(BuildContext context) {
    final sch = o.schedule(widget.arriveBy);
    final total = sch.arrive.difference(sch.leave).inMinutes;
    final eta = sch.arrive;
    final canRemind = sch.leave.isAfter(DateTime.now().add(const Duration(minutes: 2)));
    return Scaffold(
      backgroundColor: Rosa.fondo,
      body: SafeArea(
        child: ListView(
          physics: _touchingMap
              ? const NeverScrollableScrollPhysics()
              : const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 30),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: Row(children: [
                CircleButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: 'Atrás',
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                const Spacer(),
                StatusPill('$total min · llegada ≈ ${_clock(eta)}', live: false),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
              child: BigTitle('${widget.fromName}\n→ ${widget.toName}', size: 24),
            ),
            // Salida y llegada, bien visibles
            Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
              decoration: BoxDecoration(
                gradient: Rosa.degradado,
                borderRadius: BorderRadius.circular(Rosa.radio),
              ),
              child: Row(children: [
                Expanded(
                  child: _timeBox(
                    'Salida',
                    sch.leave.difference(DateTime.now()).inSeconds < 60
                        ? 'Ya'
                        : _clock(sch.leave),
                  ),
                ),
                Container(width: 1, height: 44, color: Colors.white24),
                Expanded(child: _timeBox('Llegada', _clock(eta))),
                Container(width: 1, height: 44, color: Colors.white24),
                Expanded(child: _timeBox('Duración', '$total min')),
              ]),
            ),
            if (widget.arriveBy != null && !_isToday(sch.leave))
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text('Viaje del ${_fecha(sch.leave)}',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              ),
            if (sch.late)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                    'Saliendo ya no llega a la hora elegida: llegaría hacia las ${_clock(eta)}.',
                    style: const TextStyle(color: Rosa.principal, fontWeight: FontWeight.w600)),
              ),
            if (canRemind)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Rosa.oscuro,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                    ),
                    icon: const Icon(Icons.alarm_add_rounded),
                    label: Text(
                        _isToday(sch.leave)
                            ? 'Avisarme a las ${_clock(sch.leave)} para salir'
                            : 'Avisarme el ${_fecha(sch.leave)} a las ${_clock(sch.leave)}',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    onPressed: () => _remind(sch.leave, sch.arrive),
                  ),
                ),
              ),
            // Mapa del viaje
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                height: 320,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Rosa.radio),
                  child: Listener(
                    onPointerDown: (_) => setState(() => _touchingMap = true),
                    onPointerUp: (_) => setState(() => _touchingMap = false),
                    onPointerCancel: (_) => setState(() => _touchingMap = false),
                    child: FlutterMap(
                      mapController: _map,
                      options: MapOptions(
                        initialCenter: o.from,
                        initialZoom: 14,
                        backgroundColor: Rosa.tarjeta,
                        interactionOptions: const InteractionOptions(
                            flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                        onMapReady: _fit,
                      ),
                      children: [
                        darkMapLayer(),
                        PolylineLayer(polylines: [
                          for (final w in [
                            _walkStart?.path ?? [o.from, o.legs.first.board.position!],
                            _walkEnd?.path ?? [o.legs.last.alight.position!, o.to],
                            for (var i = 0; i < o.legs.length - 1; i++)
                              if (_walksOutside(i))
                                _walkTransfer(i)?.path ??
                                    [o.legs[i].alight.position!, o.legs[i + 1].board.position!],
                          ])
                            Polyline(
                              points: w,
                              strokeWidth: 4,
                              color: const Color(0xFF2F6BFF),
                              pattern: StrokePattern.dashed(segments: const [10, 8]),
                            ),
                          for (final l in o.legs)
                            Polyline(points: l.path, strokeWidth: 8, color: Colors.white),
                          for (final l in o.legs)
                            Polyline(
                              points: l.path,
                              strokeWidth: 4.5,
                              color: l.metro ? metroColor(l.line) : Rosa.principal,
                              // El metro va bajo tierra: se dibuja en línea recta discontinua
                              pattern: l.metro
                                  ? StrokePattern.dashed(segments: const [14, 6])
                                  : const StrokePattern.solid(),
                            ),
                        ]),
                        MarkerLayer(markers: [
                          for (final l in o.legs.where((l) => !l.metro))
                            for (final (p, b) in arrowsAlong(l.path, spacing: 500))
                              Marker(point: p, width: 18, height: 18, child: RouteArrow(b)),
                        ]),
                        MarkerLayer(markers: [
                          for (final l in o.legs) ...[
                            Marker(
                              point: l.board.position!,
                              width: 44,
                              height: 30,
                              child: Center(
                                  child: l.metro
                                      ? MetroBadge(l.line, size: 26)
                                      : LineBadge(l.line, height: 26, highlight: true)),
                            ),
                            Marker(
                              point: l.alight.position!,
                              width: 16,
                              height: 16,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Rosa.principal, width: 3.5),
                                ),
                              ),
                            ),
                          ],
                          Marker(point: o.from, width: 22, height: 22, child: const MeMarker()),
                          Marker(
                            point: o.to,
                            width: 40,
                            height: 50,
                            alignment: Alignment.topCenter,
                            child: const DestinationPin(),
                          ),
                        ]),
                        osmAttribution(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 22, 20, 8),
              child: BigTitle('Cómo ir', size: 22),
            ),
            ..._steps(),
          ],
        ),
      ),
    );
  }

  List<Widget> _steps() {
    final out = <Widget>[];
    final legs = o.legs;
    out.add(_step(
      icon: Icons.directions_walk_rounded,
      title: legs.first.metro
          ? 'Camine hasta la estación de metro ${legs.first.board.name}'
          : 'Camine hasta la parada ${legs.first.board.name}',
      subtitle: legs.first.metro
          ? _walkText(_walkStart, o.walkStartM)
          : 'Parada ${legs.first.board.id} · ${_walkText(_walkStart, o.walkStartM)}',
      action: legs.first.metro ? 'Ver trenes' : 'Ver llegadas',
      onAction: () => legs.first.metro
          ? Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => MetroStationScreen(station: legs.first.boardStation!)))
          : openStop(context, legs.first.board),
    ));
    for (var i = 0; i < legs.length; i++) {
      final l = legs[i];
      final next = l.nextArrivalSecs;
      final what = l.metro ? 'tren' : 'autobús';
      out.add(_step(
        line: l.line,
        metro: l.metro,
        title: l.metro
            ? 'Coja el metro línea ${l.line} dirección ${l.towards}'
            : 'Coja la línea ${l.line} dirección ${l.towards}',
        subtitle: [
          '${l.stopsCount} ${l.metro ? (l.stopsCount == 1 ? 'estación' : 'estaciones') : (l.stopsCount == 1 ? 'parada' : 'paradas')} · ≈ ${(l.rideSecs / 60).ceil()} min',
          if (i == 0 && next != null)
            next < 60 ? 'próximo $what llegando' : 'próximo $what en ${(next / 60).floor()} min',
        ].join(' · '),
      ));
      out.add(_step(
        icon: Icons.flag_outlined,
        title: 'Baje en ${l.alight.name}',
        subtitle: l.metro ? 'Estación de metro' : 'Parada ${l.alight.id}',
      ));
      if (i < legs.length - 1) {
        final nx = legs[i + 1];
        final walk = _walkText(_walkTransfer(i), o.transferWalkAt(i));
        if (nx.metro && l.metro) {
          out.add(_step(
            icon: Icons.transfer_within_a_station_rounded,
            title: 'Transbordo a la línea ${nx.line} en ${nx.board.name}',
            subtitle: 'Por los pasillos de la estación',
          ));
        } else if (nx.metro) {
          out.add(_step(
            icon: Icons.transfer_within_a_station_rounded,
            title: 'Camine hasta la estación de metro ${nx.board.name}',
            subtitle: walk,
            action: 'Ver trenes',
            onAction: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => MetroStationScreen(station: nx.boardStation!))),
          ));
        } else {
          out.add(_step(
            icon: Icons.transfer_within_a_station_rounded,
            title: nx.board.id == l.alight.id && !l.metro
                ? 'Transbordo en la misma parada'
                : 'Camine hasta la parada ${nx.board.name}',
            subtitle: 'Parada ${nx.board.id}'
                '${nx.board.id == l.alight.id && !l.metro ? '' : ' · $walk'}',
            action: 'Ver llegadas',
            onAction: () => openStop(context, nx.board),
          ));
        }
      }
    }
    out.add(_step(
      icon: Icons.location_on_rounded,
      title: 'Camine hasta ${widget.toName}',
      subtitle: _walkText(_walkEnd, o.walkEndM),
      last: true,
    ));
    return out;
  }

  Widget _step({
    IconData? icon,
    String? line,
    bool metro = false,
    required String title,
    required String subtitle,
    String? action,
    VoidCallback? onAction,
    bool last = false,
  }) {
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(width: 22),
        SizedBox(
          width: 40,
          child: Column(children: [
            const SizedBox(height: 10),
            line != null
                ? (metro ? MetroBadge(line, size: 32) : LineBadge(line, height: 32, highlight: true))
                : Container(
                    width: 32,
                    height: 32,
                    decoration: const BoxDecoration(color: Rosa.claro, shape: BoxShape.circle),
                    child: Icon(icon, size: 18, color: Rosa.principal),
                  ),
            if (!last) Expanded(child: Container(width: 2.5, color: Rosa.claro)),
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 16, right: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: TextStyle(fontSize: 12.5, color: Rosa.texto.withValues(alpha: 0.6))),
                if (action != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Rosa.principal,
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 30),
                      ),
                      onPressed: onAction,
                      child: Text('$action →'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}
