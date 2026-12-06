/// Dirección del servidor propio (Cloudflare) que usa la versión web.
///
/// Por defecto es la misma web ("/api"). Para probar la web en el PC
/// contra el servidor publicado:
///   flutter run -d chrome --dart-define=API_BASE=https://bus-a-tiempo.SU-USUARIO.workers.dev/api
const String apiBase = String.fromEnvironment('API_BASE', defaultValue: '/api');
