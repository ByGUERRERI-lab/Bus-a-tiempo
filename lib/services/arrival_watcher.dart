import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../api/crtm_api.dart';
import '../api/emt_api.dart';
import '../models.dart';
import 'notification_service.dart';
import 'prefs_store.dart';
import 'web_push.dart';

/// Autobús concreto que el usuario quiere seguir.
class WatchTarget {
  final String stopId;
  final String stopName;
  final String line;
  final String busId;
  final String destination;
  DateTime eta;

  /// Si es un tren de metro: la estación (para consultar sus tiempos).
  final MetroStation? metroStation;
  bool get isMetro => metroStation != null;

  /// Dónde está la parada (para calcular lo que se tarda andando).
  final LatLng? stopPosition;

  /// Segundos andando hasta la parada que se suman al aviso (0 si no).
  int walkSeconds = 0;

  WatchTarget({
    this.metroStation,
    this.stopPosition,
    required this.stopId,
    required this.stopName,
    required this.line,
    required this.busId,
    required this.destination,
    required this.eta,
  });
}

/// Sigue un autobús EN SEGUNDO PLANO, sin depender de ninguna pantalla:
///  · cada 20 s consulta su hora real de llegada,
///  · actualiza la notificación fija "Siguiendo línea X · N min",
///  · reprograma la alarma de respaldo,
///  · y cuando falta 3 min lanza el aviso fuerte y termina.
class ArrivalWatcher extends ChangeNotifier {
  ArrivalWatcher._();
  static final ArrivalWatcher instance = ArrivalWatcher._();

  /// Segundos de antelación del aviso para este seguimiento: los minutos
  /// elegidos en Ajustes más, si se pide, lo que se tarda andando.
  static int alertFor(WatchTarget t) =>
      PrefsStore.instance.alertMinutes * 60 + t.walkSeconds;

  /// "a 3 minutos" o "con tiempo para llegar andando (unos 6 min)".
  static String whenText(WatchTarget? t) {
    if (t != null && t.walkSeconds > 0) {
      return 'con tiempo para llegar andando (unos ${(t.walkSeconds / 60).ceil()} min a pie)';
    }
    return 'a ${PrefsStore.instance.alertText}';
  }
  static const _pollEvery = Duration(seconds: 20);

  WatchTarget? _target;
  WatchTarget? get target => _target;
  Timer? _timer;

  /// Temporizador exacto para el aviso, cuando faltan menos de ~25 s.
  Timer? _fireTimer;
  bool _firing = false;

  /// Último aviso lanzado (para que la app lo muestre si está abierta).
  final ValueNotifier<String?> lastAlert = ValueNotifier(null);

  bool get active => _target != null;

  /// Busca el autobús seguido en una lista de llegadas: por número de bus
  /// si lo hay; si no, el de su línea con la hora más parecida.
  static Arrival? match(
      WatchTarget t, String stopId, List<Arrival> arrivals, DateTime fetchedAt) {
    if (stopId != t.stopId) return null;
    final same = arrivals.where((a) => a.line == t.line && !a.isFar).toList();
    if (t.busId.isNotEmpty) {
      final byId = same.where((a) => a.busId == t.busId).firstOrNull;
      if (byId != null) return byId;
    }
    Arrival? best;
    var bestDiff = 1 << 30;
    for (final a in same) {
      final eta = fetchedAt.add(Duration(seconds: a.seconds));
      final diff = eta.difference(t.eta).inSeconds.abs();
      if (diff < bestDiff) {
        best = a;
        bestDiff = diff;
      }
    }
    return bestDiff <= 300 ? best : null;
  }

  Future<void> start(WatchTarget t) async {
    await stop(silent: true);
    if (PrefsStore.instance.addWalk) t.walkSeconds = await _walkSecondsTo(t.stopPosition);
    _target = t;
    notifyListeners();
    await NotificationService.instance.startTracking(_title(t), _body(t));
    await _afterUpdate();
    _timer = Timer.periodic(_pollEvery, (_) => _poll());
  }

