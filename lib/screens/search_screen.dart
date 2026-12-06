import 'dart:async';

import 'package:flutter/material.dart';

import '../api/cercanias_api.dart';
import '../api/crtm_api.dart';
import '../api/geocode_api.dart';
import '../models.dart';
import '../theme.dart';
import 'home_screen.dart';
import 'home_shortcuts.dart';
import 'line_screen.dart';
import 'cercanias_station_screen.dart';
import 'metro_station_screen.dart';
import 'widgets.dart';

/// Buscar paradas por nombre ("Atocha", "Gran Vía"...) o por número.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<BusStop> _results = [];
  List<MetroStation> _metroResults = [];
  List<CercaniasStation> _cerResults = [];
  List<Place> _places = [];
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    setState(() {});
    final q = text.trim();
    if (q.length < 3 || int.tryParse(q) != null) {
      setState(() {
        _results = [];
        _metroResults = [];
        _cerResults = [];
        _places = [];
        _error = null;
        _loading = false;
      });
      return;
    }
    // Esperamos a que deje de escribir medio segundo.
    _debounce = Timer(const Duration(milliseconds: 500), () => _search(q));
  }

  Future<void> _search(String q) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final both = await Future.wait([
        CrtmApi.instance.searchStops(q).catchError((_) => <BusStop>[]),
        CrtmApi.instance.searchMetro(q).catchError((_) => <MetroStation>[]),
        GeocodeApi.search(q).catchError((_) => <Place>[]),
        CercaniasApi.instance.search(q).catchError((_) => <CercaniasStation>[]),
      ]);
      final r = both[0] as List<BusStop>;
      final metro = both[1] as List<MetroStation>;
      final places = both[2] as List<Place>;
      final cer = both[3] as List<CercaniasStation>;
      if (!mounted || _controller.text.trim() != q) return;
      setState(() {
        _results = r;
        _metroResults = metro;
        _cerResults = cer;
        _places = places.take(4).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// Un sitio (parque, centro comercial, calle…): ir allí o ver sus paradas.
  Widget _placeCard(Place p) => PinkCard(
        onTap: () {
          Navigator.of(context).pop();
          plannerRequest.value = p;
        },
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: Rosa.claro,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.place_rounded, color: Rosa.principal),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                if (p.detail.isNotEmpty)
                  Text(p.detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: Rosa.texto.withValues(alpha: 0.6))),
              ]),
            ),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Rosa.principal,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                ),
                icon: const Icon(Icons.directions_rounded, size: 18),
                label: const Text('Cómo llegar'),
                onPressed: () {
                  Navigator.of(context).pop();
                  plannerRequest.value = p;
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Rosa.texto,
                  side: const BorderSide(color: Rosa.claro),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                ),
                icon: const Icon(Icons.map_rounded, size: 18),
                label: const Text('Paradas aquí'),
                onPressed: () {
                  Navigator.of(context).pop();
                  mapFocusRequest.value = p;
                },
              ),
            ),
          ]),
        ]),
      );

  Widget _cercaniasCard(CercaniasStation c) => PinkCard(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => CercaniasStationScreen(station: c),
        )),
        child: Row(children: [
          const SizedBox(width: 44, height: 44, child: CercaniasMarker()),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Cercanías ${c.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(spacing: 4, runSpacing: 4, children: [
                  for (final l in c.lines) CercaniasBadge(l, size: 22),
                ]),
              ],
            ),
          ),
          const CircleButton(
            icon: Icons.arrow_forward_rounded,
            background: Rosa.oscuro,
            foreground: Colors.white,
            size: 40,
          ),
        ]),
      );

  Widget _metroCard(MetroStation m) => PinkCard(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => MetroStationScreen(station: m),
        )),
        child: Row(children: [
          const SizedBox(width: 44, height: 44, child: MetroMarker()),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Metro ${m.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(spacing: 4, runSpacing: 4, children: [
                  for (final l in m.lines) MetroBadge(l, size: 22),
                ]),
              ],
            ),
          ),
          const CircleButton(
            icon: Icons.arrow_forward_rounded,
            background: Rosa.oscuro,
            foreground: Colors.white,
            size: 40,
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final q = _controller.text.trim();
    final isNumber = int.tryParse(q) != null;

    return Scaffold(
      backgroundColor: Rosa.fondo,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(76),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Row(children: [
              CircleButton(
                icon: Icons.arrow_back_rounded,
                tooltip: 'Atrás',
                onTap: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(40),
                    boxShadow: Rosa.sombra,
                  ),
                  child: Row(children: [
                    const Icon(Icons.search_rounded, color: Rosa.texto),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        autofocus: true,
                        cursorColor: Rosa.principal,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                        decoration: const InputDecoration(
                          hintText: 'Calle, sitio, parada, metro o Cercanías',
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        onChanged: _onChanged,
                        onSubmitted: (v) {
                          if (int.tryParse(v.trim()) != null) {
                            openStop(context, BusStop(id: v.trim(), name: 'Parada ${v.trim()}'));
                          }
                        },
                      ),
                    ),
                    if (q.isNotEmpty)
                      InkWell(
                        onTap: () {
                          _controller.clear();
                          _onChanged('');
                        },
                        child: const Icon(Icons.close_rounded, size: 20),
                      ),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
      body: Builder(builder: (context) {
        final looksLine = isNumber || RegExp(r'^[nN]\d{1,3}$').hasMatch(q);
        if (looksLine) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              if (isNumber) ...[
                ArrowPill(
                  text: 'Ver parada nº $q',
                  subtitle: 'Número indicado en el poste o la marquesina',
                  onTap: () => openStop(context, BusStop(id: q, name: 'Parada $q')),
                ),
                const SizedBox(height: 10),
              ],
              ArrowPill(
                text: 'Ver recorrido de la línea ${q.toUpperCase()}',
                subtitle: 'Todas sus paradas, en orden y en el mapa',
                background: Colors.white,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => LineScreen(line: q.toUpperCase()),
                )),
              ),
            ]),
          );
        }
        if (q.length < 3) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(22, 24, 22, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BigTitle('Buscar parada', size: 30),
                SizedBox(height: 10),
                Text('Escriba un sitio, una calle o una parada (por ejemplo, '
                    '"Parque Warner", "Bernabéu", "Gran Vía 30" o "Atocha"), '
                    'o el número de la parada o de la línea.'),
              ],
            ),
          );
        }
        if (_loading) return const Center(child: CircularProgressIndicator(color: Rosa.principal));
        if (_error != null) {
          return Center(
              child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!, textAlign: TextAlign.center)));
        }
        if (_results.isEmpty && _metroResults.isEmpty && _cerResults.isEmpty && _places.isEmpty) {
          return const Center(
              child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('No se ha encontrado nada con ese nombre. Pruebe a escribirlo de otra forma.',
                textAlign: TextAlign.center),
          ));
        }
        final pl = _places.length, cr = _cerResults.length, mt = _metroResults.length;
        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: pl + cr + mt + _results.length,
          itemBuilder: (context, i) {
            if (i < pl) return _placeCard(_places[i]);
            if (i < pl + cr) return _cercaniasCard(_cerResults[i - pl]);
            if (i < pl + cr + mt) return _metroCard(_metroResults[i - pl - cr]);
            final s = _results[i - pl - cr - mt];
            return PinkCard(
              onTap: () => openStop(context, s),
              child: Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Rosa.principal,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.signpost_outlined, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, color: Rosa.texto)),
                      Text('Parada ${s.id}',
                          style: TextStyle(
                              fontSize: 12, color: Rosa.texto.withValues(alpha: 0.6))),
                      if (s.lines.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        LineChips(s.lines, max: 7),
                      ],
                    ],
                  ),
                ),
                const CircleButton(
                  icon: Icons.arrow_forward_rounded,
                  background: Rosa.oscuro,
                  foreground: Colors.white,
                  size: 40,
                ),
              ]),
            );
          },
        );
      }),
    );
  }
}
