/// Plantilla de credenciales de EMT MobilityLabs.
///
/// Copia este archivo como `emt_keys.dart` (en esta misma carpeta) y
/// rellena UNA de las dos opciones. `emt_keys.dart` está en .gitignore,
/// así que tus claves no se suben a GitHub.
class EmtKeys {
  // Opción A: credenciales de aplicación (recomendada)
  static const clientId = ''; // X-ClientId
  static const passKey = ''; // passKey

  // Opción B: email y contraseña de MobilityLabs
  static const email = '';
  static const password = '';

  static bool get hasClientKey => clientId.isNotEmpty && passKey.isNotEmpty;
  static bool get hasEmail => email.isNotEmpty && password.isNotEmpty;
  static bool get configured => hasClientKey || hasEmail;
}
