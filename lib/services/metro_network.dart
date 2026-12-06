import 'dart:collection';

import 'package:latlong2/latlong.dart';

import '../api/crtm_api.dart';
import '../models.dart';

/// Una estación de metro de la red (todas sus líneas y andenes juntos).
class NetStation {
  final String key; // nombre normalizado
  final String name;
  final LatLng position;
  final Set<String> codes = {}; // códigos de andén (4_12, 4_35…)
  final Set<String> lines = {};

  NetStation(this.key, this.name, this.position);

  MetroStation toMetroStation() =>
      MetroStation(name: name, codes: codes.toList(), position: position, lines: lines.toList());
}

/// Un tramo en metro dentro de un recorrido calculado.
class NetRide {
  final LineItinerary itinerary;
  final int from; // índice de la estación de subida en el itinerario
  final int to; // índice de la estación de bajada
  NetRide(this.itinerary, this.from, this.to);
}

/// Resultado de buscar el mejor camino por la red de metro.
class NetPath {
  final int sourceIndex; // qué punto de partida se ha usado
  final int targetIndex; // qué punto de llegada se ha usado
  final List<NetRide> rides;
  final double cost; // segundos estimados (con la entrada y la salida)
  NetPath(this.sourceIndex, this.targetIndex, this.rides, this.cost);
}

/// Red completa de Metro de Madrid (todas las líneas) para calcular rutas
/// con los transbordos que hagan falta.
class MetroNetwork {
  MetroNetwork._(this.stations, this._its, this._stationOf, this._atStation);

  static const lines = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '10', '11', '12', 'R'];

  /// Tiempos (en segundos) iguales a los de [BusLeg.rideSecs] para el metro.
  static const secsPerStation = 110;
  static const boardSecs = 30;

  /// Andar por los pasillos + esperar al siguiente tren en un transbordo.
  static const transferSecs = 380;

  final Map<String, NetStation> stations;
  final List<LineItinerary> _its;
  final List<List<String>> _stationOf; // [itinerario][índice] → clave estación
  final Map<String, List<(int, int)>> _atStation; // estación → (itinerario, índice)

  static MetroNetwork? _cached;
  static Future<MetroNetwork>? _loading;

  /// Descarga (una vez por sesión) los recorridos de todas las líneas.
  static Future<MetroNetwork> load() {
    if (_cached != null) return Future.value(_cached);
    return _loading ??= _load()
        .then((n) {
          _cached = n;
          return n;
        })
        .whenComplete(() => _loading = null);
  }

  static Future<MetroNetwork> _load() async {
    final crtm = CrtmApi.instance;
    final routes = await Future.wait(
      lines.map((l) => crtm.metroLineRoute(l).catchError((Object _) => const <LineItinerary>[])),
    );
    final stations = <String, NetStation>{};
    final its = <LineItinerary>[];
    final stationOf = <List<String>>[];
    final atStation = <String, List<(int, int)>>{};
    for (final r in routes) {
      for (final it in r) {
        if (it.stops.any((s) => s.position == null)) continue;
        final k = its.length;
        its.add(it);
        final keys = <String>[];
        for (var i = 0; i < it.stops.length; i++) {
          final s = it.stops[i];
          final key = CrtmApi.stationKey(s.name);
          final st = stations.putIfAbsent(key, () => NetStation(key, s.name, s.position!));
          st.codes.add(s.id);
          st.lines.add(it.line);
          keys.add(key);
          atStation.putIfAbsent(key, () => []).add((k, i));
        }
        stationOf.add(keys);
      }
    }
    if (its.isEmpty) throw Exception('Sin datos del metro');
    return MetroNetwork._(stations, its, stationOf, atStation);
  }

  static const _d = Distance();

  /// Estaciones a menos de [radius] metros de un punto, con su distancia.
  List<(NetStation, double)> near(LatLng p, double radius) {
    final out = <(NetStation, double)>[];
    for (final s in stations.values) {
      final m = _d(p, s.position);
      if (m <= radius) out.add((s, m));
    }
    out.sort((a, b) => a.$2.compareTo(b.$2));
    return out;
  }

  /// Mejor camino por la red desde alguno de los [sources] (estación y
  /// segundos que cuesta llegar a ella) hasta alguno de los [targets]
  /// (estación y segundos que cuesta, desde ella, llegar al destino).
  /// Devuelve el mejor camino para cada estación de llegada distinta.
  List<NetPath> search(List<(String, double)> sources, List<(String, double)> targets) {
    final n = _its.length;
    int id(int k, int i) => k * 1000 + i;
    final dist = <int, double>{};
    final prev = <int, int>{}; // nodo → nodo anterior (-1 = inicio)
    final srcOf = <int, int>{};
    final queue = SplayTreeSet<(double, int)>((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });

    void relax(int node, double d, int from, int src) {
      final old = dist[node];
      if (old != null && old <= d) return;
      if (old != null) queue.remove((old, node));
      dist[node] = d;
      prev[node] = from;
      srcOf[node] = src;
      queue.add((d, node));
    }

    for (var s = 0; s < sources.length; s++) {
      final (key, cost) = sources[s];
      for (final (k, i) in _atStation[key] ?? const <(int, int)>[]) {
        relax(id(k, i), cost + boardSecs, -1, s);
      }
    }

    while (queue.isNotEmpty) {
      final cur = queue.first;
      queue.remove(cur);
      final (d, node) = cur;
      final k = node ~/ 1000, i = node % 1000;
      if (k >= n) continue;
      final src = srcOf[node]!;
      // Seguir en el mismo tren
      if (i + 1 < _its[k].stops.length) {
        relax(id(k, i + 1), d + secsPerStation, node, src);
      }
      // Cambiar de línea (o de sentido) en esta estación
      for (final (k2, i2) in _atStation[_stationOf[k][i]]!) {
        if (k2 == k) continue;
        final sameLine = _its[k2].line == _its[k].line;
        if (sameLine) continue; // dar la vuelta no tiene sentido
        relax(id(k2, i2), d + transferSecs + boardSecs, node, src);
      }
    }

    // Mejor llegada por cada punto de llegada
    final out = <NetPath>[];
    for (var t = 0; t < targets.length; t++) {
      final (key, cost) = targets[t];
      int? best;
      var bestD = double.infinity;
      for (final (k, i) in _atStation[key] ?? const <(int, int)>[]) {
        final d = dist[id(k, i)];
        if (d != null && d < bestD) {
          bestD = d;
          best = id(k, i);
        }
      }
      if (best == null) continue;
      // Reconstruir el camino
      final nodes = <int>[];
      for (int? x = best; x != null && x != -1; x = prev[x]) {
        nodes.add(x);
      }
      final path = nodes.reversed.toList();
      final rides = <NetRide>[];
      var start = path.first;
      for (var j = 1; j <= path.length; j++) {
        final endOfRide = j == path.length || path[j] ~/ 1000 != path[j - 1] ~/ 1000;
        if (!endOfRide) continue;
        final last = path[j - 1];
        if (last % 1000 > start % 1000) {
          rides.add(NetRide(_its[start ~/ 1000], start % 1000, last % 1000));
        }
        if (j < path.length) start = path[j];
      }
      if (rides.isEmpty) continue;
      out.add(NetPath(srcOf[best]!, t, rides, bestD + cost));
    }
    out.sort((a, b) => a.cost.compareTo(b.cost));
    return out;
  }

  /// Estación (de la red) de una parada de un itinerario.
  NetStation stationAt(LineItinerary it, int i) => stations[CrtmApi.stationKey(it.stops[i].name)]!;
}
