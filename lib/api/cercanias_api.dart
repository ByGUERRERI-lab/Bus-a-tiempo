import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../config/web_api.dart';
import 'emt_api.dart' show EmtException;

/// Una estación de Cercanías Madrid.
class CercaniasStation {
  final String id; // código de Renfe (p. ej. 18000 = Atocha)
  final String name;
  final LatLng position;
  final List<String> lines;
  final int? meters; // distancia al punto buscado

  const CercaniasStation({
    required this.id,
    required this.name,
    required this.position,
    required this.lines,
    this.meters,
  });

  CercaniasStation withMeters(int m) =>
      CercaniasStation(id: id, name: name, position: position, lines: lines, meters: m);
}

/// Un tren que sale de una estación.
class CercaniasTrain {
  final String tripId;
  final String line;
  final String destination;
  final DateTime scheduled; // hora de salida según el horario

  /// Retraso en segundos según Renfe en directo (null = sin datos en directo).
  final int? delaySecs;
  final bool canceled;

  const CercaniasTrain({
    required this.tripId,
    required this.line,
    required this.destination,
    required this.scheduled,
    this.delaySecs,
    this.canceled = false,
  });

  /// Hora prevista de salida (horario + retraso).
  DateTime get expected => scheduled.add(Duration(seconds: delaySecs ?? 0));

  bool get live => delaySecs != null;

  /// Número de tren (lo que pone en los paneles de la estación).
  String get trainNumber => tripId.length > 5
      ? tripId.substring(5).replaceAll(RegExp(r'C\d+[ab]?$', caseSensitive: false), '')
      : tripId;
}

/// Salidas de una estación y cuándo se consultó el directo.
class CercaniasBoard {
  final List<CercaniasTrain> trains;
  final DateTime fetchedAt;
  final bool liveOk; // si se pudo consultar el directo de Renfe
  const CercaniasBoard(this.trains, this.fetchedAt, this.liveOk);
}

/// Cercanías Madrid: estaciones y horarios oficiales de Renfe (preparados
/// al publicar la web, ver servidor/cercanias.js) más los retrasos y
/// cancelaciones en directo de Renfe.
class CercaniasApi {
  CercaniasApi._();
  static final CercaniasApi instance = CercaniasApi._();

  /// Dirección pública de la web (la app del móvil lee de ahí los horarios).
  static const _site = 'https://bus-a-tiempo.busesatiempo.workers.dev';
  static String get _files => kIsWeb ? 'cercanias' : '$_site/cercanias';
  static const _renfeRt = 'https://gtfsrt.renfe.com/trip_updates.json';
  static const _timeout = Duration(seconds: 15);

  final http.Client _client = http.Client();

  List<CercaniasStation>? _stations;
  Map<String, String> _colors = {};
  final Map<String, _Day?> _days = {};
  Map<String, Object>? _rt; // tripId → retraso (int) o 'X' (cancelado)
  DateTime? _rtAt;

