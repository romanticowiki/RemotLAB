// ============================================================================
// Movimiento de la app: una curva, unas duraciones, un gesto de pulsación.
//
// Todo sale de propuesta-bento.html (variables CSS y reglas `transition`), no
// del gusto de nadie. Si el prototipo cambia, se cambia aquí y en ningún otro
// sitio; que no haya una segunda curva escondida en un widget.
// ============================================================================

import 'package:flutter/material.dart';

/// `--ease: cubic-bezier(.22, 1, .36, 1)` del prototipo, la curva de TODA la
/// app. Sale deprisa y frena despacio: responde al instante y se asienta sin
/// golpe. No es ninguna de las `Curves` de serie, y por eso no se usa ninguna.
const Curve curvaAr = Cubic(0.22, 1, 0.36, 1);

/// Duraciones del prototipo. El nombre dice qué es, no cuántos milisegundos.
abstract final class Mov {
  /// `.acc`, `.btn`, `.cab-btn`: hundido de un botón al pulsarlo (0,12 s).
  static const pulsacion = Duration(milliseconds: 120);

  /// `.continuar i` (0,14 s): el círculo de "Continuar" de la bienvenida.
  static const pulsacionCirculo = Duration(milliseconds: 140);

  /// Cambio de fondo o de color: filtros y chips (0,15 s).
  static const color = Duration(milliseconds: 150);

  /// Selector segmentado de tema (0,18 s) y fundido de la etiqueta de la barra.
  static const selector = Duration(milliseconds: 180);

  /// Color de la píldora activa de la barra de secciones (0,20 s).
  static const barraColor = Duration(milliseconds: 200);

  /// Interruptor (0,22 s). Los `Switch` de Material traen el suyo.
  static const interruptor = Duration(milliseconds: 220);

  /// Barra de secciones al comprimirse y chevron del acordeón (0,26 s).
  static const barra = Duration(milliseconds: 260);

  /// Apertura de un acordeón: `grid-template-rows` (0,28 s).
  static const acordeon = Duration(milliseconds: 280);

  /// Arco de un medidor: `stroke-dashoffset` (0,9 s).
  static const arco = Duration(milliseconds: 900);

  /// Color del arco al cruzar un umbral: `stroke` (0,4 s).
  static const arcoColor = Duration(milliseconds: 400);

  /// Cero si el usuario activó "Quitar animaciones" en el sistema; si no, `d`.
  /// Es el patrón de toda la app: el estado final llega sin transición.
  static Duration de(BuildContext context, Duration d) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : d;
}

/// Hunde su hijo al pulsarlo (`:active { transform: scale(.96) }`).
///
/// Se resuelve aquí, una vez, y no en cada botón, por tres razones:
///  * Material da una onda de tinta; el prototipo no tiene onda, tiene
///    hundido. La onda se apaga en el tema (`NoSplash`) y esto la sustituye.
///  * Escucha con `Listener`, que no entra en la arena de gestos: no le quita
///    el toque al botón ni al desplazamiento de debajo.
///  * Responde al bajar el dedo, no al soltarlo. Esperar al `onTap` se nota
///    muerto en la mano.
///
/// Con "Quitar animaciones" no hunde nada: el botón cambia de estado igual
/// (su color de pulsado sigue ahí) pero sin movimiento.
class Hundible extends StatefulWidget {
  final Widget child;

  /// 0,96 para botones; 0,93 para botones redondos pequeños; 0,995 para una
  /// tarjeta entera (el prototipo apenas la mueve).
  final double escala;
  final Duration duracion;

  /// Un botón desactivado no se hunde: no hace nada y no debe parecer que sí.
  final bool activo;

  const Hundible({
    super.key,
    required this.child,
    this.escala = 0.96,
    this.duracion = Mov.pulsacion,
    this.activo = true,
  });

  @override
  State<Hundible> createState() => _HundibleState();
}

class _HundibleState extends State<Hundible> {
  bool _hundido = false;

  void _poner(bool v) {
    if (_hundido != v && mounted) setState(() => _hundido = v);
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _poner(widget.activo),
      onPointerUp: (_) => _poner(false),
      onPointerCancel: (_) => _poner(false),
      child: AnimatedScale(
        scale: _hundido && widget.activo ? widget.escala : 1,
        duration: widget.duracion,
        curve: curvaAr,
        child: widget.child,
      ),
    );
  }
}
