import 'package:flutter/foundation.dart' show kIsWeb;

import '../config/emt_keys.dart';
import '../models.dart';
import 'crtm_api.dart';
import 'emt_api.dart';

/// Recorrido completo de una línea, de la mejor fuente disponible:
///  1. EMT (trazado exacto por las calles + paradas con coordenadas).
///  2. Consorcio (lista de paradas en orden; sin coordenadas, solo sirve
///     para la lista, no para el mapa).
class RouteService {
  static final Map<String, List<LineItinerary>> _cache = {};

  static Future<List<LineItinerary>> load(String line) async {
    final cached = _cache[line];
    if (cached != null) return cached;
    List<LineItinerary>? result;
    if (kIsWeb || EmtKeys.configured) {
      try {
        result = await EmtApi.instance.lineRoute(line);
      } catch (_) {}
    }
    result ??= await CrtmApi.instance.lineRoute(line);
    _cache[line] = result;
    return result;
  }
}
