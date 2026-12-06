import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

/// Ruta a pie entre dos puntos.
class WalkRoute {
  final List<LatLng> path;
  final int meters;
  final int seconds;
  final bool straightLine; // true si no se pudo calcular por calles
  const WalkRoute(this.path, this.meters, this.seconds, {this.straightLine = false});
}

/// Calcula la ruta andando con el servicio OSRM de OpenStreetMap
/// (gratuito, sin clave). Si falla, devuelve la línea recta.
class WalkApi {
  static final _client = http.Client();

  static Future<WalkRoute> route(LatLng from, LatLng to) async {
    try {
      final url = Uri.parse(
          'https://routing.openstreetmap.de/routed-foot/route/v1/foot/'
          '${from.longitude},${from.latitude};${to.longitude},${to.latitude}'
          '?overview=full&geometries=geojson');
      final res = await _client.get(url).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
        final r = (j['routes'] as List).first as Map<String, dynamic>;
        final coords = (r['geometry']['coordinates'] as List)
            .map((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()))
            .toList();
        final meters = (r['distance'] as num).round();
        // 4,8 km/h: ritmo medio andando
        final secs = (meters / 1.33).round();
        if (coords.length >= 2) return WalkRoute(coords, meters, secs);
      }
    } catch (_) {}
    final m = const Distance()(from, to).round();
    return WalkRoute([from, to], m, (m * 1.3 / 1.33).round(), straightLine: true);
  }
}
