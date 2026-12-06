import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/web_api.dart';
import '../models.dart';
import '../services/credentials_store.dart';
import 'crtm_api.dart';
import 'demo_data.dart';

/// De dónde salen los datos.
enum DataSource {
  /// API del Consorcio de Transportes: tiempo real SIN cuenta.
  crtm,

  /// API de EMT MobilityLabs: tiempo real + posición GPS de los buses (necesita cuenta).
  emt,

  /// Datos simulados.
  demo,
}

class EmtException implements Exception {
  final String message;
  EmtException(this.message);
  @override
  String toString() => message;
}

/// Cliente de la API abierta de EMT Madrid (MobilityLabs).
/// Docs: https://apidocs.emtmadrid.es
class EmtApi {
  EmtApi._();
  static final EmtApi instance = EmtApi._();

  /// En la web se pasa por nuestro servidor, que guarda las claves de EMT
  /// (así no viajan dentro de la página).
  static String get _base => kIsWeb ? '$apiBase/emt' : 'https://openapi.emtmadrid.es';
  static const _timeout = Duration(seconds: 8);

  /// Un único cliente HTTP reutilizado: mantiene la conexión abierta
  /// (keep-alive) y cada consulta es más rápida.
  final http.Client _client = http.Client();

  /// Evita iniciar sesión dos veces a la vez.
  Future<void>? _loginInProgress;

  String? _token;
  DateTime? _tokenExpiry;

  /// Nombre de usuario que devuelve EMT al iniciar sesión (si lo da).
  String? lastUserName;

  /// Fuente usada en la última consulta (para mostrarlo en pantalla).
  DataSource lastSource = DataSource.crtm;
  bool get lastWasDemo => lastSource == DataSource.demo;

  static const demoPrefKey = 'demo_mode';

