import 'package:latlong2/latlong.dart';

import '../api/crtm_api.dart';
import '../api/emt_api.dart';
import '../api/route_service.dart';
import '../models.dart';
import 'metro_network.dart';

/// Un tramo en autobús de un viaje.
class BusLeg {
  final String line;
  final BusStop board; // parada donde subir
  final BusStop alight; // parada donde bajar
  final int stopsCount; // número de paradas del trayecto
  final String towards; // dirección (cabecera final)
  final List<LatLng> path; // trazado del tramo
  final double meters;
  int? nextArrivalSecs; // próximo bus en la parada de subida (en directo)

  /// true si el tramo es en metro (si no, en autobús EMT).
  final bool metro;

  /// Estación de subida (solo metro), para consultar sus trenes.
  final MetroStation? boardStation;
  final int direction;

  BusLeg({
    this.metro = false,
    this.boardStation,
    this.direction = 0,
    required this.line,
    required this.board,
    required this.alight,
    required this.stopsCount,
    required this.towards,
    required this.path,
    required this.meters,
  });

  /// Tiempo estimado en el vehículo:
  ///  · autobús: ≈ 15 km/h + 20 s por parada;
  ///  · metro: ≈ 1 min 50 s por estación.
  int get rideSecs => metro ? stopsCount * 110 + 30 : (meters / 4.2 + stopsCount * 20).round();
}

/// Una opción completa para ir de A a B.
class TripOption {
  final LatLng from;
  final LatLng to;
  final List<BusLeg> legs; // 1 = directo; más = con transbordos
  final int walkStartM; // metros andando hasta la primera parada
  final int walkEndM; // metros andando desde la última parada

  /// Metros andando en cada transbordo (uno por cada cambio de vehículo).
  final List<int> transferWalks;

  TripOption({
    required this.from,
    required this.to,
    required this.legs,
    required this.walkStartM,
    required this.walkEndM,
    this.transferWalks = const [],
  });

  /// Metros andando en todos los transbordos.
  int get transferWalkM => transferWalks.fold(0, (a, b) => a + b);

  int get transfers => legs.length - 1;

  /// Metros andando en el transbordo [i] (entre el tramo i y el i+1).
  int transferWalkAt(int i) => i < transferWalks.length ? transferWalks[i] : 0;

  /// Andar + esperar en el transbordo [i]: el metro pasa más a menudo.
  int transferSecs(int i) =>
      TripOption.walkSecs(transferWalkAt(i)) + (legs[i + 1].metro ? 240 : 300);

  static int walkSecs(int meters) => (meters * 1.25 / 1.33).round();

  /// Espera estimada: el próximo bus en directo, o 5 min si no se sabe.
  int get waitSecs {
    final n = legs.first.nextArrivalSecs;
    final walk = TripOption.walkSecs(walkStartM);
    if (n == null) return 300;
    // Si no da tiempo a llegar andando, se cuenta el siguiente (~ +8 min).
    return n >= walk ? n - walk : n - walk + 480;
  }

  int get totalSecs =>
      TripOption.walkSecs(walkStartM) +
      waitSecs +
      legs.fold<int>(0, (a, l) => a + l.rideSecs) +
      [for (var i = 0; i < transfers; i++) transferSecs(i)].fold<int>(0, (a, b) => a + b) +
      TripOption.walkSecs(walkEndM);

  /// Segundos que puede esperar antes de salir sin perder el autobús
  /// (con un minuto de margen). 0 = salga ya.
  int get leaveInSecs {
    if (legs.first.nextArrivalSecs == null) return 0;
    final s = waitSecs - 60;
    return s > 0 ? s : 0;
  }

