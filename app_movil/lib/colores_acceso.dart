import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Colores de la pantalla de acceso. Salen de la paleta de la landing
/// (`RemotLAB-public/sitio/app/globals.css`) y de la maqueta aprobada
/// (`maqueta-login.html`); viven aparte de la clase `C` porque solo los usa
/// esta pantalla y el resto de la app no debe moverse con ellos.
///
/// Acento (botón redondo y casilla marcada): `#00B4D8` tiene la luminancia
/// justo en medio y no llega a 3:1 contra nada claro (2,4:1 sobre el papel),
/// así que en claro van en teal profundo `#006B7C` (5,1:1 sobre la olita de
/// abajo). En oscuro el turquesa sí separa del fondo (6,3:1) y se queda.
class ColoresAcceso {
  final Color fondo;

  /// Extremos del degradado de la ola de arriba. En claro son iguales y la
  /// ola es plana: el extremo oscuro que tenía dejaba el texto en 3,6:1.
  final Color olaArribaDe;
  final Color olaArribaA;
  final Color filo;
  final Color cuerpo;
  final Color texto;
  final Color texto2;
  final Color campo;
  final Color borde;
  final Color accion;
  final Color sobreAccion;
  final Color sombraBoton;
  final Color enlace;
  final Color avisoFondo;
  final Color avisoFilo;
  final Color avisoTexto;

  /// Iconos del sistema sobre la ola de arriba: oscuros en claro y claros en
  /// oscuro. Android lee `statusBarIconBrightness` e iOS `statusBarBrightness`,
  /// y van al revés.
  final SystemUiOverlayStyle barras;

  const ColoresAcceso({
    required this.fondo,
    required this.olaArribaDe,
    required this.olaArribaA,
    required this.filo,
    required this.cuerpo,
    required this.texto,
    required this.texto2,
    required this.campo,
    required this.borde,
    required this.accion,
    required this.sobreAccion,
    required this.sombraBoton,
    required this.enlace,
    required this.avisoFondo,
    required this.avisoFilo,
    required this.avisoTexto,
    required this.barras,
  });

  static const claro = ColoresAcceso(
    fondo: Color(0xFFFCFCF9),
    olaArribaDe: Color(0xFF00B4D8),
    olaArribaA: Color(0xFF00B4D8),
    filo: Color(0xFF00B4D8),
    cuerpo: Color(0xFFD3EFED),
    texto: Color(0xFF0B2026),
    texto2: Color(0xFF476167),
    campo: Color(0xFFFFFFFF),
    borde: Color.fromRGBO(11, 32, 38, 0.13),
    accion: Color(0xFF006B7C),
    sobreAccion: Color(0xFFFCFCF9),
    sombraBoton: Color.fromRGBO(11, 32, 38, 0.16),
    enlace: Color(0xFF006B7C),
    avisoFondo: Color.fromRGBO(255, 107, 107, 0.10),
    avisoFilo: Color(0xFFFF6B6B),
    avisoTexto: Color(0xFFA93642),
    barras: SystemUiOverlayStyle(
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
    ),
  );

  static const oscuro = ColoresAcceso(
    fondo: Color(0xFF071317),
    olaArribaDe: Color(0xFF0D6A80),
    olaArribaA: Color(0xFF07323F),
    filo: Color(0xFF0D6A80),
    cuerpo: Color(0xFF12272E),
    texto: Color(0xFFE7EEF0),
    texto2: Color(0xFF9FB3B8),
    campo: Color(0xFF0E1F25),
    borde: Color.fromRGBO(231, 238, 240, 0.13),
    accion: Color(0xFF00B4D8),
    sobreAccion: Color(0xFF0B2026),
    sombraBoton: Color.fromRGBO(0, 0, 0, 0.5),
    enlace: Color(0xFF7CDEEE),
    avisoFondo: Color.fromRGBO(255, 107, 107, 0.10),
    avisoFilo: Color(0xFFFF6B6B),
    avisoTexto: Color(0xFFFFB3B3),
    barras: SystemUiOverlayStyle(
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
    ),
  );

  static ColoresAcceso de(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? oscuro : claro;
}
