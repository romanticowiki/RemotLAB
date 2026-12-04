// NUEVO-01: con el texto del sistema al 130 % la barra de navegación recortaba
// la etiqueta activa ("Escritorios" salía como "Escritoric") y el filtro
// "Libres" quedaba cortado. Estas pruebas miden la etiqueta con la fuente
// real de Android (Roboto, tomada del SDK de Flutter): la fuente por defecto
// de flutter_test (Ahem) dibuja cuadrados de un em y no sirve para medir
// recortes de texto.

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

const _estado = EstadoAula(
  estado: 'ok',
  estadoTexto: 'Operativo',
  sesiones: Sesiones(
    limite: 4,
    conexiones: [
      Conexion(
        conexion: 'PC-Alumno-1',
        activa: true,
        estado: 'live',
        estadoTexto: 'En uso',
      ),
      Conexion(conexion: 'PC-Alumno-2', estado: 'mute', estadoTexto: 'Libre'),
      Conexion(conexion: 'PC-Alumno-3', estado: 'mute', estadoTexto: 'Libre'),
      Conexion(conexion: 'PC-Alumno-4', estado: 'mute', estadoTexto: 'Libre'),
    ],
  ),
);

const _secciones = ['Inicio', 'Sistema', 'Escritorios', 'Actividad', 'Avisos'];

Future<void> _cargarRoboto() async {
  final raiz = Platform.environment['FLUTTER_ROOT'];
  expect(
    raiz,
    isNotNull,
    reason: 'flutter test define FLUTTER_ROOT; sin él no hay fuente real',
  );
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

Widget _panel(int tab, double escala) => MaterialApp(
  theme: temaAulaRemota(false),
  builder: (c, h) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(escala)),
    child: h!,
  ),
  home: PanelNuevo(
    api: Api('https://x.test', 't'),
    datosIniciales: _estado,
    cargarAlIniciar: false,
    tabInicial: tab,
    onSesionCaducada: (_) async {},
  ),
);

/// Un texto está recortado si su caja es más estrecha que su ancho natural.
void _sinRecorte(WidgetTester tester, Finder texto, String que) {
  final p = tester.renderObject<RenderParagraph>(texto);
  final natural = p.getMaxIntrinsicWidth(double.infinity);
  expect(
    p.size.width,
    greaterThanOrEqualTo(natural - 0.01),
    reason: '$que recortado: caja ${p.size.width}, natural $natural',
  );
}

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

  for (final ancho in [320.0, 360.0, 411.0]) {
    for (final escala in [1.0, 1.3]) {
      testWidgets(
        'la barra no recorta la etiqueta activa: ancho $ancho, texto $escala',
        (tester) async {
          tester.view.physicalSize = Size(ancho, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(_panel(0, escala));
          await tester.pumpAndSettle();
          for (var i = 0; i < _secciones.length; i++) {
            if (i > 0) {
              await tester.tap(find.byTooltip(_secciones[i]));
              await tester.pumpAndSettle();
            }
            final barra = find.byKey(const Key('barra-secciones'));
            final etiqueta = find.descendant(
              of: barra,
              matching: find.text(_secciones[i]),
            );
            expect(etiqueta, findsOneWidget, reason: _secciones[i]);
            _sinRecorte(tester, etiqueta, 'etiqueta ${_secciones[i]}');
            // La barra cabe en pantalla (con sus 12 px de margen).
            final caja = tester.getRect(barra);
            expect(caja.left, greaterThanOrEqualTo(0));
            expect(caja.right, lessThanOrEqualTo(ancho));
            expect(tester.takeException(), isNull);
          }
        },
      );
    }
  }

  testWidgets('a tamaño normal la barra sigue midiendo 292', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_panel(2, 1.0));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const Key('barra-secciones'))).width, 292);
  });

  for (final ancho in [320.0, 360.0]) {
    for (final escala in [1.0, 1.3]) {
      testWidgets(
        'los filtros se pueden desplazar hasta verlos enteros: ancho $ancho, texto $escala',
        (tester) async {
          tester.view.physicalSize = Size(ancho, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(_panel(2, escala));
          await tester.pumpAndSettle();
          final fila = find.byWidgetPredicate(
            (w) =>
                w is SingleChildScrollView &&
                w.scrollDirection == Axis.horizontal,
          );
          expect(fila, findsOneWidget);
          for (final f in ['Todos', 'En uso', 'Congelados', 'Libres']) {
            final texto = find.descendant(of: fila, matching: find.text(f));
            await tester.ensureVisible(texto);
            await tester.pumpAndSettle();
            _sinRecorte(tester, texto, 'filtro $f');
            final vista = tester.getRect(fila);
            final t = tester.getRect(texto);
            expect(
              t.left,
              greaterThanOrEqualTo(vista.left),
              reason: '$f sale por la izquierda',
            );
            expect(
              t.right,
              lessThanOrEqualTo(vista.right),
              reason: '$f sale por la derecha',
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
