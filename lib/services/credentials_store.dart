import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../config/emt_keys.dart';

/// Cómo te identificas en MobilityLabs.
enum AuthMode { emailPassword, clientKey }

class Credentials {
  final AuthMode mode;
  final String user; // email o X-ClientId
  final String secret; // contraseña o passKey

  const Credentials(this.mode, this.user, this.secret);

  Map<String, String> get loginHeaders => mode == AuthMode.clientKey
      ? {'X-ClientId': user, 'passKey': secret}
      : {'email': user, 'password': secret};
}

/// Guarda las credenciales cifradas en el móvil (Keychain / Keystore).
class CredentialsStore {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  /// Credenciales integradas en la app (las del desarrollador).
  static Credentials? get builtIn {
    // En la web las claves NO van dentro de la página: las tiene el servidor.
    if (kIsWeb) return null;
    if (EmtKeys.hasClientKey) {
      return const Credentials(AuthMode.clientKey, EmtKeys.clientId, EmtKeys.passKey);
    }
    if (EmtKeys.hasEmail) {
      return const Credentials(AuthMode.emailPassword, EmtKeys.email, EmtKeys.password);
    }
    return null;
  }

  /// Primero las integradas en la app (emt_keys.dart);
  /// si no hay, las que se hubieran guardado antes en el dispositivo.
  static Future<Credentials?> load() async {
    return builtIn ?? await _loadSaved();
  }

  static Future<Credentials?> _loadSaved() async {
    final mode = await _storage.read(key: 'mode');
    final user = await _storage.read(key: 'user');
    final secret = await _storage.read(key: 'secret');
    if (user == null || secret == null || user.isEmpty || secret.isEmpty) {
      return null;
    }
    return Credentials(
      mode == 'clientKey' ? AuthMode.clientKey : AuthMode.emailPassword,
      user,
      secret,
    );
  }

  /// Nombre que se muestra en el perfil.
  static Future<String?> profileName() => _storage.read(key: 'name');
  static Future<void> setProfileName(String name) =>
      _storage.write(key: 'name', value: name);

  /// Fecha en la que se inició sesión.
  static Future<DateTime?> since() async =>
      DateTime.tryParse(await _storage.read(key: 'since') ?? '');
  static Future<void> markSince() =>
      _storage.write(key: 'since', value: DateTime.now().toIso8601String());

  /// ¿El usuario tiene una cuenta guardada en este dispositivo?
  static Future<bool> hasSaved() async => await _loadSaved() != null;

  /// Usuario (email o ClientId) de la cuenta guardada, sin la contraseña.
  static Future<String?> savedUser() async => (await _loadSaved())?.user;

  /// Borra la cuenta guardada de este dispositivo.
  static Future<void> clear() async {
    await _storage.delete(key: 'name');
    await _storage.delete(key: 'since');
    await _storage.delete(key: 'mode');
    await _storage.delete(key: 'user');
    await _storage.delete(key: 'secret');
  }

  static Future<void> save(Credentials c) async {
    await _storage.write(
        key: 'mode', value: c.mode == AuthMode.clientKey ? 'clientKey' : 'email');
    await _storage.write(key: 'user', value: c.user);
    await _storage.write(key: 'secret', value: c.secret);
  }
}