  /// Modo demo si lo has activado en Ajustes; si no, EMT si hay cuenta;
  /// y si no hay cuenta, el Consorcio (que no la necesita).
  Future<DataSource> _pickSource() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(demoPrefKey) ?? false) return DataSource.demo;
    if (kIsWeb) return DataSource.emt; // el servidor tiene las claves
    if (await CredentialsStore.load() != null) return DataSource.emt;
    return DataSource.crtm;
  }

  /// Tiempos de llegada en tiempo real a una parada.
  Future<StopArrivals> arrivals(String stopId) async {
    final source = await _pickSource();
    if (source == DataSource.demo) {
      lastSource = DataSource.demo;
      return DemoData.arrivals(stopId);
    }
    if (source == DataSource.emt) {
      try {
        final r = await _emtArrivals(stopId);
        lastSource = DataSource.emt;
        return r;
      } catch (_) {
        // Si falla la cuenta de EMT, seguimos con el Consorcio.
      }
    }
    final r = await CrtmApi.instance.arrivals(stopId);
    lastSource = DataSource.crtm;
    return r;
  }

  /// Recorrido completo de una línea (los dos sentidos) con el trazado
  /// exacto por las calles y todas sus paradas.
  /// GET /v1/transport/busemtmad/lines/{línea}/route/
  Future<List<LineItinerary>> lineRoute(String line) async {
    final j = await _request('GET', '/v1/transport/busemtmad/lines/$line/route/');
    var data = j['data'];
    if (data is List) data = data.isEmpty ? null : data.first;
    if (data is! Map) {
      throw EmtException('EMT no tiene el recorrido de la línea $line.');
    }
    final nameA = _titleCase((data['nameSectionA'] ?? '').toString());
    final nameB = _titleCase((data['nameSectionB'] ?? '').toString());
    final result = <LineItinerary>[];
    var dirNum = 1;
    for (final dir in ['toA', 'toB']) {
      final shape = <LatLng>[];
      final itin = data['itinerary'] is Map ? data['itinerary'][dir] : null;
      for (final f in (itin is Map ? itin['features'] as List? : null) ?? const []) {
        _collectLine(f is Map ? f['geometry'] : null, shape);
      }
      final stops = <BusStop>[];
      final st = data['stops'] is Map ? data['stops'][dir] : null;
      for (final f in (st is Map ? st['features'] as List? : null) ?? const []) {
        if (f is! Map) continue;
        final props = f['properties'] is Map ? f['properties'] as Map : const {};
        final id = (props['stopNum'] ?? props['stop'] ?? '').toString();
        if (id.isEmpty) continue;
        stops.add(BusStop(
          id: id,
          name: _titleCase((props['stopName'] ?? props['name'] ?? 'Parada $id').toString()),
          position: _latLngFromGeometry(f['geometry']),
        ));
      }
      if (stops.isEmpty && shape.isEmpty) continue;
      // "toA" va hacia la cabecera A; "toB", hacia la B.
      final to = dir == 'toA' ? nameA : nameB;
      final from = dir == 'toA' ? nameB : nameA;
      result.add(LineItinerary(
        line: line,
        direction: dirNum++,
        from: stops.isNotEmpty ? stops.first.name : from,
        to: stops.isNotEmpty ? stops.last.name : to,
        stops: stops,
        shape: shape,
      ));
    }
    if (result.isEmpty) {
      throw EmtException('EMT no tiene el recorrido de la línea $line.');
    }
    return result;
  }

  /// Añade a [out] los puntos de un LineString / MultiLineString GeoJSON.
  void _collectLine(dynamic geometry, List<LatLng> out) {
    if (geometry is! Map) return;
    void addPoint(dynamic c) {
      if (c is List && c.length >= 2 && c[0] is num && c[1] is num) {
        out.add(LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()));
      }
    }

    final coords = geometry['coordinates'];
    if (coords is! List) return;
    for (final c in coords) {
      if (c is List && c.isNotEmpty && c.first is List) {
        for (final p in c) {
          addPoint(p); // MultiLineString: lista de líneas
        }
      } else {
        addPoint(c); // LineString
      }
    }
  }

  /// Paradas en un radio (metros) alrededor de una posición.
  Future<List<BusStop>> stopsAround(LatLng pos, {int radius = 400}) async {
    final source = await _pickSource();
    if (source == DataSource.demo) {
      lastSource = DataSource.demo;
      return DemoData.stopsAround(pos);
    }
    if (source == DataSource.emt) {
      try {
        final r = await _emtStopsAround(pos, radius: radius);
        lastSource = DataSource.emt;
        return r;
      } catch (_) {}
    }
    final r = await CrtmApi.instance.stopsAround(pos, radius: radius);
    lastSource = DataSource.crtm;
    return r;
  }

  /// Olvida el token (por ejemplo, al cambiar las credenciales).
  void reset() {
    _token = null;
    _tokenExpiry = null;
  }

  /// Inicia sesión y guarda el accessToken.
  Future<void> login([Credentials? creds]) async {
    final c = creds ?? await CredentialsStore.load();
    if (c == null) {
      throw EmtException(
          'Falta configurar la cuenta de MobilityLabs en Ajustes.');
    }
    final res = await _client
        .get(Uri.parse('$_base/v1/mobilitylabs/user/login/'),
            headers: c.loginHeaders)
        .timeout(_timeout);
    final j = _decode(res);
    final code = j['code']?.toString();
    if (code != '00' && code != '01') {
      switch (code) {
        case '89':
          throw EmtException('Contraseña incorrecta.');
        case '92':
          throw EmtException('Ese usuario no existe en MobilityLabs.');
        case '98':
          throw EmtException('Has superado el límite diario de la API.');
        default:
          throw EmtException('No se pudo iniciar sesión (${j['description'] ?? code}).');
      }
    }
    final data = (j['data'] as List).first as Map<String, dynamic>;
    _token = data['accessToken'] as String;
    lastUserName = (data['username'] ?? data['userName'] ?? data['nameApp'])
        ?.toString();
    final secs = (data['tokenSecExpiration'] as num?)?.toInt() ?? 3600;
    // Renovamos un poco antes de que caduque.
    _tokenExpiry = DateTime.now().add(Duration(seconds: secs - 120));
  }

  Future<String> _validToken() async {
    if (kIsWeb) return ''; // el token lo pone el servidor
    if (_token == null ||
        _tokenExpiry == null ||
        DateTime.now().isAfter(_tokenExpiry!)) {
      // Si ya se está iniciando sesión, esperamos a esa misma petición.
      _loginInProgress ??= login().whenComplete(() => _loginInProgress = null);
      await _loginInProgress;
    }
    return _token!;
  }


  /// Hace una petición autenticada. Si el token ha caducado (código 80),
  /// vuelve a iniciar sesión una vez y repite.
  Future<Map<String, dynamic>> _request(String method, String path,
      {Map<String, dynamic>? body, bool retried = false}) async {
    final token = await _validToken();
    final uri = Uri.parse('$_base$path');
    final headers = {
      if (!kIsWeb) 'accessToken': token,
      'Content-Type': 'application/json',
    };
    final http.Response res = method == 'POST'
        ? await _client
            .post(uri, headers: headers, body: jsonEncode(body ?? {}))
            .timeout(_timeout)
        : await _client.get(uri, headers: headers).timeout(_timeout);

    final j = _decode(res);
    if (j['code']?.toString() == '80' && !retried) {
      reset();
      return _request(method, path, body: body, retried: true);
    }
    if (j['code']?.toString() == '98') {
      throw EmtException('Has superado el límite diario de la API.');
    }
    return j;
  }

  Map<String, dynamic> _decode(http.Response res) {
    if (res.statusCode >= 500) {
      throw EmtException('El servidor de EMT no responde (${res.statusCode}).');
    }
    try {
      return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      throw EmtException('Respuesta inesperada de EMT (${res.statusCode}).');
    }
  }

  Future<StopArrivals> _emtArrivals(String stopId) async {
    final j = await _request(
      'POST',
      '/v2/transport/busemtmad/stops/$stopId/arrives/',
      body: {
        'cultureInfo': 'ES',
        'Text_StopRequired_YN': 'Y',
        'Text_EstimationsRequired_YN': 'Y',
        'Text_IncidencesRequired_YN': 'N',
      },
    );

    final dataList = j['data'] as List?;
    if (dataList == null || dataList.isEmpty) {
      throw EmtException('No existe la parada $stopId o no tiene datos ahora.');
    }
    final data = dataList.first as Map<String, dynamic>;

    // Información de la parada
    BusStop stop = BusStop(id: stopId, name: 'Parada $stopId');
    final info = data['StopInfo'];
    if (info is List && info.isNotEmpty) {
      final s = info.first as Map<String, dynamic>;
      stop = BusStop(
        id: stopId,
        name: (s['stopName'] ?? 'Parada $stopId').toString().trim(),
        address: s['Direction']?.toString(),
        position: _latLngFromGeometry(s['geometry']),
        lines: (s['lines'] as List?)
                ?.map((l) => (l is Map ? (l['label'] ?? l['line']) : l).toString())
                .toList() ??
            [],
      );
    }

    final arrivals = <Arrival>[];
    for (final a in (data['Arrive'] as List? ?? [])) {
      final m = a as Map<String, dynamic>;
      final secs = (m['estimateArrive'] as num?)?.toInt();
      if (secs == null) continue;
      arrivals.add(Arrival(
        line: m['line'].toString(),
        destination: _titleCase((m['destination'] ?? '').toString()),
        seconds: secs,
        distanceMeters: (m['DistanceBus'] as num?)?.toInt(),
        busPosition: _latLngFromGeometry(m['geometry']),
        busId: (m['bus'] ?? '').toString(),
      ));
    }
    arrivals.sort((a, b) => a.seconds.compareTo(b.seconds));

    return StopArrivals(stop: stop, arrivals: arrivals, fetchedAt: DateTime.now());
  }

  Future<List<BusStop>> _emtStopsAround(LatLng pos, {int radius = 400}) async {
    final j = await _request(
      'GET',
      '/v2/transport/busemtmad/stops/arroundxy/${pos.longitude}/${pos.latitude}/$radius/',
    );
    final list = j['data'] as List? ?? [];
    final stops = list.map((e) {
      final m = e as Map<String, dynamic>;
      return BusStop(
        id: m['stopId'].toString(),
        name: (m['stopName'] ?? 'Parada ${m['stopId']}').toString().trim(),
        address: m['address']?.toString().trim(),
        position: _latLngFromGeometry(m['geometry']),
        meters: (m['metersToPoint'] as num?)?.toInt(),
        lines: (m['lines'] as List?)
                ?.map((l) => (l is Map ? (l['label'] ?? l['line']) : l).toString())
                .toSet()
                .toList() ??
            [],
      );
    }).toList();
    stops.sort((a, b) => (a.meters ?? 0).compareTo(b.meters ?? 0));
    return stops;
  }

  /// La API devuelve coordenadas como [longitud, latitud].
  LatLng? _latLngFromGeometry(dynamic geometry) {
    if (geometry is! Map) return null;
    final c = geometry['coordinates'];
    if (c is! List || c.length < 2) return null;
    final lon = (c[0] as num).toDouble();
    final lat = (c[1] as num).toDouble();
    if (lat == 0 && lon == 0) return null;
    return LatLng(lat, lon);
  }
}

/// "PLAZA CASTILLA" -> "Plaza Castilla"
String _titleCase(String s) => s
    .trim()
    .toLowerCase()
    .split(' ')
    .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
    .join(' ');
