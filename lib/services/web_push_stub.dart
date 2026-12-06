/// Fuera de la web no hay notificaciones push del navegador.
bool pushSupported() => false;
bool pushStandalone() => false;
bool pushIsIOS() => false;
Future<String> pushRequestPermission() async => 'unsupported';
Future<String> pushSubscribe(String vapidKey) async => '';