  /// Horario del viaje. Sin [arriveBy]: saliendo ahora (con el próximo
  /// autobús real). Con [arriveBy]: a qué hora hay que salir para llegar a
  /// tiempo, con 5 minutos de margen para la espera.
  ({DateTime leave, DateTime arrive, bool late}) schedule(DateTime? arriveBy) {
    final now = DateTime.now();
    if (arriveBy == null) {
      return (
        leave: now.add(Duration(seconds: leaveInSecs)),
        arrive: now.add(Duration(seconds: totalSecs)),
        late: false,
      );
    }
    final travel = totalSecs - waitSecs;
    final leave = arriveBy.subtract(Duration(seconds: travel + 300));
    final late = leave.isBefore(now);
    return (
      leave: late ? now : leave,
      arrive: late ? now.add(Duration(seconds: totalSecs)) : arriveBy,
      late: late,
    );
  }

  bool get direct => legs.length == 1;
  bool get isMetro => legs.every((l) => l.metro);
  bool get hasMetro => legs.any((l) => l.metro);

  /// Combina autobús y metro.
  bool get isMixed => hasMetro && !isMetro;
}

/// Planificador de viajes en autobús EMT:
///  1. Paradas a menos de [radius] m del origen y del destino.
///  2. Líneas que pasan por ambas → viaje directo (comprobando el sentido).
///  3. Si no hay, combinaciones con un transbordo.
///  4. Próximo autobús en directo para cada opción.
class TripPlanner {
  static const _d = Distance();
  static const radius = 600;

  /// Calcula rutas en autobús, en metro y combinando los dos, y las
  /// devuelve ordenadas por tiempo.
  static Future<List<TripOption>> plan(LatLng from, LatLng to) async {
    final stops = Future.wait([
      EmtApi.instance.stopsAround(from, radius: radius),
      EmtApi.instance.stopsAround(to, radius: radius),
    ]);
    final both = await Future.wait([
      _planBus(from, to, stops).catchError((Object e) => <TripOption>[]),
      _planMetro(from, to, stops).catchError((Object e) => <TripOption>[]),
    ]);
    final all = [...both[0], ...both[1]];
    if (all.isEmpty) {
      // Repetimos el de autobús para mostrar el motivo (p. ej. sin paradas).
      await _planBus(from, to, stops);
    }
    all.sort((a, b) => a.totalSecs.compareTo(b.totalSecs));
    // Hasta 10 opciones, asegurando que aparezcan las mejores de cada tipo.
    final bus = all.where((o) => !o.hasMetro).take(5);
    final metro = all.where((o) => o.hasMetro).take(5);
    final out = [...bus, ...metro]..sort((a, b) => a.totalSecs.compareTo(b.totalSecs));
    return out;
  }

  static Future<List<TripOption>> _planBus(
    LatLng from,
    LatLng to,
    Future<List<List<BusStop>>> stops,
  ) async {
    final results = await stops;
    final originStops = results[0].where((s) => s.position != null).toList();
    final destStops = results[1].where((s) => s.position != null).toList();
    if (originStops.isEmpty) {
      throw EmtException('No hay paradas de EMT cerca del origen.');
    }
    if (destStops.isEmpty) {
      throw EmtException('No hay paradas de EMT cerca del destino.');
    }

    final originLines = {for (final s in originStops) ...s.lines};
    final destLines = {for (final s in destStops) ...s.lines};

    // ── Directos ──
    final direct = originLines.intersection(destLines).toList();
    final options = <TripOption>[];
    await Future.wait(
      direct.take(12).map((line) async {
        final opt = await _directOption(line, from, to, originStops, destStops);
        if (opt != null) options.add(opt);
      }),
    );

    // ── Con un transbordo (solo si no hay directos) ──
    if (options.isEmpty) {
      options.addAll(
        await _transferOptions(from, to, originStops, destStops, originLines, destLines),
      );
    }

    // Próximo autobús en directo en cada parada de subida.
    await Future.wait(options.map(_fillNextArrival));
    options.sort((a, b) => a.totalSecs.compareTo(b.totalSecs));
    return options.take(6).toList();
  }

  // ───────────────────────── METRO (y bus + metro) ─────────────────────────

  /// Distancia máxima andando hasta/desde una estación de metro.
  static const metroWalk = 1200.0;

  /// Distancia máxima andando entre una parada de bus y una estación.
  static const busMetroWalk = 300.0;

