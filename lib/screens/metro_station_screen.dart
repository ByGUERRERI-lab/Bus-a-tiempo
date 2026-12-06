import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../api/crtm_api.dart';
import '../models.dart';
import '../services/arrival_watcher.dart';
import '../services/notification_service.dart';
import '../services/web_push.dart';
import '../theme.dart';
import 'widgets.dart';

/// Estación de metro: próximos trenes de cada línea y sentido, en directo.
class MetroStationScreen extends StatefulWidget {
  final MetroStation station;
  const MetroStationScreen({super.key, required this.station});

  @override
  State<MetroStationScreen> createState() => _MetroStationScreenState();
}

class _MetroStationScreenState extends State<MetroStationScreen>
    with WidgetsBindingObserver {
  StopArrivals? _data;
  String? _error;
  bool _loading = true;
  bool _fetching = false;
  Timer? _poll;
  Timer? _tick;

  MetroStation get st => widget.station;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ArrivalWatcher.instance.addListener(_onWatcher);
    _fetch();
    _start();
  }

  void _start() {
    _poll?.cancel();
    _tick?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 15), (_) => _fetch(silent: true));
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _data != null) setState(() {});
    });
  }

  void _stop() {
    _poll?.cancel();
    _tick?.cancel();
  }

  void _onWatcher() {
    if (mounted) setState(() {});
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
    ArrivalWatcher.instance.removeListener(_onWatcher);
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
      final d = await CrtmApi.instance.metroArrivals(st);
      if (!mounted) return;
      setState(() {
        _data = d;
        _error = d.arrivals.isEmpty && _data == null ? 'Sin datos' : null;
        _loading = false;
      });
      await ArrivalWatcher.instance.feed(st.key, d);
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

  int _remaining(Arrival a) {
    final left = a.seconds - DateTime.now().difference(_data!.fetchedAt).inSeconds;
    return left < 0 ? 0 : left;
  }

  String _mins(Arrival a) {
    final s = _remaining(a);
    return s < 60 ? 'Llegando' : '${(s / 60).floor()} min';
  }

  DateTime _etaOf(Arrival a) => _data!.fetchedAt.add(Duration(seconds: a.seconds));

  bool _isWatched(Arrival a) {
    final t = ArrivalWatcher.instance.target;
    if (t == null || _data == null) return false;
    return identical(ArrivalWatcher.match(t, st.key, _data!.arrivals, _data!.fetchedAt), a);
  }

  Future<void> _toggleWatch(Arrival a) async {
    final w = ArrivalWatcher.instance;
    if (_isWatched(a)) {
      await w.stop();
      return;
    }
    final webPerm = kIsWeb ? WebPush.instance.beginPermission() : null;
    if (NotificationService.instance.supported) {
      final ok = await NotificationService.instance.requestPermission();
      if (!ok) {
        if (mounted) showNotificationsDeniedHint(context);
        return;
      }
    }
    await w.start(WatchTarget(
      metroStation: st,
      stopPosition: st.position,
      stopId: st.key,
      stopName: 'Metro ${st.name}',
      line: a.line,
      busId: '',
      destination: a.destination,
      eta: _etaOf(a),
    ));
    if (!mounted || !w.active) return;
    if (kIsWeb) {
      final t = w.target;
      if (t == null) return;
      final msg = await WebPush.instance.watch(t, webPerm!);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Siguiendo el metro de la línea ${a.line} dirección ${a.destination}. '
          'Le avisaremos ${ArrivalWatcher.whenText(w.target)}.'),
    ));
  }

  /// Próximos trenes agrupados por línea y dirección.
  Map<String, List<Arrival>> get _groups {
    final g = <String, List<Arrival>>{};
    for (final a in _data?.arrivals ?? const <Arrival>[]) {
      g.putIfAbsent('${a.line}|${a.destination}', () => []).add(a);
    }
    return g;
  }

  @override
  Widget build(BuildContext context) {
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
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const SizedBox(width: 26, height: 26, child: MetroMarker()),
                      const SizedBox(width: 8),
                      Text('METRO DE MADRID',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1.4,
                              color: Rosa.texto.withValues(alpha: 0.55))),
                    ]),
                    const SizedBox(height: 6),
                    BigTitle(st.name, size: 30),
                    const SizedBox(height: 10),
                    Wrap(spacing: 6, children: [for (final l in st.lines) MetroBadge(l)]),
                  ],
                ),
              ),
              if (_loading && _data == null)
                const Padding(
                  padding: EdgeInsets.only(top: 60),
                  child: Center(child: CircularProgressIndicator(color: Rosa.principal)),
                )
              else if (_error != null && _data == null)
                ErrorView(_error!, onRetry: _fetch)
              else if (_data!.arrivals.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 30),
                  child: EmptyState(
                    icon: Icons.train_outlined,
                    title: 'Sin trenes previstos',
                    subtitle: 'Es posible que el metro no preste servicio a esta hora.',
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Row(children: [
                    const LiveDot(),
                    const SizedBox(width: 8),
                    const Text('En directo · Consorcio de Transportes',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text(
                        'hace ${DateTime.now().difference(_data!.fetchedAt).inSeconds} s',
                        style: TextStyle(
                            fontSize: 12, color: Rosa.texto.withValues(alpha: 0.5))),
                  ]),
                ),
                for (final e in _groups.entries) _groupCard(e.value),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _groupCard(List<Arrival> list) {
    final a = list.first;
    return PinkCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            MetroBadge(a.line, size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Dirección', style: TextStyle(fontSize: 11, color: Rosa.texto.withValues(alpha: 0.5))),
                  Text(a.destination,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                ],
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            for (final t in list.take(3))
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Material(
                    color: identical(t, a)
                        ? (_remaining(t) < 180 ? Rosa.principal : Rosa.oscuro)
                        : Rosa.tarjeta,
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => _toggleWatch(t),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(children: [
                          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                            if (_isWatched(t))
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: Icon(Icons.notifications_active_rounded,
                                    size: 14,
                                    color: identical(t, a) ? Colors.white : Rosa.principal),
                              ),
                            Text(_mins(t),
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                  color: identical(t, a) ? Colors.white : Rosa.texto,
                                )),
                          ]),
                          Text(
                            _clock(_data!.fetchedAt.add(Duration(seconds: t.seconds))),
                            style: TextStyle(
                              fontSize: 11,
                              color: identical(t, a)
                                  ? Colors.white70
                                  : Rosa.texto.withValues(alpha: 0.55),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 6),
          Text('Toque un tren para recibir un aviso antes de que llegue.',
              style: TextStyle(fontSize: 11, color: Rosa.texto.withValues(alpha: 0.45))),
        ],
      ),
    );
  }

  static String _clock(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
