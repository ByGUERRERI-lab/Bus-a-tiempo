import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../config/web_api.dart';
import '../models.dart';
import 'emt_api.dart' show EmtException;

/// Recorrido (itinerario) de una línea en un sentido.
class _Itinerary {
  final String code;
  final int direction;
  final List<String> stopCodes; // en orden
  final List<LatLng?> points; // coordenadas de cada parada

  _Itinerary(this.code, this.direction, this.stopCodes, this.points);
}

/// Un autobús que llega, con los datos internos que necesitamos
/// para situarlo en el mapa.
class _RawTime {
  final Arrival arrival;
  final String codLine;
  final int direction;
  _RawTime(this.arrival, this.codLine, this.direction);
}

/// API pública del Consorcio Regional de Transportes de Madrid (CRTM).
/// NO necesita cuenta ni clave. Los autobuses de EMT son el "modo 6"
/// (la parada 72 de EMT es "6_72" para el CRTM).
class CrtmApi {
  CrtmApi._();
  static final CrtmApi instance = CrtmApi._();

  /// En la web el Consorcio no deja llamarle directamente: pasamos por
  /// nuestro servidor.
  static String get _base => kIsWeb ? '$apiBase/crtm' : 'https://crtm.es/widgets/api';
  static const _timeout = Duration(seconds: 15);
  static const _emtMode = '6';

  /// Velocidad media de un bus urbano en Madrid (con paradas y semáforos).
  static const busSpeedMs = 3.8; // ≈ 14 km/h

  /// Cliente HTTP reutilizado (conexión keep-alive, consultas más rápidas).
  final http.Client _client = http.Client();

  final Map<String, LatLng?> _positionCache = {};
  final Map<String, List<_Itinerary>> _itineraryCache = {};

  // ───────────────────────── utilidades ─────────────────────────

  Future<Map<String, dynamic>> _get(String endpoint, Map<String, String> params,
      {Duration timeout = _timeout}) async {
    final uri = Uri.parse('$_base/$endpoint').replace(queryParameters: params);
    final http.Response res;
    try {
      res = await _client.get(uri).timeout(timeout);
    } catch (_) {
      throw EmtException(
          'No se pudo conectar con el Consorcio de Transportes. Compruebe la conexión a Internet.');
    }
    if (res.statusCode != 200) {
      throw EmtException('El Consorcio de Transportes no responde (${res.statusCode}).');
    }
    try {
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      return body is Map<String, dynamic> ? body : <String, dynamic>{};
    } catch (_) {
      throw EmtException('Respuesta inesperada del Consorcio de Transportes.');
    }
  }

  /// La API viene de XML: si hay un solo elemento lo devuelve como objeto,
  /// si hay varios como lista. Esto lo convierte siempre en lista.
  static List<Map<String, dynamic>> _asList(dynamic v) {
    if (v == null) return [];
    if (v is List) return v.whereType<Map<String, dynamic>>().toList();
    if (v is Map<String, dynamic>) return [v];
    return [];
  }

  static LatLng? _coords(dynamic c) {
    if (c is! Map) return null;
    final lat = double.tryParse(c['latitude']?.toString() ?? '');
    final lon = double.tryParse(c['longitude']?.toString() ?? '');
    if (lat == null || lon == null || (lat == 0 && lon == 0)) return null;
    return LatLng(lat, lon);
  }

