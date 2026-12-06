import 'package:latlong2/latlong.dart';

const _dist = Distance();

/// Rumbo en grados (0 = norte, 90 = este) para ir de [a] a [b].
double bearingBetween(LatLng a, LatLng b) {
  final d = _dist.bearing(a, b);
  return d < 0 ? d + 360 : d;
}

/// Puntos cada [spacing] metros a lo largo de una línea, con el rumbo en
/// ese tramo (para dibujar flechas de dirección).
List<(LatLng, double)> arrowsAlong(List<LatLng> pts, {double spacing = 450}) {
  final out = <(LatLng, double)>[];
  if (pts.length < 2) return out;
  var next = spacing / 2;
  var walked = 0.0;
  for (var i = 0; i < pts.length - 1; i++) {
    final a = pts[i], b = pts[i + 1];
    final seg = _dist(a, b);
    if (seg <= 0) continue;
    while (walked + seg >= next) {
      final f = (next - walked) / seg;
      final p = LatLng(a.latitude + (b.latitude - a.latitude) * f,
          a.longitude + (b.longitude - a.longitude) * f);
      out.add((p, bearingBetween(a, b)));
      next += spacing;
    }
    walked += seg;
  }
  return out;
}

/// Rumbo de un bus situado en [pos] que circula por [route] hacia el final:
/// toma el tramo de la ruta más cercano a la posición.
double? headingOnRoute(LatLng pos, List<LatLng> route) {
  if (route.length < 2) return null;
  var best = 0;
  var bestD = double.infinity;
  for (var i = 0; i < route.length; i++) {
    final d = _dist(pos, route[i]);
    if (d < bestD) {
      bestD = d;
      best = i;
    }
  }
  if (bestD > 600) return null; // demasiado lejos de la ruta
  final i = best < route.length - 1 ? best : best - 1;
  return bearingBetween(route[i], route[i + 1]);
}
