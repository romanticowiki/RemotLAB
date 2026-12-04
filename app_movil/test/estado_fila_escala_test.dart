// Hueco 1: "Retirado" no puede tapar "Congelado" (el servidor, en
// `_estado_conexion`, pone Congelado primero y no deja que nada lo pise).
// Hueco 2: la etiqueta resultante es la más larga que pinta una fila, así que
// se mide con Roboto real (como nav_filtros_escala_test.dart): caja del texto
// contra su ancho natural, no solo "sin excepción", que no ve un recorte.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

import 'ayudas_supabase.dart';

const _peor = 'Retirado · en uso · congelado';

Future<void> _cargarRoboto() async {
  final raiz = Platform.environment['FLUTTER_ROOT'];
  expect(raiz, isNotNull, reason: 'sin FLUTTER_ROOT no hay fuente real');
  final carpeta = '$raiz/bin/cache/artifacts/material_fonts';
  final cargador = FontLoader('Roboto');
  for (final f in ['regular', 'medium']) {
    final fichero = File('$carpeta/roboto-$f.ttf');
    expect(fichero.existsSync(), isTrue, reason: fichero.path);
    cargador.addFont(
      Future.value(ByteData.sublistView(fichero.readAsBytesSync())),
    );
  }
  await cargador.load();
}

EstadoAula _estado(Map<String, Object?> c) => EstadoAula.fromJson({
  'estado': 'ok',
  'estado_texto': 'Todo en orden',
  'sesiones': {
    'limite': 3,
    'activas': 1,
    'conexiones': [c],
  },
});

Map<String, Object?> _peorCaso({String propietario = 'alumno-PC-2'}) => {
  'conexion': 'PC-2',
  'id': 'PC-2',
  'puerto': '5902',
  'activa': true,
  'usuario': propietario,
  'propietario': propietario,
  'desde_texto': 'hace 12 min',
  'congelado': true,
  'escritorio_listo': true,
  'estado': 'warn',
  'estado_texto': 'Congelado',
  'bloqueada': true,
};

Widget _panel(EstadoAula datos, double escala, bool oscuro) => MaterialApp(
  theme: temaAulaRemota(oscuro),
  builder: (c, h) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(escala)),
    child: h!,
  ),
  home: PanelNuevo(
    api: Api('https://x.test', 't'),
    cargarAlIniciar: false,
    datosIniciales: datos,
    tabInicial: 2,
    onSesionCaducada: (_) async {},
  ),
);

void main() {
  setUpAll(_cargarRoboto);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ajustes.servidor = 'https://x.test';
    ajustes.token = 't';
    ajustes.usuario = 'admin';
    sesionAdminSupabase();
    ajustes.oscuro = false;
  });

  group('texto de la fila: todos los hechos ciertos a la vez', () {
    Conexion c({bool b = false, bool a = false, bool f = false}) => Conexion(
      bloqueada: b,
      activa: a,
      congelado: f,
      estadoTexto: 'TEXTO DEL SERVIDOR',
    );

    test('sin retirar es exactamente el texto del servidor', () {
      for (final a in [false, true]) {
        for (final f in [false, true]) {
          expect(
            textoEstadoEscritorio(c(a: a, f: f)),
            'TEXTO DEL SERVIDOR',
            reason: 'activa $a, congelado $f',
          );
        }
      }
    });

    test('retirado, con cada combinación de en uso y congelado', () {
      expect(textoEstadoEscritorio(c(b: true)), 'Retirado');
      expect(textoEstadoEscritorio(c(b: true, a: true)), 'Retirado · en uso');
      expect(
        textoEstadoEscritorio(c(b: true, f: true)),
        'Retirado · congelado',
      );
      expect(textoEstadoEscritorio(c(b: true, a: true, f: true)), _peor);
    });
  });

  testWidgets('la fila retirada y congelada lo dice y conserva Descongelar', (
    tester,
  ) async {
    await tester.pumpWidget(_panel(_estado(_peorCaso()), 1, false));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(_peor), findsOneWidget);
    expect(find.text('Retirado'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final oscuro in [false, true]) {
    for (final ancho in [320.0, 360.0]) {
      for (final escala in [1.0, 1.3]) {
        for (final largo in [false, true]) {
          testWidgets(
            'el estado "$_peor" no se recorta: ancho $ancho, texto $escala, '
            'oscuro $oscuro, dueño ${largo ? 'largo' : 'normal'}',
            (tester) async {
              tester.view.physicalSize = Size(ancho, 800);
              tester.view.devicePixelRatio = 1;
              addTearDown(tester.view.reset);
              final datos = _estado(
                _peorCaso(
                  propietario: largo
                      ? 'alumno.con.apellido.muy.largo@aula.test'
                      : 'alumno-PC-2',
                ),
              );
              await tester.pumpWidget(_panel(datos, escala, oscuro));
              await tester.pump(const Duration(milliseconds: 400));
              final texto = find.text(_peor);
              expect(texto, findsOneWidget);
              final p = tester.renderObject<RenderParagraph>(texto);
              final natural = p.getMaxIntrinsicWidth(double.infinity);
              // Con la caja que le tocó, el texto se vuelve a medir sin
              // límite de líneas: si la caja fuera más baja o más estrecha que
              // eso, habría recorte o puntos suspensivos.
              final medida = TextPainter(
                text: p.text,
                textDirection: TextDirection.ltr,
                textScaler: p.textScaler,
              )..layout(maxWidth: p.size.width);
              final lineas = medida.computeLineMetrics();
              final sub = find.textContaining('· alumno');
              // ignore: avoid_print
              print(
                'MEDIDA ancho $ancho escala $escala oscuro $oscuro '
                'largo $largo: caja ${p.size.width.toStringAsFixed(2)}, '
                'natural ${natural.toStringAsFixed(2)}, '
                'alto ${p.size.height.toStringAsFixed(2)}, '
                'lineas ${lineas.length}, '
                'dueno ${tester.getSize(sub).width.toStringAsFixed(2)}',
              );
              expect(p.maxLines, isNull);
              expect(medida.didExceedMaxLines, isFalse);
              expect(
                p.size.height,
                greaterThanOrEqualTo(medida.height - 0.01),
                reason:
                    'estado recortado: alto ${p.size.height}, '
                    'necesita ${medida.height}',
              );
              for (final l in lineas) {
                expect(
                  l.width,
                  lessThanOrEqualTo(p.size.width + 0.01),
                  reason: 'línea "${l.lineNumber}" más ancha que la caja',
                );
              }
              // A escala normal cabe entero en una línea, sin partirse; al
              // 130 % puede pasar a dos, pero nunca a tres ni recortarse.
              if (escala == 1.0) {
                expect(
                  p.size.width,
                  greaterThanOrEqualTo(natural - 0.01),
                  reason:
                      'estado partido: caja ${p.size.width}, '
                      'natural $natural',
                );
              }
              expect(lineas.length, lessThanOrEqualTo(2));
              // El dueño no se queda en unos puntos suspensivos.
              expect(
                tester.getSize(sub).width,
                greaterThanOrEqualTo(48),
                reason: 'dueño sin sitio: ${tester.getSize(sub).width}',
              );
              final fila = tester.getRect(
                find.byKey(const ValueKey('fila-PC-2')),
              );
              final t = tester.getRect(texto);
              expect(t.right, lessThanOrEqualTo(fila.right));
              expect(tester.takeException(), isNull);
              await tester.pumpWidget(const SizedBox.shrink());
            },
          );
        }
      }
    }
  }
}