  Future<dynamic> _json(String url) async {
    final http.Response res;
    try {
      res = await _client.get(Uri.parse(url)).timeout(_timeout);
    } catch (_) {
      throw EmtException('No se pudo conectar. Compruebe la conexión a Internet.');
    }
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) {
      throw EmtException('Los horarios de Cercanías no responden (${res.statusCode}).');
    }
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  /// Todas las estaciones de Cercanías Madrid.
  Future<List<CercaniasStation>> stations() async {
    final cached = _stations;
    if (cached != null) return cached;
    final j = await _json('$_files/estaciones.json');
    if (j is! Map) throw EmtException('No hay datos de Cercanías.');
    _colors = {
      for (final e in (j['colores'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'
    };
    final list = <CercaniasStation>[
      for (final s in (j['estaciones'] as List? ?? const []))
        if (s is Map)
          CercaniasStation(
            id: '${s['id']}',
            name: '${s['n']}',
            position: LatLng((s['lat'] as num).toDouble(), (s['lon'] as num).toDouble()),
            lines: [for (final l in (s['l'] as List? ?? const [])) '$l'],
          ),
    ];
    _stations = list;
    return list;
  }

  /// Color oficial de una línea (hexadecimal, sin '#'), si se conoce.
  String? colorOf(String line) => _colors[line];

  static const _d = Distance();

  /// Estaciones a menos de [radius] metros, de la más cercana a la más lejana.
  Future<List<CercaniasStation>> around(LatLng p, {int radius = 1500}) async {
    final all = await stations();
    final out = <CercaniasStation>[];
    for (final s in all) {
      final m = _d(p, s.position).round();
      if (m <= radius) out.add(s.withMeters(m));
    }
    out.sort((a, b) => a.meters!.compareTo(b.meters!));
    return out;
  }

  static String _plain(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[áàä]'), 'a')
      .replaceAll(RegExp('[éèë]'), 'e')
      .replaceAll(RegExp('[íìï]'), 'i')
      .replaceAll(RegExp('[óòö]'), 'o')
      .replaceAll(RegExp('[úùü]'), 'u')
      .replaceAll('ñ', 'n');

  /// Busca estaciones por nombre (sin tener en cuenta tildes).
  Future<List<CercaniasStation>> search(String text) async {
    final q = _plain(text.trim());
    if (q.length < 2) return [];
    final all = await stations();
    final words = q.split(RegExp(r'\s+'));
    return all.where((s) {
      final n = _plain(s.name);
      return words.every(n.contains);
    }).take(8).toList();
  }

  static String _key(DateTime d) =>
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  Future<_Day?> _day(DateTime date) async {
    final k = _key(date);
    if (_days.containsKey(k)) return _days[k];
    final j = await _json('$_files/$k.json');
    final day = j is Map ? _Day.fromJson(DateTime(date.year, date.month, date.day), j) : null;
    _days[k] = day;
    return day;
  }

  /// Retrasos en directo de Renfe (se guardan 20 segundos).
  /// Clave de un tren sin la línea del final: Renfe a veces pone "C4" en
  /// el directo y "C4a" en el horario para el mismo tren.
  static String _trainKey(String tripId) =>
      tripId.replaceFirst(RegExp(r'C\d+[ab]?$', caseSensitive: false), '');

  Future<Map<String, Object>?> _live() async {
    final at = _rtAt;
    if (_rt != null && at != null && DateTime.now().difference(at).inSeconds < 20) return _rt;
    try {
      final out = <String, Object>{};
      if (kIsWeb) {
        final j = await _json('$apiBase/renfe/retrasos');
        for (final e in ((j as Map)['trenes'] as Map).entries) {
          out[_trainKey('${e.key}')] = e.value is num ? (e.value as num).toInt() : 'X';
        }
      } else {
        final j = await _json(_renfeRt);
        for (final e in ((j as Map)['entity'] as List? ?? const [])) {
          final tu = (e as Map)['tripUpdate'] as Map?;
          final trip = tu?['trip'] as Map?;
          final id = '${trip?['tripId'] ?? ''}';
          if (!id.startsWith('10')) continue; // solo Madrid
          out[_trainKey(id)] = trip?['scheduleRelationship'] == 'CANCELED'
              ? 'X'
              : int.tryParse('${tu?['delay'] ?? 0}') ?? 0;
        }
      }
      _rt = out;
      _rtAt = DateTime.now();
      return out;
    } catch (_) {
      return null;
    }
  }

  /// Próximas salidas de una estación (horario + directo), hasta [hours]
  /// horas desde ahora.
  Future<CercaniasBoard> departures(CercaniasStation st, {int hours = 2}) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final r = await Future.wait([
      _day(today),
      // Trenes de después de medianoche: siguen en el horario del día anterior
      if (now.hour < 4) _day(today.subtract(const Duration(days: 1))),
      _live(),
      stations(),
    ]);
    final days = r.whereType<_Day>().toList();
    if (days.isEmpty) {
      throw EmtException('No hay horarios de Cercanías para hoy. '
          'Hay que volver a publicar la web para actualizarlos.');
    }
    final live = r.whereType<Map<String, Object>>().firstOrNull;
    final names = {for (final s in _stations!) s.id: s.name};
    final until = now.add(Duration(hours: hours));
    final out = <CercaniasTrain>[];
    for (final day in days) {
      for (final (secs, idx) in day.departures[st.id] ?? const <(int, int)>[]) {
        final sch = day.date.add(Duration(seconds: secs));
        if (sch.isAfter(until)) break;
        final (trip, line, last) = day.trips[idx];
        final rt = live?[_trainKey(trip)];
        final t = CercaniasTrain(
          tripId: trip,
          line: line,
          destination: names[last] ?? last,
          scheduled: sch,
          // Renfe solo da en directo los trenes que ya están circulando;
          // los demás se muestran con la hora del horario.
          delaySecs: rt is int ? rt : null,
          canceled: rt == 'X',
        );
        // Ya ha salido (con un minuto de margen)
        if (t.expected.isBefore(now.subtract(const Duration(minutes: 1)))) continue;
        out.add(t);
      }
    }
    out.sort((a, b) => a.expected.compareTo(b.expected));
    return CercaniasBoard(out, now, live != null);
  }
}

/// Horario de un día: viajes y salidas de cada estación.
class _Day {
  final DateTime date;
  final List<(String, String, String)> trips; // (id, línea, estación final)
  final Map<String, List<(int, int)>> departures; // estación → (segundos, viaje)

  _Day(this.date, this.trips, this.departures);

  factory _Day.fromJson(DateTime date, Map j) {
    final trips = <(String, String, String)>[
      for (final t in (j['viajes'] as List? ?? const []))
        ('${(t as List)[0]}', '${t[1]}', '${t[2]}'),
    ];
    final deps = <String, List<(int, int)>>{};
    for (final e in (j['salidas'] as Map? ?? const {}).entries) {
      deps['${e.key}'] = [
        for (final x in (e.value as List)) ((x as List)[0] as int, x[1] as int),
      ];
    }
    return _Day(date, trips, deps);
  }
}