  /// Rutas que usan el metro: solo metro (con los transbordos que hagan
  /// falta), autobús → metro, metro → autobús y autobús → metro → autobús.
  static Future<List<TripOption>> _planMetro(
    LatLng from,
    LatLng to,
    Future<List<List<BusStop>>> stopsF,
  ) async {
    final net = await MetroNetwork.load();
    List<BusStop> originStops = const [], destStops = const [];
    try {
      final r = await stopsF;
      originStops = r[0].where((s) => s.position != null).toList();
      destStops = r[1].where((s) => s.position != null).toList();
    } catch (_) {}

    // ── Puntos de partida: andando a una estación, o en bus hasta ella ──
    // Primer grupo = andando; los demás = una línea de bus cada uno.
    final walkSources = [
      for (final (st, m) in net.near(from, metroWalk))
        _Src(st.key, TripOption.walkSecs(m.round()).toDouble(), m),
    ];
    // Lo que cuesta llegar andando a cada estación cercana: el bus solo
    // tiene sentido si llega antes que andando.
    final walkTo = {for (final s in walkSources) s.key: s.cost};
    final busGroups = <List<_Src>>[];
    final originLines = {for (final s in originStops) ...s.lines}.take(8).toList();
    final destLines = {for (final s in destStops) ...s.lines}.take(8).toList();
    final routes = <String, List<LineItinerary>>{};
    await Future.wait(
      {...originLines, ...destLines}.map((l) async {
        routes[l] = await _routes(l);
      }),
    );

    for (final l in originLines) {
      final best = <String, _Src>{};
      for (final it in routes[l] ?? const <LineItinerary>[]) {
        final ib = _nearestIndex(it.stops, originStops);
        if (ib == null) continue;
        final walkStart = _d(from, it.stops[ib].position!).round();
        var meters = 0.0;
        for (var j = ib + 1; j < it.stops.length; j++) {
          final p = it.stops[j].position, q = it.stops[j - 1].position;
          if (p == null) continue;
          if (q != null) meters += _d(q, p);
          final ride = meters / 4.2 + (j - ib) * 20;
          if (j - ib < 2) continue; // por una parada no compensa
          for (final (st, m) in net.near(p, busMetroWalk)) {
            final cost =
                TripOption.walkSecs(walkStart) + 300 + ride + TripOption.walkSecs(m.round()) + 240;
            if (cost >= (walkTo[st.key] ?? double.infinity)) continue;
            final old = best[st.key];
            if (old == null || cost < old.cost) {
              best[st.key] = _Src(st.key, cost, m, bus: (it, ib, j));
            }
          }
        }
      }
      if (best.isNotEmpty) busGroups.add(best.values.toList());
    }

    // ── Puntos de llegada: andando desde una estación, o en bus ──
    final targets = <_Src>[
      for (final (st, m) in net.near(to, metroWalk))
        _Src(st.key, TripOption.walkSecs(m.round()).toDouble(), m),
    ];
    final walkFrom = {for (final t in targets) t.key: t.cost};
    for (final l in destLines) {
      final best = <String, _Src>{};
      for (final it in routes[l] ?? const <LineItinerary>[]) {
        final ia = _nearestIndex(it.stops, destStops, last: true);
        if (ia == null) continue;
        final walkEnd = _d(it.stops[ia].position!, to).round();
        var meters = 0.0;
        for (var i = ia - 1; i >= 0; i--) {
          final p = it.stops[i].position, q = it.stops[i + 1].position;
          if (p == null) continue;
          if (q != null) meters += _d(p, q);
          final ride = meters / 4.2 + (ia - i) * 20;
          if (ia - i < 2) continue; // por una parada no compensa
          for (final (st, m) in net.near(p, busMetroWalk)) {
            final cost = TripOption.walkSecs(m.round()) + 300 + ride + TripOption.walkSecs(walkEnd);
            if (cost >= (walkFrom[st.key] ?? double.infinity)) continue;
            final old = best[st.key];
            if (old == null || cost < old.cost) {
              best[st.key] = _Src(st.key, cost, m, bus: (it, i, ia));
            }
          }
        }
      }
      targets.addAll(best.values);
    }
    if (targets.isEmpty || (walkSources.isEmpty && busGroups.isEmpty)) return [];

    // ── Búsqueda por la red, una vez por cada forma de llegar al metro ──
    final options = <TripOption>[];
    for (final group in [walkSources, ...busGroups]) {
      if (group.isEmpty) continue;
      final paths = net.search(
        [for (final s in group) (s.key, s.cost)],
        [for (final t in targets) (t.key, t.cost)],
      );
      for (final p in paths.take(12)) {
        final o = _netOption(net, from, to, group[p.sourceIndex], p, targets[p.targetIndex]);
        if (o != null) options.add(o);
      }
    }

    // Una opción por combinación de líneas (la más rápida)
    options.sort((a, b) => a.totalSecs.compareTo(b.totalSecs));
    // Se descartan también las que son otra ya elegida (más rápida) con un
    // tramo de más al principio o al final: p. ej. pasarse de estación.
    String sig(TripOption o) => o.legs.map((l) => '${l.metro ? 'M' : 'B'}${l.line}').join('>');
    String legKey(BusLeg l) => '${l.line}@${l.board.name}>${l.alight.name}';
    final seen = <String>{};
    final out = <TripOption>[];
    for (final o in options) {
      if (!seen.add(sig(o))) continue;
      final keys = o.legs.map(legKey).toList();
      final extendsKept = out.any((k) {
        final kk = k.legs.map(legKey).join('|');
        return keys.length > k.legs.length &&
            (keys.take(k.legs.length).join('|') == kk ||
                keys.skip(keys.length - k.legs.length).join('|') == kk);
      });
      if (extendsKept) continue;
      out.add(o);
      if (out.length == 6) break;
    }

    // Próximo tren o autobús en directo
    await Future.wait(out.map((o) => o.legs.first.metro ? _fillNextTrain(o) : _fillNextArrival(o)));
    out.sort((a, b) => a.totalSecs.compareTo(b.totalSecs));
    return out;
  }

