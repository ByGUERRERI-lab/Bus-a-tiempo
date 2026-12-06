import 'package:latlong2/latlong.dart';

/// Parada de autobús.
class BusStop {
  final String id;
  final String name;
  final String? address;
  final LatLng? position;
  final List<String> lines;
  final int? meters; // distancia a ti (solo en "paradas cercanas")

  const BusStop({
    required this.id,
    required this.name,
    this.address,
    this.position,
    this.lines = const [],
    this.meters,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'address': address,
        'lat': position?.latitude,
        'lon': position?.longitude,
        'lines': lines,
      };

  factory BusStop.fromJson(Map<String, dynamic> j) => BusStop(
        id: j['id'].toString(),
        name: j['name'] ?? 'Parada ${j['id']}',
        address: j['address'],
        position: (j['lat'] != null && j['lon'] != null)
            ? LatLng((j['lat'] as num).toDouble(), (j['lon'] as num).toDouble())
            : null,
        lines: (j['lines'] as List?)?.map((e) => e.toString()).toList() ?? [],
      );
}

/// Un autobús que viene hacia la parada.
class Arrival {
  /// La API devuelve 999999 cuando el bus está a más de 20 minutos.
  static const int farAway = 999999;

  final String line;
  final String destination;
  final int seconds; // segundos que faltan en el momento de la consulta
  final int? distanceMeters;
  final LatLng? busPosition;
  final String busId;

  /// true si la posición en el mapa es calculada (no GPS).
  final bool positionIsEstimated;

  /// Sentido del recorrido (1 o 2), si se conoce (metro).
  final int? direction;

  const Arrival({
    required this.line,
    required this.destination,
    required this.seconds,
    this.distanceMeters,
    this.busPosition,
    required this.busId,
    this.positionIsEstimated = false,
    this.direction,
  });

  bool get isFar => seconds >= farAway;

  Arrival copyWith({LatLng? busPosition, bool? positionIsEstimated, int? distanceMeters}) =>
      Arrival(
        line: line,
        destination: destination,
        seconds: seconds,
        distanceMeters: distanceMeters ?? this.distanceMeters,
        busPosition: busPosition ?? this.busPosition,
        busId: busId,
        positionIsEstimated: positionIsEstimated ?? this.positionIsEstimated,
        direction: direction,
      );
}

/// Resultado de consultar una parada.
class StopArrivals {
  final BusStop stop;
  final List<Arrival> arrivals;
  final DateTime fetchedAt;

  /// Recorrido de cada línea hasta esta parada (para dibujarlo en el mapa).
  final Map<String, List<LatLng>> routes;

  const StopArrivals({
    required this.stop,
    required this.arrivals,
    required this.fetchedAt,
    this.routes = const {},
  });
}

/// Recorrido de una línea en un sentido, con sus paradas en orden.
class LineItinerary {
  final String line;
  final int direction;
  final String from;
  final String to;
  final List<BusStop> stops;

  /// Trazado exacto por las calles (si se conoce). Si está vacío se dibuja
  /// uniendo las paradas.
  final List<LatLng> shape;

  const LineItinerary({
    required this.line,
    required this.direction,
    required this.from,
    required this.to,
    required this.stops,
    this.shape = const [],
  });

  /// Puntos para dibujar la ruta en el mapa.
  List<LatLng> get drawPoints => shape.length > 1
      ? shape
      : stops.map((s) => s.position).whereType<LatLng>().toList();
}

/// Estación de metro. Cada estación tiene un código por línea en el
/// Consorcio (p. ej. Sol: 4_12 en la L1, 4_35 en la L2...), aquí agrupados.
class MetroStation {
  final String name;
  final List<String> codes;
  final LatLng? position;
  final List<String> lines;
  final int? meters;

  const MetroStation({
    required this.name,
    required this.codes,
    this.position,
    this.lines = const [],
    this.meters,
  });

  /// Identificador único de la estación (sus códigos unidos).
  String get key => codes.join(',');
}