  static List<String> _lineNames(dynamic lines) {
    if (lines is! Map) return [];
    return _asList(lines['Line'])
        .map((l) => (l['shortDescription'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
  }

  /// "PLAZA CASTILLA" -> "Plaza Castilla"
  static String _nice(String s) => s
      .toLowerCase()
      .split(' ')
      .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');

  // ───────────────────────── llegadas ─────────────────────────

  /// Tiempos de llegada en tiempo real a una parada de EMT,
  /// con la posición de cada bus en el mapa.
  Future<StopArrivals> arrivals(String stopId) async {
    final cod = '${_emtMode}_$stopId';
    final positionFuture = _stopPosition(cod);

    final j = await _get('GetStopsTimes.php', {
      'codStop': cod,
      'type': '1',
      'orderBy': '2',
      'stopTimesByIti': '3',
    });

    final st = j['stopTimes'];
    if (st is! Map) {
      throw EmtException('No existe la parada $stopId o no tiene datos ahora.');
    }

    final now = DateTime.now();
    final raws = <_RawTime>[];
    final times = st['times'] is Map ? st['times']['Time'] : null;
    for (final t in _asList(times)) {
      final when = DateTime.tryParse(t['time']?.toString() ?? '');
      if (when == null) continue;
      final secs = when.difference(now).inSeconds;
      if (secs < -30) continue; // ya ha pasado
      final line = t['line'] is Map ? t['line'] as Map : const {};
      raws.add(_RawTime(
        Arrival(
          line: (line['shortDescription'] ?? '?').toString(),
          destination: _nice((t['destination'] ?? '').toString()),
          seconds: secs < 0 ? 0 : secs,
          busId: (t['codVehicle'] ?? '').toString(),
        ),
        (line['codLine'] ?? '').toString(),
        int.tryParse(t['direction']?.toString() ?? '') ?? 0,
      ));
    }
    raws.sort((a, b) => a.arrival.seconds.compareTo(b.arrival.seconds));

    final stopMap = st['stop'] is Map ? st['stop'] as Map : const {};
    final lines = _asList(st['linesStatus'] is Map ? st['linesStatus']['LineStatus'] : null)
        .map((ls) => (ls['line'] is Map ? ls['line']['shortDescription'] : null)?.toString() ?? '')
        .where((s) => s.isNotEmpty)
        .toList();

    final stop = BusStop(
      id: stopId,
      name: (stopMap['name'] ?? 'Parada $stopId').toString().trim(),
      position: await positionFuture,
      lines: lines,
    );

    // Situamos los buses en el mapa (si algo falla, la lista sigue funcionando).
    final routes = <String, List<LatLng>>{};
    List<Arrival> arrivals;
    try {
      arrivals = await _placeBuses(cod, raws, routes)
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      arrivals = raws.map((r) => r.arrival).toList();
    }

    return StopArrivals(
      stop: stop,
      arrivals: arrivals,
      fetchedAt: now,
      routes: routes,
    );
  }

  Future<LatLng?> _stopPosition(String cod) async {
    if (_positionCache.containsKey(cod)) return _positionCache[cod];
    try {
      final j = await _get('GetStopsInformation.php', {'codStop': cod});
      final stops = j['stops'];
      final info = stops is Map ? (stops['StopInformation'] ?? stops['Stop']) : null;
      final first = _asList(info).firstOrNull;
      final p = first == null ? null : _coords(first['coordinates']);
      _positionCache[cod] = p;
      return p;
    } catch (_) {
      return null;
    }
  }

  // ─────────────────── buses en el mapa (sin cuenta) ───────────────────

  /// Para cada línea:
  ///  1. Descarga su recorrido (paradas en orden, se guarda en caché).
  ///  2. Intenta pedir la posición GPS de sus buses al Consorcio.
  ///  3. Si no hay GPS, calcula dónde está cada bus sobre el recorrido
  ///     a partir del tiempo que le falta para llegar.
  Future<List<Arrival>> _placeBuses(
      String stopCod, List<_RawTime> raws, Map<String, List<LatLng>> routesOut) async {
    final byLine = <String, List<_RawTime>>{};
    for (final r in raws) {
      if (r.codLine.isEmpty) continue;
      byLine.putIfAbsent(r.codLine, () => []).add(r);
    }

    final placed = <_RawTime, Arrival>{};
    await Future.wait(byLine.entries.map((entry) async {
      final codLine = entry.key;
      final its = await _itineraries(codLine);
      if (its.isEmpty) return;

      for (final r in entry.value) {
        final it = _pickItinerary(its, stopCod, r.direction);
        if (it == null) continue;
        final idx = it.stopCodes.indexOf(stopCod);
        final path = it.points.sublist(0, idx + 1).whereType<LatLng>().toList();
        if (path.length < 2) continue;

        routesOut.putIfAbsent(r.arrival.line, () => path);
        if (r.arrival.seconds > 25 * 60) continue; // demasiado lejos

        final meters = r.arrival.seconds * busSpeedMs;
        placed[r] = r.arrival.copyWith(
          busPosition: walkBack(path, meters),
          positionIsEstimated: true,
          distanceMeters: r.arrival.distanceMeters ?? meters.round(),
        );
      }

      // GPS real, si el Consorcio lo da para esta línea.
      final first = entry.value.first;
      final it = _pickItinerary(its, stopCod, first.direction);
      if (it == null) return;
      final gps = await _lineGps(codLine, it, stopCod);
      if (gps.isEmpty) return;
      final free = [...gps];
      for (final r in entry.value) {
        final est = placed[r]?.busPosition;
        if (est == null || free.isEmpty) continue;
        // Emparejamos cada bus con el punto GPS más cercano a su posición calculada.
        free.sort((a, b) => const Distance()(a, est).compareTo(const Distance()(b, est)));
        if (const Distance()(free.first, est) < 2500) {
          placed[r] = placed[r]!.copyWith(
              busPosition: free.removeAt(0), positionIsEstimated: false);
        }
      }
    }));

    return raws.map((r) => placed[r] ?? r.arrival).toList();
  }

  _Itinerary? _pickItinerary(List<_Itinerary> its, String stopCod, int direction) {
    final withStop = its.where((i) => i.stopCodes.contains(stopCod)).toList();
    if (withStop.isEmpty) return null;
    return withStop.firstWhere((i) => i.direction == direction,
        orElse: () => withStop.first);
  }

  /// Punto que está a [meters] metros ANTES del final del recorrido.
  static LatLng walkBack(List<LatLng> path, double meters) {
    const d = Distance();
    var left = meters;
    for (var i = path.length - 1; i > 0; i--) {
      final a = path[i], b = path[i - 1];
      final seg = d(a, b);
      if (seg >= left && seg > 0) {
        final f = left / seg;
        return LatLng(a.latitude + (b.latitude - a.latitude) * f,
            a.longitude + (b.longitude - a.longitude) * f);
      }
      left -= seg;
    }
    return path.first; // aún está en la cabecera
  }

  Future<List<_Itinerary>> _itineraries(String codLine) async {
    final cached = _itineraryCache[codLine];
    if (cached != null) return cached;
    try {
      final j = await _get('GetLinesInformation.php',
          {'activeItinerary': '1', 'codLine': codLine});
      final lines = j['lines'] is Map ? j['lines']['LineInformation'] : null;
      final info = _asList(lines).firstOrNull;
      final result = <_Itinerary>[];
      final itMap = info?['itinerary'];
      for (final it in _asList(itMap is Map ? itMap['Itinerary'] : null)) {
        final stops = it['stops'] is Map ? it['stops']['StopInformation'] : null;
        final codes = <String>[];
        final pts = <LatLng?>[];
        for (final s in _asList(stops)) {
          final c = (s['codStop'] ?? '').toString();
          final p = _coords(s['coordinates']);
          codes.add(c);
          pts.add(p);
          if (p != null) _positionCache[c] ??= p;
        }
        result.add(_Itinerary(
          (it['codItinerary'] ?? '').toString(),
          int.tryParse(it['direction']?.toString() ?? '') ?? 0,
          codes,
          pts,
        ));
      }
      _itineraryCache[codLine] = result;
      return result;
    } catch (_) {
      return [];
    }
  }

  /// Posiciones GPS de los buses de una línea (si el Consorcio las da).
  Future<List<LatLng>> _lineGps(String codLine, _Itinerary it, String stopCod) async {
    try {
      final j = await _get(
        'GetLineLocation.php',
        {
          'mode': _emtMode,
          'codItinerary': it.code,
          'codLine': codLine,
          'codStop': stopCod,
          'direction': it.direction.toString(),
        },
        timeout: const Duration(seconds: 6),
      );
      final out = <LatLng>[];
      _collectVehicles(j, '', out);
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Busca en la respuesta cualquier objeto con coordenadas que sea un
  /// vehículo (y no una parada).
  static void _collectVehicles(dynamic node, String parentKey, List<LatLng> out) {
    final pk = parentKey.toLowerCase();
    if (pk.contains('stop')) return; // las paradas no son buses
    if (node is List) {
      for (final e in node) {
        _collectVehicles(e, parentKey, out);
      }
    } else if (node is Map) {
      final keys = node.keys.map((k) => k.toString().toLowerCase()).toList();
      final looksVehicle = pk.contains('vehic') ||
          pk.contains('location') ||
          keys.any((k) => k.contains('vehic') || k.contains('bus'));
      if (looksVehicle) {
        final p = _coords(node['coordinates']) ?? _coords(node);
        if (p != null) {
          out.add(p);
          return;
        }
      }
      node.forEach((k, v) => _collectVehicles(v, k.toString(), out));
    }
  }

  // ───────────────────────── recorrido de una línea ─────────────────────────

  /// "27" -> "6__27___"   ·   "N16" -> "6_N_16___"
  static String codLineFor(String line) {
    final up = line.toUpperCase();
    if (up.startsWith('N') && up.length > 1 && int.tryParse(up.substring(1)) != null) {
      return '${_emtMode}_N_${up.substring(1)}___';
    }
    return '${_emtMode}__${up}___';
  }

  /// Recorrido completo de una línea (ida y vuelta) con los nombres de las paradas.
  final Map<String, List<LineItinerary>> _lineRouteCache = {};

  Future<List<LineItinerary>> lineRoute(String line) async {
    final cached = _lineRouteCache[line];
    if (cached != null) return cached;
    final r = await _loadLineRoute(line);
    _lineRouteCache[line] = r;
    return r;
  }

  Future<List<LineItinerary>> _loadLineRoute(String line) async {
    final j = await _get('GetLinesInformation.php',
        {'activeItinerary': '1', 'codLine': codLineFor(line)});
    final lines = j['lines'] is Map ? j['lines']['LineInformation'] : null;
    final info = _asList(lines).firstOrNull;
    if (info == null) {
      throw EmtException('No se ha encontrado el recorrido de la línea $line.');
    }
    final result = <LineItinerary>[];
    final itMap = info['itinerary'];
    for (final it in _asList(itMap is Map ? itMap['Itinerary'] : null)) {
      final stopsRaw = it['stops'] is Map ? it['stops']['StopInformation'] : null;
      final stops = <BusStop>[];
      for (final s in _asList(stopsRaw)) {
        final cod = (s['codStop'] ?? '').toString();
        if (!cod.startsWith('${_emtMode}_')) continue;
        final id = (s['shortCodStop']?.toString().isNotEmpty ?? false)
            ? s['shortCodStop'].toString()
            : cod.replaceFirst('${_emtMode}_', '');
        stops.add(BusStop(
          id: id,
          name: _nice((s['name'] ?? 'Parada $id').toString().trim()),
          position: _coords(s['coordinates']),
        ));
      }
      if (stops.isEmpty) continue;
      result.add(LineItinerary(
        line: line,
        direction: int.tryParse(it['direction']?.toString() ?? '') ?? result.length + 1,
        from: stops.first.name,
        to: stops.last.name,
        stops: stops,
      ));
    }
    if (result.isEmpty) {
      throw EmtException('No se ha encontrado el recorrido de la línea $line.');
    }
    return result;
  }

  // ───────────────────────── metro ─────────────────────────

  static const _metroMode = '4';

  static String _norm(String s) => s
      .toUpperCase()
      .replaceAll(RegExp('[ÁÀ]'), 'A')
      .replaceAll(RegExp('[ÉÈ]'), 'E')
      .replaceAll(RegExp('[ÍÌ]'), 'I')
      .replaceAll(RegExp('[ÓÒ]'), 'O')
      .replaceAll(RegExp('[ÚÙÜ]'), 'U')
      .trim();

  /// Agrupa los andenes (un código por línea) en estaciones.
  List<MetroStation> _groupStations(List<Map<String, dynamic>> raw, {LatLng? from}) {
    const distance = Distance();
    final byName = <String, List<Map<String, dynamic>>>{};
    for (final s in raw) {
      final cod = (s['codStop'] ?? '').toString();
      if (!cod.startsWith('${_metroMode}_')) continue;
      byName.putIfAbsent(_norm((s['name'] ?? '').toString()), () => []).add(s);
    }
    final out = <MetroStation>[];
    byName.forEach((_, group) {
      final first = group.first;
      final pos = group.map((g) => _coords(g['coordinates'])).whereType<LatLng>().firstOrNull;
      final lines = <String>{};
      for (final g in group) {
        final ls = g['lines'] is Map
            ? _asList(g['lines']['Line']).map((l) => (l['codLine'] ?? '').toString())
            : (g['codLines'] is Map
                ? (g['codLines']['Line'] is List
                    ? (g['codLines']['Line'] as List).map((e) => e.toString())
                    : [g['codLines']['Line'].toString()])
                : const <String>[]);
        for (final c in ls) {
          if (!c.startsWith('${_metroMode}__')) continue; // solo líneas de metro
          lines.add(c.replaceAll('${_metroMode}__', '').replaceAll('_', ''));
        }
      }
      out.add(MetroStation(
        name: _nice((first['name'] ?? '').toString()),
        codes: [for (final g in group) (g['codStop']).toString()],
        position: pos,
        lines: (lines.toList()..sort(_lineOrder)),
        meters: (from != null && pos != null) ? distance.as(LengthUnit.Meter, from, pos).round() : null,
      ));
    });
    out.sort((a, b) => (a.meters ?? 0).compareTo(b.meters ?? 0));
    return out;
  }

  static int _lineOrder(String a, String b) {
    final na = int.tryParse(a), nb = int.tryParse(b);
    if (na != null && nb != null) return na.compareTo(nb);
    if (na != null) return -1;
    if (nb != null) return 1;
    return a.compareTo(b);
  }

  /// Estaciones de metro cerca de un punto.
  Future<List<MetroStation>> metroStationsAround(LatLng pos, {int radius = 800}) async {
    final j = await _get('GetNearestStopsByLocation.php', {
      'latitude': pos.latitude.toString(),
      'longitude': pos.longitude.toString(),
      'mode': _metroMode,
      'method': '2',
      'precision': radius.toString(),
    });
    final stops = j['stops'] is Map ? j['stops']['Stop'] : null;
    return _groupStations(_asList(stops), from: pos);
  }

  /// Busca estaciones de metro por nombre.
  Future<List<MetroStation>> searchMetro(String text) async {
    final j = await _get('GetStops.php', {'customSearch': text});
    final stops = j['stops'] is Map ? j['stops']['Stop'] : null;
    return _groupStations(_asList(stops));
  }

  /// Próximos trenes de una estación (todas sus líneas), en directo.
  Future<StopArrivals> metroArrivals(MetroStation st) async {
    final now = DateTime.now();
    final arrivals = <Arrival>[];
    await Future.wait(st.codes.map((cod) async {
      try {
        final j = await _get('GetStopsTimes.php', {
          'codStop': cod,
          'type': '1',
          'orderBy': '2',
          'stopTimesByIti': '3',
        });
        final stt = j['stopTimes'];
        final times = stt is Map && stt['times'] is Map ? stt['times']['Time'] : null;
        for (final t in _asList(times)) {
          final when = DateTime.tryParse(t['time']?.toString() ?? '');
          if (when == null) continue;
          final secs = when.difference(now).inSeconds;
          if (secs < -20) continue;
          final line = t['line'] is Map ? t['line'] as Map : const {};
          arrivals.add(Arrival(
            line: (line['shortDescription'] ?? '?').toString(),
            destination: _nice((t['destination'] ?? '').toString()),
            seconds: secs < 0 ? 0 : secs,
            busId: '',
            direction: int.tryParse(t['direction']?.toString() ?? ''),
          ));
        }
      } catch (_) {}
    }));
    arrivals.sort((a, b) => a.seconds.compareTo(b.seconds));
    return StopArrivals(
      stop: BusStop(id: st.key, name: st.name, position: st.position, lines: st.lines),
      arrivals: arrivals,
      fetchedAt: now,
    );
  }

  final Map<String, List<LineItinerary>> _metroRouteCache = {};

  /// Recorrido de una línea de metro: estaciones en orden (con su código
  /// de andén; sin coordenadas).
  Future<List<LineItinerary>> metroLineRoute(String line) async {
    final cached = _metroRouteCache[line];
    if (cached != null) return cached;
    final cod = '${_metroMode}__${line.toUpperCase()}___';
    final j = await _get('GetLinesInformation.php', {'activeItinerary': '1', 'codLine': cod});
    final lines = j['lines'] is Map ? j['lines']['LineInformation'] : null;
    final info = _asList(lines).firstOrNull;
    final result = <LineItinerary>[];
    final itMap = info?['itinerary'];
    for (final it in _asList(itMap is Map ? itMap['Itinerary'] : null)) {
      final stopsRaw = it['stops'] is Map ? it['stops']['StopInformation'] : null;
      final stops = <BusStop>[
        for (final s in _asList(stopsRaw))
          if ((s['codStop'] ?? '').toString().startsWith('${_metroMode}_'))
            BusStop(
              id: s['codStop'].toString(),
              name: _nice((s['name'] ?? '').toString().trim()),
              position: _coords(s['coordinates']),
            ),
      ];
      if (stops.length < 2) continue;
      result.add(LineItinerary(
        line: line,
        direction: int.tryParse(it['direction']?.toString() ?? '') ?? result.length + 1,
        from: stops.first.name,
        to: stops.last.name,
        stops: stops,
      ));
    }
    _metroRouteCache[line] = result;
    return result;
  }

  /// Nombre normalizado (para comparar estaciones entre líneas).
  static String stationKey(String name) => _norm(name);

  // ───────────────────────── paradas ─────────────────────────

  /// Paradas de EMT cerca de una posición.
  Future<List<BusStop>> stopsAround(LatLng pos, {int radius = 500}) async {
    final j = await _get('GetNearestStopsByLocation.php', {
      'latitude': pos.latitude.toString(),
      'longitude': pos.longitude.toString(),
      'mode': '',
      'method': '2',
      'precision': radius.toString(),
    });
    final stops = j['stops'] is Map ? j['stops']['Stop'] : null;
    const distance = Distance();
    final result = <BusStop>[];
    for (final s in _asList(stops)) {
      if (s['codMode']?.toString() != _emtMode) continue; // solo buses EMT
      final p = _coords(s['coordinates']);
      final id = (s['shortCodStop'] ??
              s['codStop'].toString().replaceFirst('${_emtMode}_', ''))
          .toString();
      if (p != null) _positionCache['${_emtMode}_$id'] = p;
      result.add(BusStop(
        id: id,
        name: _nice((s['name'] ?? 'Parada $id').toString().trim()),
        address: s['address']?.toString().trim(),
        position: p,
        lines: _lineNames(s['lines']),
        meters: p == null ? null : distance.as(LengthUnit.Meter, pos, p).round(),
      ));
    }
    result.sort((a, b) => (a.meters ?? 0).compareTo(b.meters ?? 0));
    return result;
  }

  /// Busca paradas de EMT por nombre de calle o sitio (p. ej. "Atocha").
  Future<List<BusStop>> searchStops(String text) async {
    final j = await _get('GetStops.php', {'customSearch': text});
    final stops = j['stops'] is Map ? j['stops']['Stop'] : null;
    final result = <BusStop>[];
    for (final s in _asList(stops)) {
      if (s['codMode']?.toString() != _emtMode) continue;
      final id = (s['shortCodStop'] ??
              s['codStop'].toString().replaceFirst('${_emtMode}_', ''))
          .toString();
      final p = _coords(s['coordinates']);
      if (p != null) _positionCache['${_emtMode}_$id'] = p;
      // codLines viene como ["6__27___", "6_N_22___"] -> ["27", "N22"]
      final codLines = s['codLines'] is Map ? s['codLines']['Line'] : null;
      final lines = (codLines is List ? codLines : [if (codLines != null) codLines])
          .map((c) {
            final parts = c.toString().split('_');
            return parts.length > 2 ? '${parts[1]}${parts[2]}' : c.toString();
          })
          .where((l) => l.isNotEmpty)
          .toSet()
          .toList();
      result.add(BusStop(
        id: id,
        name: _nice((s['name'] ?? 'Parada $id').toString().trim()),
        address: s['address']?.toString().trim(),
        position: p,
        lines: lines.isNotEmpty ? lines : _lineNames(s['lines']),
      ));
    }
    return result;
  }
}
