import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

/// Un lugar encontrado al buscar una dirección.
class Place {
  final String name;
  final String detail;
  final LatLng position;
  const Place(this.name, this.detail, this.position);
}

/// Buscador de lugares y direcciones de toda la Comunidad de Madrid.
///
///  1. Lugares conocidos (con tolerancia a faltas: "parque waner").
///  2. Photon (OpenStreetMap): muy bueno para sitios y negocios.
///  3. Nominatim (OpenStreetMap): muy bueno para calles con número.
/// Todos gratuitos y sin clave.
class GeocodeApi {
  static final _client = http.Client();

  /// Comunidad de Madrid entera (lon/lat).
  static const _minLon = -4.60, _minLat = 39.85, _maxLon = -3.05, _maxLat = 41.17;

  static Future<List<Place>> search(String text) async {
    final q = text.trim();
    if (q.length < 3) return [];

    final popular = _popularMatches(q);
    final results = await Future.wait([
      _photon(q).catchError((_) => <Place>[]),
      _nominatim(q).catchError((_) => <Place>[]),
    ]);
    final photon = results[0], nominatim = results[1];
    // Con número ("Alcalá 200") mandan las direcciones; si no, los sitios.
    final hasNumber = RegExp(r'\d').hasMatch(q);
    final ordered = [
      ...popular,
      ...(hasNumber ? [...nominatim, ...photon] : [...photon, ...nominatim]),
    ];

    // Quitamos repetidos (mismo sitio a menos de 150 m con nombre parecido).
    final out = <Place>[];
    for (final p in ordered) {
      final dup = out.any((o) =>
          const Distance().as(LengthUnit.Meter, o.position, p.position) < 150 &&
          (_norm(o.name).contains(_norm(p.name)) || _norm(p.name).contains(_norm(o.name))));
      if (!dup) out.add(p);
      if (out.length >= 10) break;
    }
    return out;
  }

  // ───────────── Photon ─────────────

  static const _skip = {'bus_stop', 'platform', 'stop_position', 'stop', 'service'};

