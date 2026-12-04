import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aula_remota/colores_acceso.dart';
import 'package:aula_remota/nucleo.dart';

double _canal(double valor) => valor <= 0.04045
    ? valor / 12.92
    : math.pow((valor + 0.055) / 1.055, 2.4).toDouble();

double _luminancia(Color color) =>
    0.2126 * _canal(color.r) +
    0.7152 * _canal(color.g) +
    0.0722 * _canal(color.b);

double _contraste(Color primero, Color segundo) {
  final a = _luminancia(primero);
  final b = _luminancia(segundo);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

void _cumple(Color frente, Color fondo, double minimo, String nombre) {
  final ratio = _contraste(frente, fondo);
  expect(
    ratio,
    greaterThanOrEqualTo(minimo),
    reason: '$nombre: ${ratio.toStringAsFixed(2)}:1, mínimo $minimo:1',
  );
}

void main() {
  test('texto claro cumple WCAG AA sobre su superficie correcta', () {
    _cumple(C.text, C.bg, 4.5, 'text sobre bg');
    _cumple(C.text2, C.surface, 4.5, 'text-2 sobre surface');
    _cumple(C.text3, C.surface, 4.5, 'text-3 sobre surface');
    _cumple(C.textFondo, C.bg, 4.5, 'text-fondo sobre bg');
    _cumple(C.enlace, C.bg, 4.5, 'enlace sobre bg');
  });

  test('texto de acciones claras usa el color medido para su fondo', () {
    _cumple(C.sobreBrand, C.brand, 4.5, 'sobre-brand sobre brand');
    _cumple(C.sobreCrit, C.crit, 4.5, 'sobre-crit sobre crit');
  });

  test('texto oscuro cumple WCAG AA', () {
    _cumple(C.dText, C.dBg, 4.5, 'text oscuro sobre bg');
    _cumple(C.dText2, C.dSurface, 4.5, 'text-2 oscuro sobre surface');
    _cumple(C.dText3, C.dSurface, 4.5, 'text-3 oscuro sobre surface');
    _cumple(C.dEnlace, C.dBg, 4.5, 'enlace oscuro sobre bg');
    _cumple(C.dBrand, C.dBg, 4.5, 'brand oscuro sobre bg');
    _cumple(C.dSobreBrand, C.dBrand, 4.5, 'sobre-brand oscuro');
    _cumple(C.dSobreCrit, C.dCrit, 4.5, 'sobre-crit oscuro');
    // Botón "Entrar" en oscuro: --ink sobre --sobre-ink (16.42:1).
    _cumple(C.dText, C.dBg, 7, 'Entrar oscuro: ink sobre sobre-ink');
  });

  test('texto sobre fondo suave usa los tokens *-on del prototipo', () {
    // Medidos con la misma fórmula WCAG:
    //   claro:  ok 4.50, warn 4.52, crit 4.52, brand 4.50
    //   oscuro: ok 5.91, warn 5.67, crit 5.64, brand 5.97
    // Con el color fuerte, crit sobre crit-soft oscuro daba 4.72.
    for (final (modo, t) in [('claro', Tono.claro), ('oscuro', Tono.oscuro)]) {
      _cumple(t.okOn, t.okSoft, 4.5, 'ok-on sobre ok-soft $modo');
      _cumple(t.warnOn, t.warnSoft, 4.5, 'warn-on sobre warn-soft $modo');
      _cumple(t.critOn, t.critSoft, 4.5, 'crit-on sobre crit-soft $modo');
      _cumple(t.brandOn, t.brandSoft, 4.5, 'brand-on sobre brand-soft $modo');
    }
  });

  test('palabras de estado de las filas sobre la tarjeta', () {
    // La palabra solo se colorea si no va bien (warn/crit); el resto en text-2.
    _cumple(C.warnOn, C.surface, 4.5, 'warn-on sobre surface');
    _cumple(C.critOn, C.surface, 4.5, 'crit-on sobre surface');
    _cumple(C.dWarnOn, C.dSurface, 4.5, 'warn-on oscuro sobre surface');
    _cumple(C.dCritOn, C.dSurface, 4.5, 'crit-on oscuro sobre surface');
    _cumple(C.text2, C.surface, 4.5, 'text-2 sobre surface');
    _cumple(C.dText2, C.dSurface, 4.5, 'text-2 oscuro sobre surface');
  });

  test('acentos y focos alcanzan contraste no textual 3 a 1', () {
    _cumple(C.brand, C.surface, 3, 'brand claro sobre surface');
    _cumple(C.ok, C.surface, 3, 'ok claro sobre surface');
    _cumple(C.warn, C.surface, 3, 'warn claro sobre surface');
    _cumple(C.crit, C.surface, 3, 'crit claro sobre surface');
    _cumple(C.dBrand, C.dSurface, 3, 'brand oscuro sobre surface');
    _cumple(C.dOk, C.dSurface, 3, 'ok oscuro sobre surface');
    _cumple(C.dWarn, C.dSurface, 3, 'warn oscuro sobre surface');
    _cumple(C.dCrit, C.dSurface, 3, 'crit oscuro sobre surface');
  });

  test('marca blanca sobre las curvas de la bienvenida', () {
    // Mismo tono que `_curvaAbajo` en oscuro (pantallas.dart).
    const curvaAbajoOscura = Color(0xFF0B4F63);
    const blanco = Colors.white;
    _cumple(blanco, C.text, 4.5, 'blanco sobre curva de arriba claro');
    _cumple(blanco, C.dSurface2, 4.5, 'blanco sobre curva de arriba oscuro');
    _cumple(blanco, C.brand, 4.5, 'blanco sobre curva de abajo claro');
    _cumple(
      blanco,
      curvaAbajoOscura,
      4.5,
      'blanco sobre curva de abajo oscuro',
    );
  });

  test('pares del acceso nuevo (maqueta): texto, enlace, botón y olita', () {
    for (final (modo, c) in [
      ('claro', ColoresAcceso.claro),
      ('oscuro', ColoresAcceso.oscuro),
    ]) {
      _cumple(c.texto, c.fondo, 7, 'texto principal sobre fondo $modo');
      _cumple(c.texto2, c.fondo, 4.5, 'texto secundario sobre fondo $modo');
      _cumple(c.texto, c.campo, 7, 'valor sobre campo $modo');
      _cumple(c.texto2, c.campo, 4.5, 'etiqueta sobre campo $modo');
      _cumple(c.enlace, c.fondo, 4.5, 'enlace sobre fondo $modo');
      _cumple(
        c.sobreAccion,
        c.accion,
        4.5,
        'flecha y palomito sobre el botón $modo',
      );
      _cumple(c.avisoTexto, c.fondo, 4.5, 'texto de aviso sobre fondo $modo');
      // El botón es un control: necesita 3:1 contra lo que tiene debajo.
      _cumple(c.accion, c.cuerpo, 3, 'botón sobre la olita $modo');
      _cumple(c.accion, c.fondo, 3, 'botón sobre el fondo $modo');
    }
    // Por qué el acento cambia de tema: el turquesa de marca no llega a 3:1
    // sobre el papel claro.
    expect(
      _contraste(const Color(0xFF00B4D8), ColoresAcceso.claro.fondo),
      lessThan(3),
    );
  });

  test('iconos del sistema sobre la ola de arriba', () {
    // Solo la barra de estado va encima de la ola: el título cae debajo.
    _cumple(
      C.text,
      ColoresAcceso.claro.olaArribaDe,
      4.5,
      'iconos oscuros sobre la ola clara',
    );
    for (final extremo in [
      ColoresAcceso.oscuro.olaArribaDe,
      ColoresAcceso.oscuro.olaArribaA,
    ]) {
      _cumple(Colors.white, extremo, 4.5, 'iconos claros sobre la ola oscura');
    }
  });
}
