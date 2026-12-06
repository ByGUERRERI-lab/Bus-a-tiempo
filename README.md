# 🚌 Bus a Tiempo — EMT Madrid en tiempo real

App Flutter (Android + iOS) que te dice **a qué hora exacta pasa el bus por tu parada**, con datos en directo de la API oficial de EMT Madrid (MobilityLabs).

## Qué hace
- **Llegadas en directo**: minutos que faltan + hora exacta (“3 min · a las 10:14”), con cuenta atrás cada segundo y actualización automática cada 20 s.
- **Mapa de buses**: ves dónde va cada autobús que se acerca a tu parada (posición GPS real).
- **Paradas cercanas**: usa tu ubicación; mantén pulsado el mapa para buscar en otra zona.
- **Favoritas**: guárdalas con ⭐, reordénalas arrastrando, bórralas deslizando.
- **Buscar por número** de parada (el que viene en el poste).

## Puesta en marcha (5 minutos)

1. **Crea tu cuenta gratis** en https://mobilitylabs.emtmadrid.es (regístrate y activa el email).
2. Copia `lib/config/emt_keys.example.dart` como `lib/config/emt_keys.dart` (puedes dejarlo vacío o poner tus claves; este archivo no se sube a GitHub).
3. En la carpeta del proyecto ejecuta:
   ```bash
   flutter pub get
   flutter run
   ```
   Los permisos de Internet y ubicación ya están puestos.
4. En la app ve a **Ajustes**, mete tu email y contraseña de MobilityLabs y pulsa **Guardar y probar**.

> iOS: necesitas un Mac con Xcode para compilarlo. En Android basta con Android Studio o un móvil con depuración USB.

## Estructura
```
lib/
  main.dart                 → arranque y tema
  models.dart               → BusStop, Arrival
  api/emt_api.dart          → login, llegadas y paradas cercanas (con renovación de token)
  services/
    credentials_store.dart  → credenciales cifradas (flutter_secure_storage)
    favorites_store.dart    → favoritas (shared_preferences)
  screens/
    home_screen.dart        → barra inferior + búsqueda
    nearby_tab.dart         → mapa y lista de paradas cercanas
    favorites_tab.dart      → favoritas
    stop_screen.dart        → llegadas en directo + mapa de buses
    settings_screen.dart    → cuenta de MobilityLabs
lib/theme.dart              → colores rosas de la app
```

## Endpoints de EMT que usa
| Qué | Método | Ruta |
|---|---|---|
| Login | GET | `/v1/mobilitylabs/user/login/` (cabeceras `email` + `password`, o `X-ClientId` + `passKey`) |
| Llegadas a parada | POST | `/v2/transport/busemtmad/stops/{id}/arrives/` |
| Paradas cercanas | GET | `/v2/transport/busemtmad/stops/arroundxy/{lon}/{lat}/{radio}/` |

`estimateArrive` viene en segundos; `999999` significa que el bus está a más de 20 min.

## Notas
- La cuenta gratuita tiene un límite diario de peticiones; con la app abierta en una parada se hace 1 petición cada 20 s.
- El mapa usa OpenStreetMap (gratis, sin clave).
- No es una app oficial de EMT.
