import 'package:flutter/material.dart';

/// Paleta elegante en rosa: rosa empolvado como acento, ciruela oscuro
/// para el texto y los elementos fuertes, y fondos blancos cálidos.
class Rosa {
  static const principal = Color(0xFFC9487A); // rosa empolvado (acento)
  static const oscuro = Color(0xFF2B1D24); // ciruela muy oscuro
  static const carbon = Color(0xFF3A2A32);
  static const claro = Color(0xFFF3D9E3); // rosa muy suave
  static const fondo = Color(0xFFFBF7F8); // blanco cálido
  static const tarjeta = Color(0xFFF2E8EC); // gris rosado
  static const texto = Color(0xFF2B1D24);

  /// Color del texto encima del rosa.
  static const sobrePrincipal = Colors.white;

  static const degradado = LinearGradient(
    colors: [Color(0xFFDB7FA2), Color(0xFFC9487A)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const radio = 26.0;

  static List<BoxShadow> sombra = [
    BoxShadow(
      color: oscuro.withValues(alpha: 0.06),
      blurRadius: 22,
      offset: const Offset(0, 8),
    ),
  ];
}