  /// Lo que se tarda andando desde donde está el usuario hasta la parada
  /// (en línea recta, con un margen por las calles). 0 si no se sabe.
  static Future<int> _walkSecondsTo(LatLng? stop) async {
    if (stop == null) return 0;
    try {
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        return 0;
      }
      Position? p;
      try {
        p = await Geolocator.getLastKnownPosition();
      } catch (_) {}
      p ??= await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 6)),
      ).timeout(const Duration(seconds: 7));
      final m = const Distance().as(LengthUnit.Meter, LatLng(p.latitude, p.longitude), stop);
      if (m > 3000) return 0; // muy lejos: no tiene sentido sumarlo
      return (m * 1.3 / 1.25).round() + 30; // 1,25 m/s y un poco de margen
    } catch (_) {
      return 0;
    }
  }

  Future<void> stop({bool silent = false}) async {
    _timer?.cancel();
    _timer = null;
    _fireTimer?.cancel();
    _fireTimer = null;
    final had = _target != null;
    _target = null;
    await NotificationService.instance.stopTracking();
    if (!silent) {
      await NotificationService.instance.cancelAlert();
      if (kIsWeb) await WebPush.instance.cancel();
    }
    if (had) notifyListeners();
  }

  /// Datos nuevos recibidos desde la pantalla de la parada (evita una
  /// consulta extra si la pantalla ya está actualizando).
  Future<void> feed(String stopId, StopArrivals d) async {
    final t = _target;
    if (t == null || t.stopId != stopId) return;
    final a = match(t, stopId, d.arrivals, d.fetchedAt);
    await _apply(a, d.fetchedAt);
  }

  Future<void> _poll() async {
    final t = _target;
    if (t == null) return;
    try {
      final d = t.isMetro
          ? await CrtmApi.instance.metroArrivals(t.metroStation!)
          : await EmtApi.instance.arrivals(t.stopId);
      if (_target != t) return;
      final a = match(t, t.stopId, d.arrivals, d.fetchedAt);
      await _apply(a, d.fetchedAt);
    } catch (_) {
      // Sin conexión: seguimos con la última hora conocida.
      await _afterUpdate();
    }
  }

  Future<void> _apply(Arrival? a, DateTime fetchedAt) async {
    final t = _target;
    if (t == null) return;
    if (a == null) {
      // El autobús ha dejado de aparecer (suele pasar cuando está muy cerca o
      // la EMT recalcula). Seguimos con la última hora conocida para que el
      // aviso salga igualmente; solo paramos si ya hace rato que pasó.
      if (DateTime.now().isAfter(t.eta.add(const Duration(minutes: 3)))) {
        await stop(silent: true);
        return;
      }
      await _afterUpdate();
      return;
    }
    t.eta = fetchedAt.add(Duration(seconds: a.seconds));
    await _afterUpdate();
  }

  Future<void> _afterUpdate() async {
    final t = _target;
    if (t == null) return;
    final left = t.eta.difference(DateTime.now()).inSeconds;
    final alertSeconds = alertFor(t);
    if (left <= alertSeconds) {
      if (!_firing) {
        _firing = true;
        try {
          await _fire(t, left);
        } finally {
          _firing = false;
        }
      }
      return;
    }
    // Si el momento del aviso cae antes de la próxima consulta, lo
    // programamos al segundo exacto.
    _fireTimer?.cancel();
    final untilAlert = left - alertSeconds;
    if (untilAlert < _pollEvery.inSeconds + 5) {
      _fireTimer = Timer(Duration(seconds: untilAlert), _afterUpdate);
    }
    await NotificationService.instance.updateTracking(_title(t), _body(t));
    await NotificationService.instance.scheduleAlert(
      t.eta.subtract(Duration(seconds: alertSeconds)),
      _hurryTitle(t),
      _hurryBody(t, alertSeconds),
    );
  }

  Future<void> _fire(WatchTarget t, int left) async {
    final title = _hurryTitle(t);
    final body = _hurryBody(t, left);
    await stop(silent: true);
    await NotificationService.instance.cancelAlert();
    await NotificationService.instance.showAlert(title, body);
    try {
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.alert);
    } catch (_) {}
    lastAlert.value = '$title\n$body';
  }

  String _title(WatchTarget t) {
    final left = t.eta.difference(DateTime.now()).inSeconds;
    // Redondeo hacia arriba: "3 min" coincide con el momento del aviso.
    final mins = left <= 0 ? 0 : (left / 60).ceil();
    return t.isMetro
        ? 'Metro línea ${t.line} · llega en $mins min'
        : 'Línea ${t.line} · llega en $mins min';
  }

  String _body(WatchTarget t) =>
      '${t.stopName} · dirección ${t.destination} · hacia las ${_clock(t.eta)}. '
      '${t.walkSeconds > 0 ? 'Le avisaremos con tiempo para llegar andando a la parada.' : 'Le avisaremos cuando queden ${PrefsStore.instance.alertText} para que salga.'}';

  /// Frases del aviso de llegada (varían para no repetir siempre la misma).
  static final _rand = Random();

  String _hurryTitle(WatchTarget t) {
    final v = t.isMetro ? 'El metro' : 'El autobús ${t.line}';
    final opts = [
      '$v está a punto de llegar',
      'Es hora de salir: $v se acerca',
      '$v llega en breve',
    ];
    return opts[_rand.nextInt(opts.length)];
  }

  String _hurryBody(WatchTarget t, int left) {
    if (t.walkSeconds > 0 && left > 60) {
      final walk = (t.walkSeconds / 60).ceil();
      final mins = (left / 60).ceil();
      return 'Salga ahora: tarda $walk min andando y el autobús llega a '
          '${t.stopName} en $mins min.';
    }
    if (left < 60) {
      return 'Está llegando a ${t.stopName} en este momento.';
    }
    final mins = (left / 60).ceil();
    final opts = [
      'Quedan $mins minutos para que llegue a ${t.stopName}.',
      'Llegará a ${t.stopName} dentro de $mins minutos.',
      'En $mins minutos pasa por ${t.stopName}. Le recomendamos salir ya.',
    ];
    return opts[_rand.nextInt(opts.length)];
  }

  static String _clock(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
