import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../api/geocode_api.dart';
import '../services/trip_planner.dart';
import '../theme.dart';
import 'home_shortcuts.dart';
import 'place_picker.dart';
import 'trip_screen.dart';
import 'widgets.dart';

/// Pestaña "Ruta": de dónde sale y a dónde va → qué autobús coger.
class PlannerTab extends StatefulWidget {
  const PlannerTab({super.key});

  @override
  State<PlannerTab> createState() => _PlannerTabState();
}

class _PlannerTabState extends State<PlannerTab> {
  Place? _from;
  Place? _to;
  List<TripOption>? _options;
  bool _loading = false;
  String? _error;

  /// Hora a la que quiere llegar (null = salir ahora).
  DateTime? _arriveBy;

  Future<void> _pickArrival() async {
    final now = DateTime.now();
    final initial = _arriveBy ?? now.add(const Duration(hours: 1));
    final today = DateTime(now.year, now.month, now.day);
    // 1) El día
    final day = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: today,
      lastDate: today.add(const Duration(days: 60)),
      helpText: '¿Qué día quiere llegar?',
      confirmText: 'Siguiente',
      cancelText: 'Cancelar',
    );
    if (day == null || !mounted) return;
    // 2) La hora
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      helpText: '¿A qué hora quiere llegar?',
      confirmText: 'Aceptar',
      cancelText: 'Cancelar',
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (t == null) return;
    final d = DateTime(day.year, day.month, day.day, t.hour, t.minute);
    if (d.isBefore(now.add(const Duration(minutes: 5)))) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Esa hora ya ha pasado. Elija una hora más tarde.')));
      return;
    }
    setState(() => _arriveBy = d);
  }

  static const _dias = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];

  /// "hoy a las 12:30", "mañana a las 9:00", "el vie 28 a las 18:15".
  String _when(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = DateTime(d.year, d.month, d.day).difference(today).inDays;
    final day = diff == 0
        ? 'hoy'
        : diff == 1
            ? 'mañana'
            : 'el ${_dias[d.weekday - 1]} ${d.day}';
    return '$day a las ${_clock(d)}';
  }

  Widget _whenRow() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Row(children: [
          Expanded(
            child: _whenPill('Salir ahora', Icons.near_me_rounded, _arriveBy == null,
                () => setState(() => _arriveBy = null)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _whenPill(
                _arriveBy == null
                    ? 'Llegar a una hora'
                    : 'Llegar ${_when(_arriveBy!)}',
                Icons.flag_rounded,
                _arriveBy != null,
                _pickArrival),
          ),
        ]),
      );

  Widget _whenPill(String text, IconData icon, bool on, VoidCallback onTap) => Material(
        color: on ? Rosa.oscuro : Colors.white,
        borderRadius: BorderRadius.circular(30),
        child: InkWell(
          borderRadius: BorderRadius.circular(30),
          onTap: onTap,
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(30),
              boxShadow: on ? null : Rosa.sombra,
            ),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 18, color: on ? Colors.white : Rosa.texto),
              const SizedBox(width: 6),
              Flexible(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                        color: on ? Colors.white : Rosa.texto)),
              ),
            ]),
          ),
        ),
      );

  @override
  void initState() {
    super.initState();
    plannerRequest.addListener(_onRequest);
  }

  @override
  void dispose() {
    plannerRequest.removeListener(_onRequest);
    super.dispose();
  }

  /// Llega desde "Ir a casa" / "Ir a la universidad": origen = donde está ahora.
  Future<void> _onRequest() async {
    final dest = plannerRequest.value;
    if (dest == null) return;
    // Lo vaciamos después, para que la pantalla principal también lo vea.
    Future.microtask(() => plannerRequest.value = null);
    setState(() {
      _to = dest;
      _from = null;
      _options = null;
      _error = null;
      _loading = true;
    });
    final me = await _myLocation();
    if (!mounted) return;
    if (me == null) {
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('No se ha podido obtener su ubicación. Elija el origen.')));
      return;
    }
    setState(() => _from = me);
    await _plan();
  }

  static Future<Place?> _myLocation() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        return null;
      }
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 8)),
      ).timeout(const Duration(seconds: 9));
      return Place('Mi ubicación', '', LatLng(p.latitude, p.longitude));
    } catch (_) {
      try {
        final p = await Geolocator.getLastKnownPosition();
        if (p != null) return Place('Mi ubicación', '', LatLng(p.latitude, p.longitude));
      } catch (_) {}
      return null;
    }
  }

  Future<void> _pick(bool origin) async {
    final p = await Navigator.of(context).push<Place>(MaterialPageRoute(
      builder: (_) => PlacePicker(
        title: origin ? '¿Desde dónde sale?' : '¿A dónde va?',
        allowMyLocation: true,
      ),
    ));
    if (p == null) return;
    setState(() {
      if (origin) {
        _from = p;
      } else {
        _to = p;
      }
      _options = null;
    });
    if (_from != null && _to != null) _plan();
  }

  void _swap() {
    setState(() {
      final t = _from;
      _from = _to;
      _to = t;
      _options = null;
    });
    if (_from != null && _to != null) _plan();
  }

  Future<void> _plan() async {
    final from = _from, to = _to;
    if (from == null || to == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await TripPlanner.plan(from.position, to.position);
      if (!mounted) return;
      setState(() {
        _options = r;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 18, 0, 120),
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 20),
          child: BigTitle('¿A dónde\nquiere ir?', size: 34),
        ),
        const SizedBox(height: 18),
        // Origen y destino
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(Rosa.radio),
            boxShadow: Rosa.sombra,
          ),
          child: Row(children: [
            Column(children: [
              const Icon(Icons.trip_origin_rounded, color: Color(0xFF2F6BFF), size: 18),
              Container(width: 2, height: 30, color: Rosa.tarjeta),
              const Icon(Icons.location_on_rounded, color: Rosa.principal, size: 20),
            ]),
            const SizedBox(width: 12),
            Expanded(
              child: Column(children: [
                _field('Origen', _from, () => _pick(true)),
                const Divider(height: 1),
                _field('Destino', _to, () => _pick(false)),
              ]),
            ),
            IconButton(
              tooltip: 'Intercambiar origen y destino',
              icon: const Icon(Icons.swap_vert_rounded),
              onPressed: _swap,
            ),
          ]),
        ),
        _whenRow(),
        const SizedBox(height: 8),
        _results(),
      ],
    );
  }

  Widget _field(String label, Place? p, VoidCallback onTap) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: TextStyle(
                          fontSize: 11, color: Rosa.texto.withValues(alpha: 0.5))),
                  Text(p?.name ?? 'Elegir…',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p == null ? Rosa.texto.withValues(alpha: 0.4) : Rosa.texto,
                      )),
                ],
              ),
            ),
          ]),
        ),
      );

  Widget _results() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.only(top: 60),
        child: Column(children: [
          CircularProgressIndicator(color: Rosa.principal),
          SizedBox(height: 14),
          Text('Calculando las mejores rutas…'),
        ]),
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 30),
        child: ErrorView(_error!, onRetry: _plan),
      );
    }
    final opts = _options;
    if (opts == null) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(22, 20, 22, 0),
        child: Text('Elija el origen y el destino. La aplicación le indicará qué '
            'autobús o metro coger, dónde subir y bajar, y cuándo pasa el próximo.'),
      );
    }
    if (opts.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 30),
        child: EmptyState(
          icon: Icons.directions_bus_outlined,
          title: 'No se ha encontrado una ruta',
          subtitle: 'Ni los autobuses de la EMT ni el metro unen estos puntos. Si el destino está fuera de Madrid capital '
              '(por ejemplo, Parque Warner), se suele llegar en Cercanías o en '
              'autobús interurbano, que la aplicación aún no calcula.',
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, 2),
          child: BigTitle('Opciones', size: 22),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: Text(
              _arriveBy == null
                  ? 'Autobús, metro y combinadas, de más rápida a más lenta.'
                  : 'Autobús, metro y combinadas. Hora de salida aproximada, '
                      'con 5 minutos de margen para esperar.',
              style: TextStyle(fontSize: 13, color: Rosa.texto.withValues(alpha: 0.55))),
        ),
        for (var i = 0; i < opts.length; i++) _optionCard(opts[i], best: i == 0),
      ],
    );
  }

  Widget _optionCard(TripOption o, {required bool best}) {
    final total = (o.totalSecs / 60).round();
    final sch = o.schedule(_arriveBy);
    final first = o.legs.first;
    final next = _arriveBy == null ? first.nextArrivalSecs : null;
    final travel = ((o.totalSecs - o.waitSecs) / 60).round();
    return PinkCard(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => TripScreen(
            option: o, fromName: _from!.name, toName: _to!.name, arriveBy: _arriveBy),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            // Secuencia: andar → bus/metro → … → andar (salta de línea si
            // hay muchos tramos y no caben).
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 4,
                children: [
                  const Icon(Icons.directions_walk_rounded, size: 18),
                  for (final l in o.legs) ...[
                    const Icon(Icons.chevron_right_rounded, size: 16, color: Colors.black38),
                    if (l.metro) ...[
                      // Con muchos tramos se quita el rombo para que quepa
                      if (o.legs.length < 3) ...[
                        const SizedBox(width: 22, height: 22, child: MetroMarker()),
                        const SizedBox(width: 3),
                      ],
                      MetroBadge(l.line, size: 26),
                    ] else
                      LineBadge(l.line, height: 28, highlight: true),
                  ],
                  const Icon(Icons.chevron_right_rounded, size: 16, color: Colors.black38),
                  const Icon(Icons.directions_walk_rounded, size: 18),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(
                  _arriveBy == null
                      ? 'Llega ${_clock(sch.arrive)}'
                      : (sch.late ? 'No llega' : 'Salga ${_clock(sch.leave)}'),
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              Text(
                  _arriveBy == null
                      ? '$total min en total'
                      : (sch.late
                          ? 'Llegaría a las ${_clock(sch.arrive)}'
                          : 'Llega ${_when(sch.arrive)} · $travel min'),
                  style: TextStyle(fontSize: 11.5, color: Rosa.texto.withValues(alpha: 0.55))),
            ]),
          ]),
          const SizedBox(height: 10),
          Text(
              first.metro
                  ? 'Metro: entre en ${first.board.name}'
                  : 'Suba en ${first.board.name} (parada ${first.board.id})',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          for (var i = 1; i < o.legs.length; i++)
            Text(
                'Transbordo en ${o.legs[i - 1].alight.name} a la línea ${o.legs[i].line}'
                '${o.legs[i].metro ? ' de metro' : ' de autobús'}',
                style: TextStyle(color: Rosa.texto.withValues(alpha: 0.7))),
          Text('Baje en ${o.legs.last.alight.name}',
              style: TextStyle(color: Rosa.texto.withValues(alpha: 0.7))),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (_arriveBy == null)
              _chip(Icons.logout_rounded,
                  o.leaveInSecs < 60 ? 'Salga ya' : 'Salga a las ${_clock(sch.leave)}',
                  pink: true),
            _chip(Icons.directions_walk_rounded,
                '${(TripOption.walkSecs(o.walkStartM + o.walkEndM + o.transferWalkM) / 60).ceil()} min andando'),
            if (next != null)
              _chip(Icons.schedule_rounded,
                  next < 60
                      ? '${first.metro ? 'Próximo tren' : 'Próximo'}: llegando'
                      : '${first.metro ? 'Próximo tren' : 'Próximo'}: ${(next / 60).floor()} min',
                  live: true),
            if (best) _chip(Icons.star_rounded, 'Más rápida', pink: true),
            _chip(
                o.isMixed
                    ? Icons.commute_rounded
                    : (o.isMetro ? Icons.subway_rounded : Icons.directions_bus_rounded),
                o.isMixed ? 'Bus + metro' : (o.isMetro ? 'Metro' : 'Autobús')),
            if (!o.direct)
              _chip(Icons.transfer_within_a_station_rounded,
                  o.transfers == 1 ? '1 transbordo' : '${o.transfers} transbordos'),
          ]),
        ],
      ),
    );
  }

  Widget _chip(IconData icon, String text, {bool live = false, bool pink = false}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: pink ? Rosa.principal : Rosa.tarjeta,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (live) ...[const LiveDot(), const SizedBox(width: 6)]
          else Icon(icon, size: 14, color: pink ? Colors.white : Rosa.texto),
          if (!live) const SizedBox(width: 4),
          Text(text,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: pink ? Colors.white : Rosa.texto)),
        ]),
      );

  static String _clock(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
