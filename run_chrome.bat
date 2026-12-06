@echo off
REM Prueba la app en Chrome usando el servidor publicado en Cloudflare.
cd /d "%~dp0"
flutter run -d chrome --dart-define=API_BASE=https://bus-a-tiempo.busesatiempo.workers.dev/api