  /// Convierte un camino por la red (con su tramo de bus antes y/o después)
  /// en una opción de viaje.
  static TripOption? _netOption(
    MetroNetwork net,
    LatLng from,
    LatLng to,
    _Src src,
    NetPath p,
    _Src dst,
  ) {
    final legs = <BusLeg>[];
    final walks = <int>[];
    if (src.bus != null) {
      final (it, i, j) = src.bus!;
      legs.add(_makeLeg(it, i, j));
      walks.add(src.walkM.round());
    }
    for (var r = 0; r < p.rides.length; r++) {
      if (r > 0) walks.add(150); // pasillos del transbordo
      legs.add(_netLeg(net, p.rides[r]));
    }
    if (dst.bus != null) {
      final (it, i, j) = dst.bus!;
      walks.add(dst.walkM.round());
      legs.add(_makeLeg(it, i, j));
    }
    if (legs.length > 4) return null; // demasiados transbordos
    return TripOption(
      from: from,
      to: to,
      legs: legs,
      walkStartM: _d(from, legs.first.board.position!).round(),
      walkEndM: _d(legs.last.alight.position!, to).round(),
      transferWalks: walks,
    );
  }

  static BusLeg _netLeg(MetroNetwork net, NetRide r) {
    final it = r.itinerary;
    final board = net.stationAt(it, r.from);
    final alight = net.stationAt(it, r.to);
    final path = [for (var k = r.from; k <= r.to; k++) it.stops[k].position!];
    var m = 0.0;
    for (var k = 0; k < path.length - 1; k++) {
      m += _d(path[k], path[k + 1]);
    }
    return BusLeg(
      metro: true,
      boardStation: board.toMetroStation(),
      direction: it.direction,
      line: it.line,
      board: BusStop(id: it.stops[r.from].id, name: board.name, position: board.position),
      alight: BusStop(id: it.stops[r.to].id, name: alight.name, position: alight.position),
      stopsCount: r.to - r.from,
      towards: it.to,
      path: path,
      meters: m,
    );
  }

