// Retirar y Readmitir, y lo que la app dice de la actividad y del escritorio.
//
// Retirar bloquea la cuenta del alumno en Guacamole. Sin Readmitir en la app
// solo se deshacía entrando al SQL. Aquí se fija: el botón existe solo con la
// cuenta bloqueada y el permiso, la petición va sin cuerpo y con el usuario en
// la cadena de consulta, cada error dice qué hacer, y un fallo parcial de
// Retirar (200 con `aviso`) se dice con las palabras del servidor.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

import 'ayudas_supabase.dart';

const _servidor = 'https://lab.pruebas.local';

Map<String, Object?> _conexion({
  bool bloqueada = false,
  bool activa = false,
  Object? bloqueadaCampo = 'omitir',
  String? ultimaSesion,
}) => {
  'conexion': 'PC-Alumno-1',
  'id': '1',
  'puerto': '5902',
  'activa': activa,
  'usuario': activa ? 'alumno1' : null,
  'propietario': 'alumno1',
  'escritorio_listo': true,
  'estado': bloqueada ? 'warn' : (activa ? 'live' : 'off'),
  'estado_texto': bloqueada ? 'Retirado' : (activa ? 'En uso' : 'Libre'),
  if (bloqueadaCampo == 'omitir') ...{} else 'bloqueada': bloqueadaCampo,
  if (bloqueadaCampo == 'omitir' && bloqueada) 'bloqueada': true,
  if (ultimaSesion != null) 'ultima_sesion_texto': ultimaSesion,
};

EstadoAula _estado(Map<String, Object?> conexion) => EstadoAula.fromJson({
  'estado': 'ok',
  'estado_texto': 'Todo en orden',
  'mensaje': 'Sin novedades.',
  'sesiones': {
    'limite': 2,
    'activas': 0,
    'conexiones': [conexion],
  },
});

class _Red {
  final peticiones = <String>[];
  final cuerpos = <String>[];
  int status = 200;
  Map<String, Object?> cuerpo = const {};
  Map<String, Object?> estadoPosterior = {};

