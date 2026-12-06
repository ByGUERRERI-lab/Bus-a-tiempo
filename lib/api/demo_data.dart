import 'dart:math';

import 'package:latlong2/latlong.dart';

import '../models.dart';

/// Datos simulados para usar la app sin cuenta de MobilityLabs.
/// Los buses "se mueven" de verdad: la cuenta atrás depende de la hora actual.
class DemoData {
  static const _nombres = [
    'Gran Vía - Callao',
    'Alcalá - Sevilla',
    'Atocha - Cuesta Moyano',
    'Princesa - Ventura Rodríguez',
    'Castellana - Colón',
    'Goya - Conde de Peñalver',
    'Bravo Murillo - Cuatro Caminos',
    'Arturo Soria - Avda. América',
  ];
  static const _lineas = ['3', '27', '51', '146', '5', '150', 'N16', '21'];
  static const _destinos = {
    '3': 'Puerta de Toledo',
    '27': 'Plaza de Castilla',
    '51': 'Puerta del Sol',
    '146': 'Callao',
    '5': 'Chamartín',
    '150': 'Virgen del Cortijo',
    'N16': 'Moncloa',
    '21': 'Pavones',
  };

  static final Map<String, BusStop> _stops = {};

  static List<BusStop> stopsAround(LatLng pos) {
    final rnd = Random(pos.latitude.toStringAsFixed(3).hashCode);
    final result = <BusStop>[];
    for (var i = 0; i < 6; i++) {
      final angle = rnd.nextDouble() * 2 * pi;
      final meters = 60 + rnd.nextInt(420);
      final p = _offset(pos, meters.toDouble(), angle);
      final id = (1000 + rnd.nextInt(5000)).toString();
      final lines = (_lineas.toList()..shuffle(rnd)).take(2 + rnd.nextInt(3)).toList();
      final stop = BusStop(
        id: id,
        name: _nombres[(i + rnd.nextInt(_nombres.length)) % _nombres.length],
        position: p,
        lines: lines,
        meters: meters,
      );
      _stops[id] = stop;
      result.add(stop);
    }
    result.sort((a, b) => a.meters!.compareTo(b.meters!));
    return result;
  }

  static StopArrivals arrivals(String stopId) {
    final seed = stopId.hashCode;
    final rnd = Random(seed);
    final stop = _stops[stopId] ??
        BusStop(
          id: stopId,
          name: _nombres[seed.abs() % _nombres.length],
          position: _offset(const LatLng(40.4169, -3.7035),
              300.0 + seed.abs() % 1500, (seed % 360) * pi / 180),
          lines: (_lineas.toList()..shuffle(rnd)).take(3).toList(),
        );
    _stops[stopId] = stop;

    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final arrivals = <Arrival>[];
    for (final line in stop.lines) {
      final period = (6 + rnd.nextInt(9)) * 60; // un bus cada 6-14 min
      final offset = rnd.nextInt(period);
      final angle = rnd.nextDouble() * 2 * pi; // dirección de la que viene
      for (var k = 0; k < 2; k++) {
        final secs = period - ((nowSec + offset) % period) + k * period;
        final dist = (secs * 6.5).round(); // ~23 km/h
        arrivals.add(Arrival(
          line: line,
          destination: _destinos[line] ?? 'Centro',
          seconds: secs,
          distanceMeters: dist,
          busPosition:
              stop.position == null ? null : _offset(stop.position!, dist.toDouble(), angle),
          busId: (8000 + rnd.nextInt(1999)).toString(),
        ));
      }
    }
    arrivals.sort((a, b) => a.seconds.compareTo(b.seconds));
    return StopArrivals(stop: stop, arrivals: arrivals, fetchedAt: DateTime.now());
  }

  static LatLng _offset(LatLng from, double meters, double angle) {
    const earth = 6371000.0;
    final dLat = meters * cos(angle) / earth;
    final dLon = meters * sin(angle) / (earth * cos(from.latitude * pi / 180));
    return LatLng(from.latitude + dLat * 180 / pi, from.longitude + dLon * 180 / pi);
  }
}