  /// Próximo tren en directo en la estación de subida.
  static Future<void> _fillNextTrain(TripOption o) async {
    final leg = o.legs.first;
    try {
      final d = await CrtmApi.instance.metroArrivals(leg.boardStation!);
      final same = d.arrivals.where((x) => x.line == leg.line).toList();
      final next =
          same.where((x) => x.direction == leg.direction).firstOrNull ??
          same
              .where((x) => CrtmApi.stationKey(x.destination) == CrtmApi.stationKey(leg.towards))
              .firstOrNull ??
          same.firstOrNull;
      leg.nextArrivalSecs = next?.seconds;
    } catch (_) {}
  }

  /// Mejor forma de ir directo con una línea (en el sentido correcto).
  static Future<TripOption?> _directOption(
    String line,
    LatLng from,
    LatLng to,
    List<BusStop> originStops,
    List<BusStop> destStops,
  ) async {
    final its = await _routes(line);
    TripOption? best;
    for (final it in its) {
      final leg = _bestLeg(it, from, to, boardCandidates: originStops, alightCandidates: destStops);
      if (leg == null) continue;
      final opt = TripOption(
        from: from,
        to: to,
        legs: [leg],
        walkStartM: _d(from, leg.board.position!).round(),
        walkEndM: _d(leg.alight.position!, to).round(),
      );
      if (best == null || opt.totalSecs < best.totalSecs) best = opt;
    }
    return best;
  }

  /// Opciones con un transbordo: línea A desde el origen hasta una parada
  /// donde pase la línea B, que llega al destino.
  static Future<List<TripOption>> _transferOptions(
    LatLng from,
    LatLng to,
    List<BusStop> originStops,
    List<BusStop> destStops,
    Set<String> originLines,
    Set<String> destLines,
  ) async {
    final aLines = originLines.take(8).toList();
    final bLines = destLines.take(8).toList();
    final aRoutes = {for (final l in aLines) l: await _routes(l)};
    final bRoutes = {for (final l in bLines) l: await _routes(l)};
    final out = <TripOption>[];

    for (final la in aLines) {
      for (final itA in aRoutes[la]!) {
        // Parada de subida de la línea A más cercana al origen
        final ia = _nearestIndex(itA.stops, originStops);
        if (ia == null) continue;
        for (final lb in bLines) {
          if (lb == la) continue;
          for (final itB in bRoutes[lb]!) {
            final ib = _nearestIndex(itB.stops, destStops, last: true);
            if (ib == null) continue;
            // Buscar parada de transbordo: después de ia en A y antes de ib en B
            int? ta, tb;
            var bestWalk = 999999.0;
            for (var i = ia + 1; i < itA.stops.length; i++) {
              final pa = itA.stops[i].position;
              if (pa == null) continue;
              for (var j = 0; j < ib; j++) {
                final pb = itB.stops[j].position;
                if (pb == null) continue;
                final w = itA.stops[i].id == itB.stops[j].id ? 0.0 : _d(pa, pb);
                if (w < 200 && w < bestWalk) {
                  bestWalk = w;
                  ta = i;
                  tb = j;
                }
              }
            }
            if (ta == null || tb == null) continue;
            final legA = _makeLeg(itA, ia, ta);
            final legB = _makeLeg(itB, tb, ib);
            out.add(
              TripOption(
                from: from,
                to: to,
                legs: [legA, legB],
                walkStartM: _d(from, legA.board.position!).round(),
                walkEndM: _d(legB.alight.position!, to).round(),
                transferWalks: [bestWalk.round()],
              ),
            );
          }
        }
      }
    }
    // Una opción por combinación de líneas (la más rápida)
    out.sort((a, b) => a.totalSecs.compareTo(b.totalSecs));
    final seen = <String>{};
    return out.where((o) => seen.add(o.legs.map((l) => l.line).join('>'))).take(6).toList();
  }

