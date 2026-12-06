import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../api/geocode_api.dart';
import '../theme.dart';
import 'widgets.dart';

/// Pantalla para elegir un lugar: "Mi ubicación" o buscar una dirección.
class PlacePicker extends StatefulWidget {
  final String title;
  final bool allowMyLocation;
  const PlacePicker({super.key, required this.title, this.allowMyLocation = true});

  @override
  State<PlacePicker> createState() => _PlacePickerState();
}

class _PlacePickerState extends State<PlacePicker> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<Place> _results = [];
  bool _loading = false;
  bool _locating = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    setState(() {});
    if (v.trim().length < 3) {
      setState(() => _results = []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 600), () => _search(v));
  }

  Future<void> _search(String q) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await GeocodeApi.search(q);
      if (!mounted || _controller.text != q) return;
      setState(() {
        _results = r;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se ha podido buscar la dirección. Compruebe la conexión.';
        _loading = false;
      });
    }
  }

  Future<void> _useMyLocation() async {
    setState(() => _locating = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        throw Exception();
      }
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)),
      );
      if (!mounted) return;
      Navigator.pop(context, Place('Mi ubicación', '', LatLng(p.latitude, p.longitude)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _locating = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('No se ha podido obtener su ubicación.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Rosa.fondo,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Row(children: [
                CircleButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: 'Atrás',
                  onTap: () => Navigator.pop(context),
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
                      const Icon(Icons.search_rounded),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _controller,
                          autofocus: true,
                          cursorColor: Rosa.principal,
                          decoration: InputDecoration(
                            hintText: widget.title,
                            border: InputBorder.none,
                            isDense: true,
                          ),
                          onChanged: _onChanged,
                          onSubmitted: _search,
                        ),
                      ),
                    ]),
                  ),
                ),
              ]),
            ),
            if (widget.allowMyLocation)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: ArrowPill(
                  text: _locating ? 'Obteniendo ubicación…' : 'Usar mi ubicación',
                  subtitle: 'Punto de partida según el GPS',
                  background: Colors.white,
                  onTap: _locating ? null : _useMyLocation,
                ),
              ),
            Expanded(child: _list()),
          ],
        ),
      ),
    );
  }

  Widget _list() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: Rosa.principal));
    }
    if (_error != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)));
    }
    if (_controller.text.trim().length < 3) {
      return const Padding(
        padding: EdgeInsets.all(22),
        child: Text('Escriba una calle, un número o un lugar de Madrid '
            '(por ejemplo, "Calle Alcalá 100", "Estación de Atocha" o "Retiro").'),
      );
    }
    if (_results.isEmpty) {
      return const EmptyState(
        icon: Icons.location_searching_rounded,
        title: 'Sin resultados',
        subtitle: 'Pruebe con otra forma de escribir la dirección.',
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(top: 6, bottom: 20),
      itemCount: _results.length + 1,
      itemBuilder: (context, i) {
        if (i == _results.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Direcciones: © colaboradores de OpenStreetMap (Nominatim)',
                style: TextStyle(fontSize: 11, color: Colors.black45)),
          );
        }
        final p = _results[i];
        return PinkCard(
          onTap: () => Navigator.pop(context, p),
          child: Row(children: [
            const Icon(Icons.place_outlined, color: Rosa.principal),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (p.detail.isNotEmpty)
                    Text(p.detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12, color: Rosa.texto.withValues(alpha: 0.55))),
                ],
              ),
            ),
          ]),
        );
      },
    );
  }
}
