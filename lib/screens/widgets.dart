import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme.dart';

/// Título grande en serif (Playfair Display), para un aire elegante.
class BigTitle extends StatelessWidget {
  final String text;
  final double size;
  final Color color;
  final TextAlign? textAlign;
  const BigTitle(this.text,
      {super.key, this.size = 32, this.color = Rosa.texto, this.textAlign});

  @override
  Widget build(BuildContext context) => Text(
        text,
        textAlign: textAlign,
        style: GoogleFonts.playfairDisplay(
          fontSize: size,
          fontWeight: FontWeight.w600,
          height: 1.1,
          letterSpacing: -size * 0.01,
          color: color,
        ),
      );
}

/// Botón redondo (negro, blanco o rosa) con un icono.
class CircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final Color background;
  final Color foreground;
  final double size;
  final String? tooltip;
  const CircleButton({
    super.key,
    required this.icon,
    this.onTap,
    this.background = Colors.white,
    this.foreground = Rosa.texto,
    this.size = 46,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: background,
      shape: const CircleBorder(),
      elevation: background == Colors.white ? 2 : 0,
      shadowColor: Colors.black26,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, color: foreground, size: size * 0.45),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// Pastilla con texto y flecha en círculo negro (el "Book a ride →" de Pilo).
class ArrowPill extends StatelessWidget {
  final String text;
  final String? subtitle;
  final VoidCallback? onTap;
  final Color background;
  const ArrowPill({
    super.key,
    required this.text,
    this.subtitle,
    this.onTap,
    this.background = Rosa.principal,
  });

  Color get _fg =>
      background == Colors.white || background == Rosa.claro ? Rosa.texto : Colors.white;

  @override
  Widget build(BuildContext context) => Material(
        color: background,
        borderRadius: BorderRadius.circular(40),
        child: InkWell(
          borderRadius: BorderRadius.circular(40),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 10, 8, 10),
            child: Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                            letterSpacing: -0.2,
                            color: _fg)),
                    if (subtitle != null)
                      Text(subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 12, color: _fg.withValues(alpha: 0.75))),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                    color: background == Rosa.principal ? Colors.white : Rosa.oscuro,
                    shape: BoxShape.circle),
                child: Icon(Icons.arrow_forward_rounded,
                    color: background == Rosa.principal ? Rosa.principal : Colors.white,
                    size: 20),
              ),
            ]),
          ),
        ),
      );
}

/// Pastilla oscura de estado ("● En directo").
class StatusPill extends StatelessWidget {
  final String text;
  final bool live;
  const StatusPill(this.text, {super.key, this.live = true});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Rosa.oscuro,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (live) const LiveDot(),
          if (live) const SizedBox(width: 8),
          Text(text,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.2)),
        ]),
      );
}

/// Etiqueta con el número de línea: pastilla negra (o rosa si está cerca).
class LineBadge extends StatelessWidget {
  final String line;
  final double height;
  final bool highlight;
  const LineBadge(this.line, {super.key, this.height = 40, this.highlight = false});

  @override
  Widget build(BuildContext context) {
    final isNight = line.toUpperCase().startsWith('N');
    return Container(
      height: height,
      constraints: BoxConstraints(minWidth: height),
      padding: EdgeInsets.symmetric(horizontal: height * 0.22),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: highlight ? Rosa.principal : Rosa.oscuro,
        borderRadius: BorderRadius.circular(height),
      ),
      child: Text(
        line,
        style: TextStyle(
          color: isNight && !highlight ? Rosa.claro : Colors.white,
          fontWeight: FontWeight.w600,
          fontSize: height * 0.4,
        ),
      ),
    );
  }
}

/// Fila de líneas de una parada.
class LineChips extends StatelessWidget {
  final List<String> lines;
  final int max;
  const LineChips(this.lines, {super.key, this.max = 8});

