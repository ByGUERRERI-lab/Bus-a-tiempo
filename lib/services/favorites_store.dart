import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';

/// Paradas favoritas guardadas en el móvil.
class FavoritesStore extends ChangeNotifier {
  FavoritesStore._();
  static final FavoritesStore instance = FavoritesStore._();

  static const _key = 'favorite_stops';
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

  bool isFavorite(String stopId) => _items.any((s) => s.id == stopId);

  Future<void> toggle(BusStop stop) async {
    if (isFavorite(stop.id)) {
      _items.removeWhere((s) => s.id == stop.id);
    } else {
      _items.add(stop);
    }
    await _persist();
  }

  /// Actualiza los datos guardados de una favorita (sin cambiar su posición).
  Future<void> update(BusStop stop) async {
    final i = _items.indexWhere((s) => s.id == stop.id);
    if (i == -1) return;
    _items[i] = stop;
    await _persist();
  }

  Future<void> reorder(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex--;
    final s = _items.removeAt(oldIndex);
    _items.insert(newIndex, s);
    await _persist();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(_items.map((s) => s.toJson()).toList()));
    notifyListeners();
  }
}
