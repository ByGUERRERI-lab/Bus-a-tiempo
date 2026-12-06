import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';

/// Últimas paradas consultadas (las más recientes primero).
class RecentsStore extends ChangeNotifier {
  RecentsStore._();
  static final RecentsStore instance = RecentsStore._();

  static const _key = 'recent_stops';
  static const _max = 8;
  final List<BusStop> _items = [];
  List<BusStop> get items => List.unmodifiable(_items);

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    _items.clear();
    if (raw != null) {
      final list = jsonDecode(raw) as List;
      _items.addAll(list.map((e) => BusStop.fromJson(e as Map<String, dynamic>)));
    }
    notifyListeners();
  }

  /// Añade (o sube al principio) una parada consultada.
  Future<void> add(BusStop stop) async {
    final old = _items.where((s) => s.id == stop.id).firstOrNull;
    _items.removeWhere((s) => s.id == stop.id);
    // Si la nueva no trae nombre real, conservamos el que ya teníamos.
    final keep = old != null && stop.name.startsWith('Parada ') ? old : stop;
    _items.insert(0, keep);
    if (_items.length > _max) _items.removeRange(_max, _items.length);
    await _persist();
  }

  /// Actualiza el nombre/datos de una parada ya guardada.
  Future<void> update(BusStop stop) async {
    final i = _items.indexWhere((s) => s.id == stop.id);
    if (i == -1) return;
    _items[i] = stop;
    await _persist();
  }

  Future<void> clear() async {
    _items.clear();
    await _persist();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(_items.map((s) => s.toJson()).toList()));
    notifyListeners();
  }
}