  @override
  Widget build(BuildContext context) {
    final shown = lines.take(max).toList();
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final l in shown) LineBadge(l, height: 24),
        if (lines.length > max)
          Container(
            height: 24,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Rosa.tarjeta,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Text('+${lines.length - max}',
                style: const TextStyle(
                    fontSize: 11, color: Rosa.texto, fontWeight: FontWeight.w600)),
          ),
      ],
    );
  }
}

/// Tarjeta blanca muy redondeada.
class PinkCard extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final EdgeInsets margin;
  final Color color;
  const PinkCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(16),
    this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) => Container(
        margin: margin,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(Rosa.radio),
          boxShadow: color == Colors.white ? Rosa.sombra : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(Rosa.radio),
            onTap: onTap,
            child: Padding(padding: padding, child: child),
          ),
        ),
      );
}

/// Marcador de parada: punto rosa con borde negro.
class StopMarker extends StatelessWidget {
  final bool selected;
  const StopMarker({super.key, this.selected = false});

  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: selected ? 1.35 : 1,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutBack,
        child: Container(
          margin: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: selected ? Rosa.oscuro : Rosa.principal,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: [
              BoxShadow(
                  blurRadius: selected ? 16 : 8,
                  offset: const Offset(0, 3),
                  color: (selected ? Rosa.oscuro : Rosa.principal).withValues(alpha: 0.45)),
            ],
          ),
          child: const Center(
            child: Icon(Icons.directions_bus_rounded, color: Colors.white, size: 17),
          ),
        ),
      );
}

/// "Usted está aquí": punto azul con un halo que late.
class PulsingMeMarker extends StatefulWidget {
  const PulsingMeMarker({super.key});

  @override
  State<PulsingMeMarker> createState() => _PulsingMeMarkerState();
}

class _PulsingMeMarkerState extends State<PulsingMeMarker>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))
        ..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const blue = Color(0xFF2F6BFF);
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = Curves.easeOut.transform(_c.value);
        return Stack(alignment: Alignment.center, children: [
          Container(
            width: 18 + 46 * t,
            height: 18 + 46 * t,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: blue.withValues(alpha: 0.35 * (1 - t)),
            ),
          ),
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: blue,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [BoxShadow(blurRadius: 6, color: blue.withValues(alpha: 0.4))],
            ),
          ),
        ]);
      },
    );
  }
}

/// Pin grande de la parada (como el pin de destino de Pilo).
class DestinationPin extends StatelessWidget {
  const DestinationPin({super.key});

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Rosa.principal,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(blurRadius: 12, color: Rosa.oscuro.withValues(alpha: 0.3)),
              ],
            ),
            child: const Icon(Icons.hail_rounded, color: Colors.white, size: 18),
          ),
          Container(width: 2.5, height: 12, color: Rosa.principal),
        ],
      );
}

/// Marcador de autobús: puntero que indica hacia dónde va, con una
/// etiqueta encima con la línea y los minutos que faltan.
class BusMarker extends StatelessWidget {
  final String line;
  final String minutes;
  final bool estimated;

  /// Dirección de la marcha en grados (0 = norte, 90 = este).
  final double? bearing;
  const BusMarker({
    super.key,
    required this.line,
    required this.minutes,
    this.estimated = false,
    this.bearing,
  });

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Etiqueta: línea + minutos
          Container(
            padding: const EdgeInsets.fromLTRB(3, 3, 8, 3),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(30),
              border: estimated
                  ? Border.all(color: Rosa.principal.withValues(alpha: 0.6), width: 1.2)
                  : null,
              boxShadow: [
                BoxShadow(blurRadius: 8, color: Rosa.oscuro.withValues(alpha: 0.22)),
              ],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              LineBadge(line, height: 20, highlight: true),
              const SizedBox(width: 5),
              Text(
                estimated ? '≈$minutes' : minutes,
                style: const TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w700, color: Rosa.texto),
              ),
            ]),
          ),
          const SizedBox(height: 3),
          // Puntero: círculo rosa con flecha que apunta hacia donde va
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: Rosa.principal,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2.5),
              boxShadow: [
                BoxShadow(blurRadius: 8, color: Rosa.principal.withValues(alpha: 0.55)),
              ],
            ),
            child: bearing == null
                ? const Icon(Icons.directions_bus_rounded, color: Colors.white, size: 16)
                : Transform.rotate(
                    angle: bearing! * 3.141592653589793 / 180,
                    child: const Icon(Icons.navigation_rounded,
                        color: Colors.white, size: 17),
                  ),
          ),
        ],
      );
}

