import 'dart:async';

import 'package:flutter/material.dart';

import '../api/cercanias_api.dart';
import '../theme.dart';
import 'widgets.dart';

/// Estación de Cercanías: próximos trenes con el horario de Renfe y, para
/// los que ya circulan, el retraso en directo.
class CercaniasStationScreen extends StatefulWidget {
  final CercaniasStation station;
  const CercaniasStationScreen({super.key, required this.station});

  @override
  State<CercaniasStationScreen> createState() => _CercaniasStationScreenState();
}

class _CercaniasStationScreenState extends State<CercaniasStationScreen>
    with WidgetsBindingObserver {
  CercaniasBoard? _data;
  String? _error;
  bool _loading = true;
  bool _fetching = false;
  Timer? _poll;
  Timer? _tick;

  /// Línea elegida para filtrar (null = todas).
  String? _line;

  CercaniasStation get st => widget.station;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fetch();
    _start();
  }

  void _start() {
    _poll?.cancel();
    _tick?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _fetch(silent: true));
    _tick = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && _data != null) setState(() {});
    });
  }

  void _stop() {
    _poll?.cancel();
    _tick?.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _fetch(silent: true);
      _start();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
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
      final d = await CercaniasApi.instance.departures(st);
      if (!mounted) return;
      setState(() {
        _data = d;
        _error = null;
        _loading = false;
      });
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

  List<CercaniasTrain> get _trains => [
        for (final t in _data?.trains ?? const <CercaniasTrain>[])
          if (_line == null || t.line == _line)
            if (!t.expected.isBefore(DateTime.now().subtract(const Duration(minutes: 1)))) t,
      ];

  @override
  Widget build(BuildContext context) {
    final trains = _trains;
    return Scaffold(
      backgroundColor: Rosa.fondo,
      body: SafeArea(
        child: RefreshIndicator(
          color: Rosa.principal,
          onRefresh: _fetch,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 30),
            children: [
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
                    icon: Icons.refresh_rounded,
                    tooltip: 'Actualizar',
                    onTap: () => _fetch(),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const SizedBox(width: 26, height: 26, child: CercaniasMarker()),
                      const SizedBox(width: 8),
                      Text('CERCANÍAS MADRID',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1.4,
                              color: Rosa.texto.withValues(alpha: 0.55))),
                    ]),
                    const SizedBox(height: 6),
                    BigTitle(st.name, size: 30),
                  ],
                ),
              ),
              // Filtro por línea
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    _filter(null),
                    for (final l in st.lines) _filter(l),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              if (_loading && _data == null)
                const Padding(
                  padding: EdgeInsets.only(top: 60),
                  child: Center(child: CircularProgressIndicator(color: Rosa.principal)),
                )
              else if (_error != null && _data == null)
                ErrorView(_error!, onRetry: _fetch)
              else if (trains.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 30),
                  child: EmptyState(
                    icon: Icons.train_outlined,
                    title: 'Sin trenes en las próximas 2 horas',
                    subtitle: 'Es posible que no haya servicio a esta hora.',
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Row(children: [
                    if (_data!.liveOk) ...[const LiveDot(), const SizedBox(width: 8)],
                    Expanded(
                      child: Text(
                          _data!.liveOk
                              ? 'Horario de Renfe + retrasos en directo'
                              : 'Horario de Renfe (directo no disponible ahora)',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ]),
                ),
                for (final t in trains.take(20)) _trainCard(t),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                  child: Text(
                      'Renfe solo da el retraso de los trenes que ya están circulando. '
                      'Los demás aparecen con la hora del horario.',
                      style: TextStyle(fontSize: 11.5, color: Rosa.texto.withValues(alpha: 0.5))),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _filter(String? line) {
    final on = _line == line;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: on ? Rosa.oscuro : Colors.white,
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => setState(() => _line = line),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: line == null
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text('Todas',
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: on ? Colors.white : Rosa.texto)),
                  )
                : CercaniasBadge(line, size: 26),
          ),
        ),
      ),
    );
  }

  Widget _trainCard(CercaniasTrain t) {
    final left = t.expected.difference(DateTime.now()).inSeconds;
    final mins = left < 60 ? 'Saliendo' : '${(left / 60).floor()} min';
    final late = (t.delaySecs ?? 0) >= 60;
    final String status;
    final Color statusColor;
    if (t.canceled) {
      status = 'Cancelado';
      statusColor = const Color(0xFFD5001C);
    } else if (!t.live) {
      status = 'Según horario';
      statusColor = Rosa.texto.withValues(alpha: 0.5);
    } else if (late) {
      status = 'Retraso de ${(t.delaySecs! / 60).round()} min';
      statusColor = const Color(0xFFD5001C);
    } else {
      status = 'En hora';
      statusColor = const Color(0xFF1E8E3E);
    }
    return PinkCard(
      child: Row(children: [
        CercaniasBadge(t.line, size: 32),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.destination,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15.5,
                    decoration: t.canceled ? TextDecoration.lineThrough : null,
                  )),
              const SizedBox(height: 2),
              Row(children: [
                if (t.live && !t.canceled) ...[const LiveDot(), const SizedBox(width: 6)],
                Flexible(
                  child: Text('$status · tren ${t.trainNumber}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w600, color: statusColor)),
                ),
              ]),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(t.canceled ? '—' : mins,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          Text(
            late && !t.canceled
                ? '${_clock(t.expected)} (${_clock(t.scheduled)})'
                : _clock(t.scheduled),
            style: TextStyle(fontSize: 11.5, color: Rosa.texto.withValues(alpha: 0.55)),
          ),
        ]),
      ]),
    );
  }

  static String _clock(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
