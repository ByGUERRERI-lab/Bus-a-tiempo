import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/web_api.dart';
import 'arrival_watcher.dart';
import 'web_push_stub.dart' if (dart.library.js_interop) 'web_push_web.dart';

/// Avisos con la app cerrada en la versión web (iPhone incluido):
/// el servidor sigue el bus y manda una notificación push a los 3 minutos.
class WebPush {
  WebPush._();
  static final WebPush instance = WebPush._();

  String? _lastSubscription;

  /// Pide permiso. Hay que llamarlo NADA MÁS tocar el botón (antes de
  /// cualquier espera), porque Safari solo lo permite en ese momento.
  Future<String> beginPermission() {
    if (!pushSupported()) return Future.value('unsupported');
    return pushRequestPermission();
  }

  /// Registra el seguimiento en el servidor. Devuelve el texto para el usuario.
  Future<String> watch(WatchTarget t, Future<String> permission) async {
    if (!pushSupported()) {
      if (pushIsIOS() && !pushStandalone()) {
        return 'Para recibir el aviso con la app cerrada, añádala a la pantalla '
            'de inicio (Compartir → Añadir a pantalla de inicio) y ábrala desde ahí.';
      }
      return 'Este navegador no admite avisos con la app cerrada. '
          'Mantenga la página abierta y le avisaremos ${ArrivalWatcher.whenText(t)}.';
    }
    final perm = await permission;
    if (perm != 'granted') {
      return 'Las notificaciones están bloqueadas. Actívelas en Ajustes → '
          'Notificaciones → Bus a Tiempo para recibir el aviso.';
    }
    try {
      final keyRes = await http.get(Uri.parse('$apiBase/push/key'));
      final key = (jsonDecode(keyRes.body) as Map)['key'] as String;
      final sub = await pushSubscribe(key);
      _lastSubscription = sub;
      final res = await http.post(
        Uri.parse('$apiBase/watch'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'subscription': jsonDecode(sub),
          'target': {
            'kind': t.isMetro ? 'metro' : 'bus',
            'stopId': t.stopId,
            'codes': t.metroStation?.codes ?? const <String>[],
            'line': t.line,
            'busId': t.busId,
            'destination': t.destination,
            'stopName': t.stopName,
            'eta': t.eta.millisecondsSinceEpoch,
            'alert': ArrivalWatcher.alertFor(t),
            'walk': t.walkSeconds,
          },
        }),
      );
      if (res.statusCode != 200) throw Exception(res.body);
      return 'Siguiendo la línea ${t.line}. Le avisaremos ${ArrivalWatcher.whenText(t)} '
          'aunque cierre la aplicación.';
    } catch (_) {
      return 'No se ha podido activar el aviso con la app cerrada. '
          'Mantenga la página abierta y le avisaremos ${ArrivalWatcher.whenText(t)}.';
    }
  }

  /// Prueba: el servidor manda un aviso ahora y otro a los 30 segundos.
  Future<String> test(Future<String> permission) async {
    if (!pushSupported()) {
      return pushIsIOS() && !pushStandalone()
          ? 'Primero añada la app a la pantalla de inicio (Compartir → Añadir a '
              'pantalla de inicio) y ábrala desde ese icono.'
          : 'Este navegador no admite notificaciones push.';
    }
    if (await permission != 'granted') {
      return 'Las notificaciones están bloqueadas para esta app.';
    }
    try {
      final keyRes = await http.get(Uri.parse('$apiBase/push/key'));
      final key = (jsonDecode(keyRes.body) as Map)['key'] as String;
      final sub = await pushSubscribe(key);
      final res = await http.post(
        Uri.parse('$apiBase/push/test'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'subscription': jsonDecode(sub)}),
      );
      if (res.statusCode != 200) return 'El servidor no ha podido enviar la prueba (${res.body}).';
      return 'Prueba enviada. Cierre la app: en 30 segundos llegará otro aviso.';
    } catch (e) {
      return 'No se ha podido enviar la prueba: $e';
    }
  }

  /// Recordatorio de "hora de salir": el servidor lo manda a esa hora.
  Future<String> remind(
      DateTime at, String title, String body, Future<String> permission) async {
    if (!pushSupported()) {
      return pushIsIOS() && !pushStandalone()
          ? 'Para recibir el recordatorio, añada la app a la pantalla de inicio '
              'y ábrala desde ese icono.'
          : 'Este navegador no admite recordatorios con la app cerrada.';
    }
    if (await permission != 'granted') {
      return 'Las notificaciones están bloqueadas para esta app.';
    }
    try {
      final keyRes = await http.get(Uri.parse('$apiBase/push/key'));
      final key = (jsonDecode(keyRes.body) as Map)['key'] as String;
      final sub = await pushSubscribe(key);
      final res = await http.post(
        Uri.parse('$apiBase/remind'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'subscription': jsonDecode(sub),
          'at': at.millisecondsSinceEpoch,
          'title': title,
          'body': body,
        }),
      );
      if (res.statusCode != 200) throw Exception(res.body);
      return 'ok';
    } catch (_) {
      return 'No se ha podido programar el recordatorio.';
    }
  }

  /// Cancela el seguimiento en el servidor.
  Future<void> cancel() async {
    final sub = _lastSubscription;
    if (sub == null) return;
    try {
      await http.delete(
        Uri.parse('$apiBase/watch'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'subscription': jsonDecode(sub)}),
      );
    } catch (_) {}
  }
}