/// Flecha pequeña para marcar el sentido del recorrido sobre la línea.
class RouteArrow extends StatelessWidget {
  final double bearing;
  const RouteArrow(this.bearing, {super.key});

  @override
  Widget build(BuildContext context) => Transform.rotate(
        angle: bearing * 3.141592653589793 / 180,
        child: Container(
          decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
          child: const Icon(Icons.keyboard_arrow_up_rounded,
              color: Rosa.principal, size: 16),
        ),
      );
}

/// Punto azul de "usted está aquí".
class MeMarker extends StatelessWidget {
  const MeMarker({super.key});

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: const Color(0xFF2F6BFF),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: [
            BoxShadow(
                blurRadius: 10,
                spreadRadius: 4,
                color: const Color(0xFF2F6BFF).withValues(alpha: 0.25)),
          ],
        ),
      );
}

/// Mapa base: OpenStreetMap, con color (parques en verde, agua en azul,
/// calles con nombre), más vivo y fácil de leer. Gratuito y sin clave.
TileLayer darkMapLayer() => TileLayer(
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      userAgentPackageName: 'es.busatiempo.app',
      maxNativeZoom: 19,
    );

/// Compatibilidad con el nombre anterior.
TileLayer osmLayer() => darkMapLayer();

/// Atribución obligatoria del mapa.
Widget osmAttribution() => const RichAttributionWidget(
      attributions: [
        TextSourceAttribution('© colaboradores de OpenStreetMap'),
      ],
    );

/// Puntito que "late": datos en directo.
class LiveDot extends StatefulWidget {
  final Color color;
  const LiveDot({super.key, this.color = Rosa.principal});

  @override
  State<LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<LiveDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: 0.25, end: 1.0).animate(_c),
        child: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
        ),
      );
}

/// Pantalla vacía (icono + texto + botón opcional).
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: const BoxDecoration(
                    color: Rosa.claro, shape: BoxShape.circle),
                child: Icon(icon, color: Rosa.principal, size: 28),
              ),
              const SizedBox(height: 16),
              BigTitle(title, size: 22),
              if (subtitle != null) ...[
                const SizedBox(height: 6),
                Text(subtitle!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Rosa.texto.withValues(alpha: 0.6))),
              ],
              if (action != null) ...[const SizedBox(height: 18), action!],
            ],
          ),
        ),
      );
}

/// Mensaje de error con botón de reintentar.
class ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const ErrorView(this.message, {super.key, required this.onRetry});

  @override
  Widget build(BuildContext context) => EmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se han podido cargar los datos',
        subtitle: message,
        action: SizedBox(
          width: 220,
          child: ArrowPill(text: 'Reintentar', onTap: onRetry),
        ),
      );
}

/// Barra superior antigua (la usan pantallas secundarias como el registro).
AppBar pinkAppBar({
  required Widget title,
  List<Widget>? actions,
  PreferredSizeWidget? bottom,
}) =>
    AppBar(
      title: title,
      actions: actions,
      bottom: bottom,
      foregroundColor: Rosa.texto,
      backgroundColor: Rosa.fondo,
      elevation: 0,
      scrolledUnderElevation: 0,
    );

