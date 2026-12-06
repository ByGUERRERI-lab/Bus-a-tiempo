import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/geocode_api.dart';

/// Preferencias del usuario: casa, universidad, cuándo avisar y si ya vio la guía.
class PrefsStore extends ChangeNotifier {
  PrefsStore._();
  static final PrefsStore instance = PrefsStore._();

  static const _kHome = 'pref_home';
  static const _kWork = 'pref_work';
  static const _kAlert = 'pref_alert_min';
  static const _kWalk = 'pref_add_walk';
  static const _kOnboarded = 'pref_onboarded_v1';

  Place? home;
  Place? work;

  /// Minutos de antelación del aviso (1, 3, 5 o 10).
  int alertMinutes = 3;

  /// Sumar al aviso lo que se tarda andando hasta la parada.
  bool addWalk = false;

  bool onboarded = false;

  /// Texto corto para mensajes: "3 minutos", "1 minuto".
  String get alertText => alertMinutes == 1 ? '1 minuto' : '$alertMinutes minutos';

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    home = _decode(p.getString(_kHome));
    work = _decode(p.getString(_kWork));
    alertMinutes = p.getInt(_kAlert) ?? 3;
    addWalk = p.getBool(_kWalk) ?? false;
    onboarded = p.getBool(_kOnboarded) ?? false;
  }

  Future<void> setHome(Place? v) async {
    home = v;
    await _save(_kHome, v);
  }

  Future<void> setWork(Place? v) async {
    work = v;
    await _save(_kWork, v);
  }

  Future<void> setAlertMinutes(int v) async {
    alertMinutes = v;
    notifyListeners();
    (await SharedPreferences.getInstance()).setInt(_kAlert, v);
  }

  Future<void> setAddWalk(bool v) async {
    addWalk = v;
    notifyListeners();
    (await SharedPreferences.getInstance()).setBool(_kWalk, v);
  }

  Future<void> setOnboarded(bool v) async {
    onboarded = v;
    notifyListeners();
    (await SharedPreferences.getInstance()).setBool(_kOnboarded, v);
  }

  Future<void> _save(String key, Place? v) async {
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    if (v == null) {
      await p.remove(key);
    } else {
      await p.setString(
          key,
          jsonEncode({
            'name': v.name,
            'detail': v.detail,
            'lat': v.position.latitude,
            'lon': v.position.longitude,
          }));
    }
  }

  static Place? _decode(String? s) {
    if (s == null) return null;
    try {
      final m = jsonDecode(s) as Map<String, dynamic>;
      return Place(m['name'] as String, (m['detail'] ?? '') as String,
          LatLng((m['lat'] as num).toDouble(), (m['lon'] as num).toDouble()));
    } catch (_) {
      return null;
    }
  }
}