  static Future<List<Place>> _photon(String q) async {
    final url = Uri.https('photon.komoot.io', '/api/', {
      'q': q,
      'limit': '8',
      'lat': '40.4168',
      'lon': '-3.7038',
      'bbox': '$_minLon,$_minLat,$_maxLon,$_maxLat',
    });
    final res = await _client.get(url).timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return [];
    final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final out = <Place>[];
    for (final f in (j['features'] as List? ?? const [])) {
      if (f is! Map) continue;
      final p = (f['properties'] as Map?) ?? const {};
      final c = ((f['geometry'] as Map?)?['coordinates'] as List?) ?? const [];
      if (c.length < 2) continue;
      if (_skip.contains(p['osm_value'])) continue;
      final street = [p['street'], p['housenumber']].where((e) => e != null).join(' ');
      final name = (p['name'] ?? (street.isNotEmpty ? street : null))?.toString();
      if (name == null || name.isEmpty) continue;
      final detail = <String>{
        if (p['name'] != null && street.isNotEmpty) street,
        if (p['district'] != null) p['district'].toString(),
        if (p['city'] != null) p['city'].toString() else if (p['county'] != null) p['county'].toString(),
      }.join(', ');
      out.add(Place(name, detail,
          LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble())));
    }
    return out;
  }

  // ───────────── Nominatim ─────────────

  static Future<List<Place>> _nominatim(String q) async {
    final url = Uri.https('nominatim.openstreetmap.org', '/search', {
      'format': 'jsonv2',
      'q': q,
      'countrycodes': 'es',
      'viewbox': '$_minLon,$_maxLat,$_maxLon,$_minLat',
      'bounded': '1',
      'limit': '6',
      'accept-language': 'es',
      'addressdetails': '0',
    });
    final res = await _client
        .get(url, headers: {'User-Agent': 'BusATiempo/1.0 (proyecto educativo)'})
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return [];
    final list = jsonDecode(utf8.decode(res.bodyBytes)) as List;
    final out = <Place>[];
    for (final e in list) {
      if (e is! Map) continue;
      final lat = double.tryParse(e['lat']?.toString() ?? '');
      final lon = double.tryParse(e['lon']?.toString() ?? '');
      if (lat == null || lon == null) continue;
      final display = (e['display_name'] ?? '').toString();
      final parts = display.split(', ');
      final name = (e['name']?.toString().isNotEmpty ?? false)
          ? e['name'].toString()
          : parts.first;
      final detail = parts.skip(1).take(3).join(', ');
      out.add(Place(name, detail, LatLng(lat, lon)));
    }
    return out;
  }

  // ───────────── Lugares conocidos (con faltas de ortografía) ─────────────

  static const _popular = <(String, String, double, double, List<String>)>[
    ('Parque Warner Madrid', 'San Martín de la Vega', 40.22944, -3.59283, ['warner', 'parque warner']),
    ('Parque Warner Beach', 'San Martín de la Vega', 40.23000, -3.58900, ['warner beach']),
    ('Faunia', 'Madrid', 40.39230, -3.61261, ['faunia']),
    ('Zoo Aquarium de Madrid', 'Casa de Campo, Madrid', 40.40910, -3.76427, ['zoo', 'zoologico', 'acuario']),
    ('Parque de Atracciones de Madrid', 'Casa de Campo, Madrid', 40.41160, -3.74991, ['parque de atracciones', 'atracciones']),
    ('Estadio Santiago Bernabéu', 'Chamartín, Madrid', 40.45304, -3.68820, ['bernabeu', 'estadio real madrid']),
    ('Estadio Metropolitano', 'San Blas-Canillejas, Madrid', 40.43619, -3.59944, ['metropolitano', 'wanda', 'estadio atletico']),
    ('IFEMA Madrid', 'Barajas, Madrid', 40.46390, -3.61640, ['ifema', 'feria de madrid']),
    ('Aeropuerto Madrid-Barajas T4', 'Barajas, Madrid', 40.49140, -3.59350, ['aeropuerto', 'barajas', 't4', 'terminal 4']),
    ('Aeropuerto Madrid-Barajas T1', 'Barajas, Madrid', 40.46730, -3.57040, ['t1', 'terminal 1']),
    ('Museo del Prado', 'Retiro, Madrid', 40.41378, -3.69214, ['prado', 'museo del prado']),
    ('Museo Reina Sofía', 'Centro, Madrid', 40.40810, -3.69443, ['reina sofia']),
    ('Palacio Real de Madrid', 'Centro, Madrid', 40.41674, -3.71362, ['palacio real']),
    ('Parque del Retiro', 'Retiro, Madrid', 40.41528, -3.68444, ['retiro', 'el retiro']),
    ('Templo de Debod', 'Moncloa, Madrid', 40.42404, -3.71780, ['debod']),
    ('Puerta del Sol', 'Centro, Madrid', 40.41690, -3.70358, ['sol', 'puerta del sol']),
    ('Plaza Mayor', 'Centro, Madrid', 40.41553, -3.70742, ['plaza mayor']),
    ('Gran Vía (Callao)', 'Centro, Madrid', 40.42003, -3.70580, ['gran via', 'callao']),
    ('Plaza de España', 'Centro, Madrid', 40.42343, -3.71224, ['plaza de espana']),
    ('Estación de Atocha', 'Arganzuela, Madrid', 40.40656, -3.68931, ['atocha']),
    ('Estación de Chamartín', 'Chamartín, Madrid', 40.47236, -3.68233, ['chamartin']),
    ('Movistar Arena (WiZink Center)', 'Salamanca, Madrid', 40.42401, -3.67176, ['wizink', 'movistar arena', 'palacio de los deportes']),
    ('Casa de Campo', 'Moncloa, Madrid', 40.41913, -3.73420, ['casa de campo']),
    ('Matadero Madrid', 'Arganzuela, Madrid', 40.39183, -3.69768, ['matadero']),
    ('Nuevos Ministerios', 'Chamberí, Madrid', 40.44647, -3.69209, ['nuevos ministerios']),
    ('Cuatro Torres', 'Fuencarral, Madrid', 40.47654, -3.68703, ['cuatro torres']),
    ('Ciudad Universitaria (Complutense)', 'Moncloa, Madrid', 40.44528, -3.72806, ['complutense', 'ucm', 'ciudad universitaria', 'complu']),
    ('Universidad Autónoma de Madrid', 'Cantoblanco, Madrid', 40.54453, -3.69580, ['autonoma', 'uam', 'cantoblanco']),
    ('Universidad Carlos III (Getafe)', 'Getafe', 40.31618, -3.72634, ['carlos iii', 'uc3m']),
    ('Universidad Rey Juan Carlos (Móstoles)', 'Móstoles', 40.33536, -3.87745, ['rey juan carlos', 'urjc']),
    ('Universidad Europea (Villaviciosa)', 'Villaviciosa de Odón', 40.37300, -3.91900, ['universidad europea', 'europea']),
    ('Xanadú y Madrid SnowZone', 'Arroyomolinos', 40.29530, -3.92930, ['xanadu', 'snowzone', 'snow zone']),
  ];

  static String _norm(String s) {
    const from = 'áéíóúüñàèìòùç';
    const to = 'aeiouunaeiouc';
    final b = StringBuffer();
    for (final ch in s.toLowerCase().split('')) {
      final i = from.indexOf(ch);
      b.write(i >= 0 ? to[i] : ch);
    }
    return b.toString().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Distancia de edición (cuántas letras hay que cambiar).
  static int _lev(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, 0);
      cur[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        cur[j] = [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost].reduce((x, y) => x < y ? x : y);
      }
      prev = cur;
    }
    return prev[b.length];
  }

  static bool _wordLike(String w, String target) {
    if (target.startsWith(w) && w.length >= 3) return true;
    final tol = w.length >= 5 ? 2 : (w.length >= 4 ? 1 : 0);
    return _lev(w, target) <= tol;
  }

  static List<Place> _popularMatches(String q) {
    const stop = {'de', 'del', 'la', 'el', 'los', 'las', 'y', 'en', 'madrid'};
    final words = _norm(q).split(' ').where((w) => w.isNotEmpty && !stop.contains(w)).toList();
    if (words.isEmpty) return [];
    final scored = <(int, Place)>[];
    for (final p in _popular) {
      final names = [_norm(p.$1), ...p.$5.map(_norm)];
      var best = 0;
      for (final n in names) {
        final tw = n.split(' ').where((w) => !stop.contains(w)).toList();
        final hits = words.where((w) => tw.any((t) => _wordLike(w, t))).length;
        if (hits == words.length && hits > best) best = hits;
      }
      if (best > 0) scored.add((best, Place(p.$1, p.$2, LatLng(p.$3, p.$4))));
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    return scored.take(3).map((e) => e.$2).toList();
  }
}