/// Colores de las líneas de Metro de Madrid.
Color metroColor(String line) => switch (line.toUpperCase()) {
      '1' => const Color(0xFF30A3DC),
      '2' => const Color(0xFFE0292F),
      '3' => const Color(0xFFFFE114),
      '4' => const Color(0xFF943834),
      '5' => const Color(0xFF96BF0D),
      '6' => const Color(0xFF9A9999),
      '7' => const Color(0xFFFA8D00),
      '8' => const Color(0xFFE277AE),
      '9' => const Color(0xFF9B1C70),
      '10' => const Color(0xFF1D4A9A),
      '11' => const Color(0xFF00953B),
      '12' => const Color(0xFFA49A00),
      'R' => const Color(0xFF1D4A9A),
      _ => const Color(0xFF555555),
    };

/// Distintivo de línea de metro: cuadrado redondeado con el color oficial.
class MetroBadge extends StatelessWidget {
  final String line;
  final double size;
  const MetroBadge(this.line, {super.key, this.size = 30});

  @override
  Widget build(BuildContext context) {
    final c = metroColor(line);
    final dark = c.computeLuminance() > 0.55; // amarilla: texto oscuro
    return Container(
      height: size,
      constraints: BoxConstraints(minWidth: size),
      padding: EdgeInsets.symmetric(horizontal: size * 0.15),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Text(line,
          style: TextStyle(
            color: dark ? Rosa.oscuro : Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: size * 0.48,
          )),
    );
  }
}

/// Logotipo genérico de metro (rombo rojo con la "M") para el mapa.
class MetroMarker extends StatelessWidget {
  final bool selected;
  const MetroMarker({super.key, this.selected = false});

  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: selected ? 1.25 : 1,
        duration: const Duration(milliseconds: 200),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFFE0292F),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: [BoxShadow(blurRadius: 6, color: Rosa.oscuro.withValues(alpha: 0.3))],
          ),
          alignment: Alignment.center,
          child: const Text('M',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
        ),
      );
}

/// Colores de las líneas de Cercanías Madrid (los de Renfe).
Color cercaniasColor(String line) => switch (line.toUpperCase()) {
      'C1' => const Color(0xFF75B6E0),
      'C2' => const Color(0xFF00943D),
      'C3' || 'C3A' => const Color(0xFF952585),
      'C4' || 'C4A' || 'C4B' => const Color(0xFF2C2A86),
      'C5' => const Color(0xFFFECB00),
      'C7' => const Color(0xFFE5202A),
      'C8' || 'C8A' || 'C8B' => const Color(0xFF868584),
      'C9' => const Color(0xFF915419),
      'C10' => const Color(0xFFBCCF00),
      _ => const Color(0xFF555555),
    };

/// Distintivo de línea de Cercanías: píldora con el color de la línea.
class CercaniasBadge extends StatelessWidget {
  final String line;
  final double size;
  const CercaniasBadge(this.line, {super.key, this.size = 30});

  @override
  Widget build(BuildContext context) {
    final c = cercaniasColor(line);
    final dark = c.computeLuminance() > 0.55; // amarilla: texto oscuro
    return Container(
      height: size,
      constraints: BoxConstraints(minWidth: size * 1.3),
      padding: EdgeInsets.symmetric(horizontal: size * 0.22),
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(size / 2),
      ),
      // widthFactor: 1 → tan ancho como el texto (no ocupa toda la fila)
      child: Center(
        widthFactor: 1,
        child: Text(line,
            style: TextStyle(
              color: dark ? Rosa.oscuro : Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: size * 0.44,
            )),
      ),
    );
  }
}

/// Icono de estación de Cercanías para el mapa (círculo rojo con la "C").
class CercaniasMarker extends StatelessWidget {
  const CercaniasMarker({super.key});

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: const Color(0xFFD5001C),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2.5),
          boxShadow: [BoxShadow(blurRadius: 6, color: Rosa.oscuro.withValues(alpha: 0.3))],
        ),
        alignment: Alignment.center,
        child: const Text('C',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
      );
}