  http.Client get cliente => MockClient((r) async {
    peticiones.add('${r.method} ${r.url.path}?${r.url.query}');
    cuerpos.add(r.body);
    if (r.url.path == '/api/v1/estado') {
      return http.Response(
        jsonEncode(estadoPosterior),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    return http.Response(
      jsonEncode(cuerpo),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}

Widget _panel(_Red red, EstadoAula datos, {int tab = 2}) => MaterialApp(
  theme: temaAulaRemota(false),
  home: PanelNuevo(
    api: Api(
      _servidor,
      'jwt',
      cliente: red.cliente,
      tokenActual: () => ajustes.token,
    ),
    cargarAlIniciar: false,
    datosIniciales: datos,
    tabInicial: tab,
    onSesionCaducada: (_) async {},
  ),
);

Future<void> _bombear(WidgetTester t, [int veces = 15]) async {
  for (var i = 0; i < veces; i++) {
    await t.pump(const Duration(milliseconds: 40));
  }
}

Future<void> _abrirFila(WidgetTester tester) async {
  await tester.tap(find.text('PC-Alumno-1'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Map<String, Object?> _estadoJson(Map<String, Object?> c) => {
  'estado': 'ok',
  'estado_texto': 'Todo en orden',
  'mensaje': 'Sin novedades.',
  'sesiones': {
    'limite': 2,
    'activas': 0,
    'conexiones': [c],
  },
};

const _readmitir = Key('accion-readmitir-PC-Alumno-1');

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ajustes.servidor = _servidor;
    ajustes.token = 'jwt';
    ajustes.usuario = '2023371230';
    ajustes.refrescoSeg = 3600;
    ajustes.sesionVence = null;
    proveedorSesion = null;
    sesionAdminSupabase();
  });

  group('Modelo', () {
    test('sin el campo bloqueada vale false: servidor anterior', () {
      final c = Conexion.fromJson({
        'conexion': 'PC-1',
        'estado_texto': 'Libre',
      });
      expect(c.bloqueada, isFalse);
      expect(c.ultimaSesionTexto, isNull);
    });

    test('bloqueada llega como booleano', () {
      expect(Conexion.fromJson({'bloqueada': true}).bloqueada, isTrue);
      expect(Conexion.fromJson({'bloqueada': false}).bloqueada, isFalse);
    });

    test('Actividad: sin total queda nulo, no cero', () {
      expect(Actividad.fromJson({'eventos': []}).total, isNull);
      expect(Actividad.fromJson({'eventos': [], 'total': 120}).total, 120);
      expect(Actividad.fromJson({'eventos': [], 'total': -3}).total, isNull);
    });
  });

  group('Readmitir', () {
    testWidgets('cuenta bloqueada: la fila dice Retirado y ofrece Readmitir', (
      tester,
    ) async {
      await tester.pumpWidget(
        _panel(_Red(), _estado(_conexion(bloqueada: true))),
      );
      await tester.pump();
      expect(find.text('Retirado'), findsOneWidget);
      expect(find.text('Libre'), findsNothing);
      await _abrirFila(tester);
      expect(find.byKey(_readmitir), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('sin sesiones.readmitir el botón no existe', (tester) async {
      sesionAdminSupabase(
        permisos: todosLosPermisos.where((p) => p != 'sesiones.readmitir'),
      );
      await tester.pumpWidget(
        _panel(_Red(), _estado(_conexion(bloqueada: true))),
      );
      await tester.pump();
      await _abrirFila(tester);
      expect(find.byKey(_readmitir), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('cuenta sin bloquear (o servidor sin el campo): no hay botón', (
      tester,
    ) async {
      await tester.pumpWidget(_panel(_Red(), _estado(_conexion())));
      await tester.pump();
      expect(find.text('Libre'), findsOneWidget);
      await _abrirFila(tester);
      expect(find.byKey(_readmitir), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('confirma, manda POST sin cuerpo y repinta la lista', (
      tester,
    ) async {
      final red = _Red()
        ..cuerpo = {'usuario': 'alumno1', 'cuenta': 'habilitada'}
        ..estadoPosterior = _estadoJson(_conexion());
      await tester.pumpWidget(_panel(red, _estado(_conexion(bloqueada: true))));
      await tester.pump();
      await _abrirFila(tester);
      await tester.tap(find.byKey(_readmitir));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('¿Readmitir a alumno1?'), findsOneWidget);
      expect(red.peticiones, isEmpty, reason: 'no se manda nada sin confirmar');
      await tester.tap(find.widgetWithText(FilledButton, 'Readmitir'));
      await _bombear(tester);

      final post = red.peticiones.firstWhere((p) => p.startsWith('POST'));
      expect(post, startsWith('POST /api/v1/readmitir?'));
      expect(post, contains('usuario=alumno1'));
      expect(red.cuerpos[red.peticiones.indexOf(post)], isEmpty);
      expect(find.textContaining('alumno1 readmitido'), findsOneWidget);
      // La lista se volvió a leer y la fila ya no está retirada.
      expect(
        red.peticiones.any((p) => p.startsWith('GET /api/v1/estado')),
        isTrue,
      );
      expect(find.text('Retirado'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final caso in [
      (409, 'Ahora no se puede readmitir a alumno1', 'El laboratorio'),
      (400, 'El nombre de alumno1 no es válido', 'Actualiza la lista'),
      (403, 'Tu cuenta no tiene permiso para esto', 'administrador'),
    ]) {
      testWidgets('error ${caso.$1}: dice qué hacer', (tester) async {
        final red = _Red()
          ..status = caso.$1
          ..cuerpo = {'error': 'x', 'detalle': 'y'}
          ..estadoPosterior = _estadoJson(_conexion(bloqueada: true));
        await tester.pumpWidget(
          _panel(red, _estado(_conexion(bloqueada: true))),
        );
        await tester.pump();
        await _abrirFila(tester);
        await tester.tap(find.byKey(_readmitir));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.widgetWithText(FilledButton, 'Readmitir'));
        await _bombear(tester);
        expect(find.textContaining(caso.$2), findsWidgets);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  });

  group('Retirar', () {
    Future<void> retirar(WidgetTester tester, _Red red) async {
      await tester.pumpWidget(_panel(red, _estado(_conexion(activa: true))));
      await tester.pump();
      await _abrirFila(tester);
      await tester.tap(find.byKey(const Key('accion-expulsar-PC-Alumno-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('el diálogo dice que bloquea la cuenta y que se deshace', (
      tester,
    ) async {
      await retirar(tester, _Red());
      expect(find.text('¿Retirar a alumno1?'), findsOneWidget);
      expect(find.textContaining('bloquea su cuenta'), findsOneWidget);
      expect(find.textContaining('Readmitir'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('un 200 con aviso se dice con las palabras del servidor', (
      tester,
    ) async {
      final red = _Red()
        ..cuerpo = {
          'usuario': 'alumno1',
          'cuenta': 'bloqueada',
          'sesiones_cerradas': 0,
          'aviso': 'Cuenta bloqueada, pero no se pudo cerrar la sesion',
        }
        ..estadoPosterior = _estadoJson(
          _conexion(activa: true, bloqueada: true),
        );
      await retirar(tester, red);
      await tester.tap(find.widgetWithText(FilledButton, 'Retirar'));
      await _bombear(tester);
      expect(
        find.textContaining(
          'Cuenta bloqueada, pero no se pudo cerrar la sesion',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('podría seguir conectado'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('sin aviso confirma lo que pasó de verdad', (tester) async {
      final red = _Red()
        ..cuerpo = {'cuenta': 'bloqueada', 'sesiones_cerradas': 1}
        ..estadoPosterior = _estadoJson(_conexion(bloqueada: true));
      await retirar(tester, red);
      await tester.tap(find.widgetWithText(FilledButton, 'Retirar'));
      await _bombear(tester);
      expect(find.textContaining('alumno1 retirado'), findsOneWidget);
      expect(find.textContaining('se cerró su sesión'), findsOneWidget);
      expect(find.textContaining('podría seguir conectado'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Detalle de un escritorio libre', () {
    testWidgets('muestra la última sesión si el servidor la manda', (
      tester,
    ) async {
      await tester.pumpWidget(
        _panel(_Red(), _estado(_conexion(ultimaSesion: 'hace 2 h'))),
      );
      await tester.pump();
      await _abrirFila(tester);
      expect(find.text('Última sesión'), findsOneWidget);
      expect(find.text('hace 2 h'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('sin el dato no pone la fila', (tester) async {
      await tester.pumpWidget(_panel(_Red(), _estado(_conexion())));
      await tester.pump();
      await _abrirFila(tester);
      expect(find.text('Última sesión'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Actividad', () {
    Map<String, Object?> evento(int i) => {
      'ts': '2026-12-04T10:${(i % 60).toString().padLeft(2, '0')}:00Z',
      'quien': 'maestro1',
      'accion': 'accion_$i',
      'objetivo': 'alumno$i',
      'tipo': 'sesiones',
    };

    Widget vista(http.Client c) => MaterialApp(
      theme: temaAulaRemota(false),
      home: PanelNuevo(
        api: Api(_servidor, 'jwt', cliente: c, tokenActual: () => 'jwt'),
        cargarAlIniciar: false,
        datosIniciales: _estado(_conexion()),
        tabInicial: 3,
        onSesionCaducada: (_) async {},
      ),
    );

    testWidgets('con total declara cuántos ve de cuántos y pagina de verdad', (
      tester,
    ) async {
      final desdes = <String?>[];
      final c = MockClient((r) async {
        desdes.add(r.url.queryParameters['desde']);
        final primera = r.url.queryParameters['desde'] == null;
        return http.Response(
          jsonEncode({
            'eventos': [
              for (var i = 0; i < (primera ? 3 : 2); i++)
                evento(primera ? i : 10 + i),
            ],
            'siguiente_desde': primera ? 'cursor-1' : null,
            'total': 5,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      await tester.pumpWidget(vista(c));
      await _bombear(tester);
      expect(find.text('Se muestran 3 de 5 eventos.'), findsOneWidget);
      expect(find.byKey(const Key('actividad-ver-mas')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('actividad-ver-mas')));
      await tester.tap(find.byKey(const Key('actividad-ver-mas')));
      await _bombear(tester);
      expect(desdes, [null, 'cursor-1']);
      // 5 de 5: la lista está completa, ya no hay pie ni botón.
      expect(find.byKey(const Key('actividad-pie')), findsNothing);
      expect(find.byKey(const Key('actividad-ver-mas')), findsNothing);
      expect(find.text('Accion 11', skipOffstage: false), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('servidor sin total: dice los más recientes, nunca un cero', (
      tester,
    ) async {
      final c = MockClient(
        (r) async => http.Response(
          jsonEncode({
            'eventos': [for (var i = 0; i < 3; i++) evento(i)],
            'siguiente_desde': 'cursor-1',
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      await tester.pumpWidget(vista(c));
      await _bombear(tester);
      expect(
        find.text('Se muestran los 3 eventos más recientes.'),
        findsOneWidget,
      );
      expect(find.textContaining(' de 0'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('lista completa sin total: no pone pie', (tester) async {
      final c = MockClient(
        (r) async => http.Response(
          jsonEncode({
            'eventos': [for (var i = 0; i < 3; i++) evento(i)],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      await tester.pumpWidget(vista(c));
      await _bombear(tester);
      expect(find.byKey(const Key('actividad-pie')), findsNothing);
      expect(find.byKey(const Key('actividad-ver-mas')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
