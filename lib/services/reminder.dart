import 'package:flutter/foundation.dart' show kIsWeb;

import 'notification_service.dart';
import 'web_push.dart';

/// Recordatorio "hora de salir", en el móvil o (en la web) desde el servidor.
class Reminder {
  /// Llamar nada más tocar el botón: en la web, el permiso de notificaciones
  /// solo se puede pedir en ese momento.
  static Future<String>? beginPermission() =>
      kIsWeb ? WebPush.instance.beginPermission() : null;

  /// Devuelve el texto para el usuario.
  static Future<String> schedule(DateTime at, String title, String body,
      {Future<String>? permission}) async {
    final n = DateTime.now();
    final sameDay = at.year == n.year && at.month == n.month && at.day == n.day;
    final hh = '${sameDay ? '' : 'el ${at.day}/${at.month} '}'
        'a las ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    if (kIsWeb) {
      final r = await WebPush.instance
          .remind(at, title, body, permission ?? Future.value('granted'));
      return r == 'ok' ? 'Le avisaremos $hh para que salga.' : r;
    }
    final ok = await NotificationService.instance.scheduleReminder(at, title, body);
    return ok
        ? 'Le avisaremos $hh para que salga.'
        : 'Esa hora ya ha pasado: salga ya.';
  }
}