  static Future<List<LineItinerary>> _routes(String line) async {
    try {
      return await RouteService.load(line);
    } catch (_) {
      return const [];
    }
  }

  /// Índice, dentro de [stops], de la parada del recorrido que coincide con
  /// alguna de [candidates] (si hay varias, la más cercana al punto).
  static int? _nearestIndex(List<BusStop> stops, List<BusStop> candidates, {bool last = false}) {
    final ids = {for (final c in candidates) c.id};
    final idx = <int>[
      for (var i = 0; i < stops.length; i++)
        if (ids.contains(stops[i].id) && stops[i].position != null) i,
    ];
    if (idx.isEmpty) return null;
    return last ? idx.last : idx.first;
  }

  /// Mejor par subida→bajada en un sentido: la combinación de paradas
  /// cercanas que minimiza el tiempo total (andar + bus).
  static BusLeg? _bestLeg(
    LineItinerary it,
    LatLng from,
    LatLng to, {
    required List<BusStop> boardCandidates,
    required List<BusStop> alightCandidates,
  }) {
    final boardIds = {for (final s in boardCandidates) s.id};
    final alightIds = {for (final s in alightCandidates) s.id};
    BusLeg? best;
    var bestCost = double.infinity;
    for (var i = 0; i < it.stops.length; i++) {
      final b = it.stops[i];
      if (!boardIds.contains(b.id) || b.position == null) continue;
      for (var j = i + 1; j < it.stops.length; j++) {
        final a = it.stops[j];
        if (!alightIds.contains(a.id) || a.position == null) continue;
        final leg = _makeLeg(it, i, j);
        final cost =
            _d(from, b.position!) * 1.25 / 1.33 + leg.rideSecs + _d(a.position!, to) * 1.25 / 1.33;
        if (cost < bestCost) {
          bestCost = cost;
          best = leg;
        }
      }
    }
    return best;
  }

  static BusLeg _makeLeg(LineItinerary it, int i, int j) {
    final stops = it.stops.sublist(i, j + 1);
    final path = _slicePath(it, stops.first.position!, stops.last.position!, stops);
    var m = 0.0;
    for (var k = 0; k < path.length - 1; k++) {
      m += _d(path[k], path[k + 1]);
    }
    return BusLeg(
      line: it.line,
      board: stops.first,
      alight: stops.last,
      stopsCount: stops.length - 1,
      towards: it.to,
      path: path,
      meters: m,
    );
  }

  /// Trozo del trazado de la línea entre la subida y la bajada.
  static List<LatLng> _slicePath(LineItinerary it, LatLng a, LatLng b, List<BusStop> stops) {
    final shape = it.shape;
    if (shape.length > 1) {
      int nearest(LatLng p, int from) {
        var bi = from;
        var bd = double.infinity;
        for (var k = from; k < shape.length; k++) {
          final d = _d(p, shape[k]);
          if (d < bd) {
            bd = d;
            bi = k;
          }
        }
        return bi;
      }

      final ia = nearest(a, 0);
      final ib = nearest(b, ia);
      if (ib > ia) return [a, ...shape.sublist(ia, ib + 1), b];
    }
    return stops.map((s) => s.position).whereType<LatLng>().toList();
  }

  static Future<void> _fillNextArrival(TripOption o) async {
    final leg = o.legs.first;
    try {
      final d = await EmtApi.instance.arrivals(leg.board.id);
      final a = d.arrivals.where((x) => x.line == leg.line && !x.isFar).firstOrNull;
      leg.nextArrivalSecs = a?.seconds;
    } catch (_) {}
  }
}

/// Punto de entrada o salida de la red de metro: una estación y lo que
/// cuesta llegar a ella (o salir de ella hasta el destino), andando o en bus.
class _Src {
  final String key; // estación
  final double cost; // segundos
  final double walkM; // metros andando entre la estación y la calle o la parada
  final (LineItinerary, int, int)? bus; // tramo en bus: (itinerario, subida, bajada)
  _Src(this.key, this.cost, this.walkM, {this.bus});
}
