import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../theme.dart';

/// Notificaciones del sistema (Android / iOS).
///
/// Hay dos tipos:
///  · "Seguimiento": notificación fija que se actualiza con los minutos que
///    faltan. En Android va dentro de un servicio en primer plano, que mantiene
///    la app funcionando aunque se cierre o se bloquee el móvil.
///  · "Llegada": aviso fuerte (sonido + vibración) cuando el bus está a 3 min.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  /// En la web no hay notificaciones del sistema.
  bool get supported => !kIsWeb;

  bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Identificadores fijos de las notificaciones.
  static const trackingId = 4501;
  static const alertId = 4502;
  static const reminderId = 4503;

  Future<void> init() async {
    if (!supported || _ready) return;
    tzdata.initializeTimeZones();
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(
        // El permiso se pide cuando el usuario activa su primer aviso.
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );
    await _plugin.initialize(settings);
    _ready = true;
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  IOSFlutterLocalNotificationsPlugin? get _ios =>
      _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();

  /// Pide los permisos necesarios. Devuelve si se pueden mostrar notificaciones.
  Future<bool> requestPermission() async {
    if (!supported) return false;
    await init();
    if (_isAndroid) {
      final ok = await _android?.requestNotificationsPermission() ?? true;
      // Permiso de alarmas exactas (si el sistema lo exige y no lo tiene).
      try {
        final canExact = await _android?.canScheduleExactNotifications() ?? true;
        if (!canExact) await _android?.requestExactAlarmsPermission();
      } catch (_) {}
      return ok;
    }
    if (_isIOS) {
      return await _ios?.requestPermissions(alert: true, sound: true, badge: false) ??
          false;
    }
    return true;
  }

  // ───────────────────────── estilos ─────────────────────────

  /// Aviso de llegada: máxima prioridad, suena y vibra.
  NotificationDetails get _alertDetails => const NotificationDetails(
        android: AndroidNotificationDetails(
          'llegadas_bus',
          'Llegada de autobuses',
          channelDescription:
              'Aviso cuando el autobús que sigue está a punto de llegar a la parada',
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.alarm,
          color: Rosa.principal,
          playSound: true,
          enableVibration: true,
          visibility: NotificationVisibility.public,
          ticker: 'Su autobús está llegando',
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentSound: true,
          presentBanner: true,
          interruptionLevel: InterruptionLevel.timeSensitive,
        ),
      );

  /// Seguimiento: notificación fija y silenciosa que se va actualizando.
  AndroidNotificationDetails get _trackingAndroid => const AndroidNotificationDetails(
        'seguimiento_bus',
        'Seguimiento del autobús',
        channelDescription: 'Minutos que faltan para que llegue el autobús que sigue',
        importance: Importance.low,
        priority: Priority.low,
        ongoing: true,
        autoCancel: false,
        onlyAlertOnce: true,
        showWhen: false,
        playSound: false,
        enableVibration: false,
        color: Rosa.principal,
        category: AndroidNotificationCategory.status,
        visibility: NotificationVisibility.public,
      );

  NotificationDetails get _trackingDetails => NotificationDetails(
        android: _trackingAndroid,
        iOS: const DarwinNotificationDetails(
          presentAlert: false,
          presentSound: false,
          presentBanner: false,
          presentList: true,
        ),
      );

  // ───────────────────────── seguimiento ─────────────────────────

  bool _foreground = false;

  /// Empieza el seguimiento: en Android arranca un servicio en primer plano
  /// para que la app siga actualizando aunque esté cerrada.
  Future<void> startTracking(String title, String body) async {
    if (!supported) return;
    await init();
    if (_isAndroid && !_foreground) {
      try {
        await _android?.startForegroundService(
          trackingId,
          title,
          body,
          notificationDetails: _trackingAndroid,
          foregroundServiceTypes: {
            AndroidServiceForegroundType.foregroundServiceTypeSpecialUse,
          },
        );
        _foreground = true;
        return;
      } catch (_) {
        // Si el servicio no se puede iniciar, mostramos la notificación normal.
      }
    }
    await _plugin.show(trackingId, title, body, _trackingDetails);
  }

  /// Actualiza el texto del seguimiento (mismo id = misma notificación).
  Future<void> updateTracking(String title, String body) async {
    if (!supported) return;
    await init();
    await _plugin.show(trackingId, title, body, _trackingDetails);
  }

  Future<void> stopTracking() async {
    if (!supported) return;
    await init();
    if (_isAndroid && _foreground) {
      try {
        await _android?.stopForegroundService();
      } catch (_) {}
      _foreground = false;
    }
    await _plugin.cancel(trackingId);
  }

  // ───────────────────────── avisos ─────────────────────────

  /// Aviso de llegada ahora mismo.
  Future<void> showAlert(String title, String body) async {
    if (!supported) return;
    await init();
    await _plugin.show(alertId, title, body, _alertDetails);
  }

  /// Programa el aviso de llegada para una hora concreta (respaldo por si el
  /// sistema cierra la app). Usa alarma exacta si el móvil lo permite.
  Future<void> scheduleAlert(DateTime when, String title, String body) async {
    if (!supported) return;
    await init();
    await _plugin.cancel(alertId);
    if (when.isBefore(DateTime.now().add(const Duration(seconds: 5)))) return;
    var mode = AndroidScheduleMode.alarmClock;
    if (_isAndroid) {
      final canExact = await _android?.canScheduleExactNotifications() ?? false;
      if (!canExact) mode = AndroidScheduleMode.inexactAllowWhileIdle;
    }
    await _plugin.zonedSchedule(
      alertId,
      title,
      body,
      tz.TZDateTime.from(when.toUtc(), tz.UTC),
      _alertDetails,
      androidScheduleMode: mode,
    );
  }

  /// Recordatorio de "hora de salir" a una hora concreta.
  Future<bool> scheduleReminder(DateTime when, String title, String body) async {
    if (!supported) return false;
    await init();
    await requestPermission();
    await _plugin.cancel(reminderId);
    if (when.isBefore(DateTime.now().add(const Duration(seconds: 5)))) return false;
    var mode = AndroidScheduleMode.alarmClock;
    if (_isAndroid) {
      final canExact = await _android?.canScheduleExactNotifications() ?? false;
      if (!canExact) mode = AndroidScheduleMode.inexactAllowWhileIdle;
    }
    await _plugin.zonedSchedule(
      reminderId,
      title,
      body,
      tz.TZDateTime.from(when.toUtc(), tz.UTC),
      _alertDetails,
      androidScheduleMode: mode,
    );
    return true;
  }

  Future<void> cancelReminder() async {
    if (!supported) return;
    await init();
    await _plugin.cancel(reminderId);
  }

  /// Estado de los permisos, para la prueba de Ajustes.
  Future<String> diagnose() async {
    if (!supported) return 'En el navegador no hay notificaciones del sistema.';
    await init();
    if (_isAndroid) {
      final on = await _android?.areNotificationsEnabled() ?? false;
      final exact = await _android?.canScheduleExactNotifications() ?? false;
      return 'Notificaciones: ${on ? 'permitidas' : 'BLOQUEADAS'} · '
          'Alarmas exactas: ${exact ? 'permitidas' : 'NO permitidas'}';
    }
    return 'Notificaciones configuradas.';
  }

  /// Prueba: un aviso ahora y otro programado dentro de [seconds] segundos
  /// (para comprobarlo con la app cerrada o el móvil bloqueado).
  Future<void> testAlerts({int seconds = 30}) async {
    if (!supported) return;
    await requestPermission();
    await showAlert('Prueba de aviso', 'Así le llegará el aviso del autobús.');
    final when = DateTime.now().add(Duration(seconds: seconds));
    var mode = AndroidScheduleMode.alarmClock;
    if (_isAndroid) {
      final canExact = await _android?.canScheduleExactNotifications() ?? false;
      if (!canExact) mode = AndroidScheduleMode.inexactAllowWhileIdle;
    }
    await _plugin.zonedSchedule(
      alertId + 1,
      'Prueba con la app cerrada',
      'Si ve esto, los avisos funcionan aunque la app no esté abierta.',
      tz.TZDateTime.from(when.toUtc(), tz.UTC),
      _alertDetails,
      androidScheduleMode: mode,
    );
  }

  Future<void> cancelAlert() async {
    if (!supported || !_ready) return;
    await _plugin.cancel(alertId);
  }
}

/// Aviso de permiso denegado.
void showNotificationsDeniedHint(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
    content: Text('Las notificaciones están desactivadas. Actívelas en los '
        'ajustes del teléfono para recibir avisos de llegada.'),
  ));
}
