import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

// Alertas tal como las manda un servidor que NO incluye el campo "estado":
// solo nivel, tono, que y consejo.
Map<String, Object> _alerta(String tono, String que) => {
  'nivel': 'alta',
  'tono': tono,
  'que': que,
  'consejo': 'Consejo de $que.',
};

// Alerta como la manda un servidor con historial: id, estado y desde.
Map<String, Object?> _aviso(
  String tono,
  String que, {
  String estado = 'abierta',
  int? id,
  int? desde,
  int? hasta,
  String? reconocidaPor,
}) => {
  'nivel': 'alta',
  'tono': tono,
  'que': que,
  'consejo': 'Consejo de $que.',
  'estado': estado,
  'id': ?id,
  'desde': ?desde,
  'hasta': ?hasta,
  'reconocida_por': ?reconocidaPor,
};

Map<String, Object?> _json(List<Map<String, Object?>> alertas) => {
  'estado': 'ok',
  'estado_texto': 'Operativo',
  'recursos': {
    'cpu': {'por_ciento': 20},
    'memoria': {'por_ciento': 40, 'usada_mb': 400, 'total_mb': 1024},
    'disco': {'por_ciento': 30, 'usado_gb': 9, 'total_gb': 30},
  },
  'servicios': [
    {'nombre': 'Servidor', 'clave': 'ec2', 'estado': 'ok'},
  ],
  'sesiones': {'limite': 4, 'activas': 0, 'conexiones': []},
  'alertas': alertas,
};

EstadoAula _estado(List<Map<String, Object?>> alertas) =>
    EstadoAula.fromJson(_json(alertas));

Widget _montar(EstadoAula datos, {Api? api, int tab = 0, double escala = 1}) =>
    MaterialApp(
      theme: ThemeData.light().copyWith(
        scaffoldBackgroundColor: C.bg,
        colorScheme: ThemeData.light().colorScheme.copyWith(surface: C.surface),
        extensions: const [Tono.claro],
      ),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(escala)),
        child: PanelNuevo(
          api: api,
          onSesionCaducada: (_) async {},
          datosIniciales: datos,
          cargarAlIniciar: false,
          tabInicial: tab,
        ),
      ),
    );

void _pantalla(WidgetTester tester, [double ancho = 390]) {
  tester.view.physicalSize = Size(ancho, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Cliente falso del servidor: `alertas` es lo que devuelve /estado (y puede
/// cambiar entre llamadas), `resueltos` lo que devuelve /avisos.
class _Servidor {
  List<Map<String, Object?>> alertas;
  List<Map<String, Object?>> resueltos;
  int codigoAvisos = 200;
  final peticiones = <String>[];

  _Servidor({this.alertas = const [], this.resueltos = const []});

  Api get api => Api(
    'https://lab.pruebas.local',
    'token',
    cliente: MockClient((http.Request r) async {
      peticiones.add('${r.method} ${r.url.path}?${r.url.query}');
      Map<String, Object?> cuerpo;
      var codigo = 200;
      switch (r.url.path) {
        case '/api/v1/estado':
          cuerpo = _json(alertas);
        case '/api/v1/avisos':
          codigo = codigoAvisos;
          cuerpo = codigo == 200
              ? {'avisos': resueltos, 'hay_mas': false}
              : {'error': 'No'};
        case '/api/v1/avisos/reconocer':
          alertas = [
            for (final a in alertas)
              if ('${a['id']}' == r.url.queryParameters['id'])
                {...a, 'estado': 'reconocida', 'reconocida_por': 'maestro1'}
              else
                a,
          ];
          cuerpo = {'cambio': true};
        default:
          codigo = 404;
          cuerpo = {'error': 'No'};
      }
      return http.Response(
        jsonEncode(cuerpo),
        codigo,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }),
  );
}

/// La fila de filtros se desplaza en horizontal: a 390 px el tercero ya queda
/// fuera de pantalla, así que se trae a la vista antes de tocarlo.
Future<void> _filtro(WidgetTester tester, String texto) async {
  await tester.ensureVisible(find.text(texto));
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(find.text(texto));
}

Future<void> _bombear(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  setUp(() {
    ajustes.servidor = 'https://lab.aulasremotas.net';
    ajustes.token = 'token-de-prueba';
    ajustes.usuario = 'maestro1';
    ajustes.rol = 'maestro';
    ajustes.lambdaUrl = '';
  });

  group('cuatro niveles', () {
    test('sin "estado" se deduce del tono y solo Atención y Crítico cuentan', () {
      final datos = _estado([
        _alerta('ok', 'Todo funciona bien'),
        _alerta('crit', 'MariaDB: caído'),
        _alerta('warn', 'La memoria llegó al 85%'),
        _alerta('mute', 'Queda 1 escritorio libre'),
      ]);
      expect(datos.alertas[0].abierta, isFalse);
      expect(datos.alertas[1].cuenta, isTrue);
      expect(datos.alertas[2].cuenta, isTrue);
      // Un servidor anterior marca "abierta" hasta el informativo: el tono manda.
      expect(datos.alertas[3].abierta, isTrue);
      expect(datos.alertas[3].cuenta, isFalse);
      expect(datos.avisosQueCuentan.length, 2);
      expect(datos.avisosInformativos.map((a) => a.que), [
        'Queda 1 escritorio libre',
      ]);
    });

    test('un servidor con historial manda "informativa" y da lo mismo', () {
      final datos = _estado([
        _aviso('mute', 'Queda 1 escritorio libre', estado: 'informativa'),
        _aviso('warn', 'Memoria', id: 1),
      ]);
      expect(datos.avisosQueCuentan.length, 1);
      expect(datos.avisosInformativos.length, 1);
    });

    test('una incidencia reconocida ya no cuenta, una resuelta tampoco', () {
      final datos = _estado([
        _aviso('crit', 'Memoria', estado: 'reconocida', id: 1),
        _aviso('warn', 'CPU', estado: 'resuelta', id: 2),
        _aviso('warn', 'Disco', id: 3),
      ]);
      expect(datos.avisosQueCuentan.map((a) => a.que), ['Disco']);
      expect(datos.avisosInformativos, isEmpty);
    });

    test('Inicio destaca primero lo que cuenta, luego lo reconocido', () {
      final a = _estado([
        _aviso('mute', 'Queda 1', estado: 'informativa'),
        _aviso('warn', 'Memoria', estado: 'reconocida', id: 1),
        _aviso('crit', 'Disco', id: 2),
      ]);
      expect(a.avisoDestacado?.que, 'Disco');
      final b = _estado([
        _aviso('mute', 'Queda 1', estado: 'informativa'),
        _aviso('warn', 'Memoria', estado: 'reconocida', id: 1),
      ]);
      expect(b.avisoDestacado?.que, 'Memoria');
    });

    test('campos ausentes, nulos o de tipo raro no tiran el parseo', () {
      final raros = <Object?>[
        null,
        42,
        'texto',
        <Object?>[],
        {'tono': 7, 'estado': 3, 'id': {}, 'desde': 'ayer', 'hasta': []},
        {'tono': 'warn', 'desde': -5, 'hasta': 1e30, 'reconocida_por': 9},
        {'tono': 'crit', 'id': 12, 'desde': 1796032800, 'hasta': null},
      ];
      final lista = alertasDesdeJson({'alertas': raros});
      expect(lista, isNotEmpty);
      final ultima = lista.last;
      expect(ultima.id, '12');
      expect(ultima.desde, isNotNull);
      expect(ultima.hasta, isNull);
      expect(HistorialAvisos.fromJson(null).avisos, isEmpty);
      expect(HistorialAvisos.fromJson({'avisos': 'x'}).avisos, isEmpty);
      expect(HistorialAvisos.fromJson([1, 2]).hayMas, isFalse);
    });

    testWidgets('insignia, botón y lista dan el mismo número (2)', (
      tester,
    ) async {
      _pantalla(tester);
      await tester.pumpWidget(
        _montar(
          _estado([
            _alerta('crit', 'MariaDB: caído'),
            _alerta('warn', 'La memoria llegó al 85%'),
            _alerta('mute', 'Queda 1 escritorio libre'),
          ]),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      final insignia = find.descendant(
        of: find.byType(Badge),
        matching: find.text('2'),
      );
      expect(insignia, findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Ver los 2 avisos'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Ver los 2 avisos'));
      await tester.pump(const Duration(milliseconds: 300));
      // "Abiertos" lista exactamente los que cuentan...
      expect(find.text('MariaDB: caído'), findsOneWidget);
      expect(find.text('La memoria llegó al 85%'), findsOneWidget);
      // ...y el informativo se sigue viendo, aparte y sin sumar.
      expect(find.text('Queda 1 escritorio libre'), findsOneWidget);
      expect(find.textContaining('Informativos'), findsOneWidget);
      expect(find.text('No hay avisos abiertos'), findsNothing);
    });

    testWidgets('solo un informativo: se ve, pero ni insignia ni botón', (
      tester,
    ) async {
      _pantalla(tester);
      await tester.pumpWidget(
        _montar(_estado([_alerta('mute', 'Queda 1 escritorio libre')])),
      );
      await tester.pump(const Duration(milliseconds: 100));
      final insignias = tester.widgetList<Badge>(find.byType(Badge));
      expect(insignias.where((b) => b.isLabelVisible), isEmpty);
      expect(find.textContaining('Ver los'), findsNothing);
      await tester.tap(find.byTooltip('Avisos'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Queda 1 escritorio libre'), findsOneWidget);
      expect(find.text('No hay avisos abiertos'), findsOneWidget);
    });

    testWidgets('"Todo funciona bien" no cuenta: sin insignia ni botón', (
      tester,
    ) async {
      _pantalla(tester);
      await tester.pumpWidget(
        _montar(_estado([_alerta('ok', 'Todo funciona bien')])),
      );
      await tester.pump(const Duration(milliseconds: 100));
      // Hay una insignia por pestaña; ninguna debe estar visible.
      final insignias = tester.widgetList<Badge>(find.byType(Badge));
      expect(insignias, isNotEmpty);
      expect(insignias.where((b) => b.isLabelVisible), isEmpty);
      // Inicio sigue enseñando la confirmación, pero sin botón.
      expect(find.text('Todo funciona bien'), findsOneWidget);
      expect(find.textContaining('Ver los'), findsNothing);
      await tester.tap(find.byTooltip('Avisos'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('No hay avisos abiertos'), findsOneWidget);
    });

    testWidgets('Inicio destaca el primer aviso pendiente, no el primero', (
      tester,
    ) async {
      _pantalla(tester);
      await tester.pumpWidget(
        _montar(
          _estado([
            _alerta('ok', 'Todo funciona bien'),
            _alerta('crit', 'MariaDB: caído'),
          ]),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('MariaDB: caído'), findsOneWidget);
      expect(find.text('Todo funciona bien'), findsNothing);
    });

    testWidgets('un aviso reconocido sale de la cuenta de la campana', (
      tester,
    ) async {
      _pantalla(tester);
      await tester.pumpWidget(
        _montar(
          _estado([
            _aviso('crit', 'MariaDB: caído', estado: 'reconocida', id: 1),
            _aviso('warn', 'La memoria llegó al 85%', id: 2),
          ]),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.descendant(of: find.byType(Badge), matching: find.text('1')),
        findsOneWidget,
      );
    });
  });

  group('reconocer', () {
    testWidgets('admin o maestro reconocen y el aviso sale de Abiertas', (
      tester,
    ) async {
      _pantalla(tester);
      final srv = _Servidor(
        alertas: [
          _aviso('crit', 'MariaDB: caído', id: 7, desde: 1796032800),
          _aviso('warn', 'La memoria llegó al 85%', id: 8),
        ],
      );
      await tester.pumpWidget(
        _montar(_estado(srv.alertas), api: srv.api, tab: 4),
      );
      await tester.pump(const Duration(milliseconds: 100));
      final boton = find.byKey(const Key('reconocer-aviso-7'));
      expect(boton, findsOneWidget);
      expect(tester.getSize(boton).height, greaterThanOrEqualTo(44));
      await tester.tap(boton);
      await _bombear(tester);

      expect(
        srv.peticiones,
        contains('POST /api/v1/avisos/reconocer?quien=maestro1&id=7'),
      );
      // Ya no está en Abiertas, y la campana pasa de 2 a 1.
      expect(find.text('MariaDB: caído'), findsNothing);
      expect(find.text('La memoria llegó al 85%'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(Badge), matching: find.text('1')),
        findsOneWidget,
      );
      // Y aparece en Reconocidas, con quién lo reconoció.
      await _filtro(tester, 'Reconocidos');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('MariaDB: caído'), findsOneWidget);
      expect(find.textContaining('Reconocido por maestro1'), findsOneWidget);
      expect(find.byKey(const Key('reconocer-aviso-7')), findsNothing);
    });

    testWidgets('un alumno no ve el botón', (tester) async {
      _pantalla(tester);
      ajustes.rol = 'alumno';
      await tester.pumpWidget(
        _montar(_estado([_aviso('crit', 'MariaDB: caído', id: 7)]), tab: 4),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('MariaDB: caído'), findsOneWidget);
      expect(find.text('Reconocer'), findsNothing);
    });

    testWidgets(
      'un servidor sin historial (sin id) no ofrece un botón muerto',
      (tester) async {
        _pantalla(tester);
        await tester.pumpWidget(
          _montar(_estado([_alerta('crit', 'MariaDB: caído')]), tab: 4),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('MariaDB: caído'), findsOneWidget);
        expect(find.text('Reconocer'), findsNothing);
      },
    );
  });

  group('historial de resueltos', () {
    testWidgets(
      'Resueltas lista los avisos con cuándo empezaron y terminaron',
      (tester) async {
        _pantalla(tester);
        final ahora = DateTime.now();
        final desde = ahora.subtract(const Duration(hours: 2));
        final hasta = ahora.subtract(const Duration(hours: 1));
        final srv = _Servidor(
          resueltos: [
            _aviso(
              'warn',
              'La memoria llegó al 85%',
              estado: 'resuelta',
              id: 3,
              desde: desde.millisecondsSinceEpoch ~/ 1000,
              hasta: hasta.millisecondsSinceEpoch ~/ 1000,
            ),
          ],
        );
        await tester.pumpWidget(_montar(_estado([]), api: srv.api, tab: 4));
        await tester.pump(const Duration(milliseconds: 100));
        await _filtro(tester, 'Resueltos');
        await _bombear(tester);
        expect(find.text('La memoria llegó al 85%'), findsOneWidget);
        // Con el filtro Resueltos la pastilla repetiría el filtro: no se pinta.
        expect(find.text('Resuelto'), findsNothing);
        expect(find.textContaining('Empezó'), findsOneWidget);
        expect(find.textContaining('Terminó'), findsOneWidget);
        expect(
          srv.peticiones,
          contains('GET /api/v1/avisos?estado=resuelta&limite=50'),
        );
        // Un resuelto no cuenta ni tiene botón.
        expect(find.text('Reconocer'), findsNothing);
      },
    );

    testWidgets('con un servidor anterior (404) Resueltas se queda vacía', (
      tester,
    ) async {
      _pantalla(tester);
      final srv = _Servidor()..codigoAvisos = 404;
      await tester.pumpWidget(_montar(_estado([]), api: srv.api, tab: 4));
      await tester.pump(const Duration(milliseconds: 100));
      await _filtro(tester, 'Resueltos');
      await _bombear(tester);
      expect(find.text('No hay avisos resueltos'), findsOneWidget);
      expect(find.text('No se pudo cargar el historial'), findsNothing);
    });

    testWidgets('si el historial falla (503) lo dice y no se cae', (
      tester,
    ) async {
      _pantalla(tester);
      final srv = _Servidor()..codigoAvisos = 503;
      await tester.pumpWidget(_montar(_estado([]), api: srv.api, tab: 4));
      await tester.pump(const Duration(milliseconds: 100));
      await _filtro(tester, 'Resueltos');
      await _bombear(tester);
      expect(find.text('No se pudo cargar el historial'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Todas junta pendientes e historial', (tester) async {
      _pantalla(tester);
      final srv = _Servidor(
        resueltos: [
          _aviso('warn', 'El disco llegó al 85%', estado: 'resuelta', id: 1),
        ],
      );
      await tester.pumpWidget(
        _montar(
          _estado([
            _aviso('crit', 'MariaDB: caído', id: 2),
            _aviso('mute', 'Queda 1 escritorio libre', estado: 'informativa'),
          ]),
          api: srv.api,
          tab: 4,
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await _filtro(tester, 'Todos');
      await _bombear(tester);
      expect(find.text('MariaDB: caído'), findsOneWidget);
      expect(find.text('Queda 1 escritorio libre'), findsOneWidget);
      expect(find.text('El disco llegó al 85%'), findsOneWidget);
      expect(find.text('Resuelto'), findsOneWidget);
      expect(find.text('Informativo'), findsOneWidget);
    });

    testWidgets(
      'la fila de filtros se desplaza y no se rompe a 320 px con texto 1,3',
      (tester) async {
        _pantalla(tester, 320);
        await tester.pumpWidget(
          _montar(
            _estado([_aviso('crit', 'MariaDB: caído', id: 7)]),
            api: _Servidor().api,
            tab: 4,
            escala: 1.3,
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        final fila = find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        );
        expect(fila, findsOneWidget);
        final todas = find.text('Todos');
        await tester.scrollUntilVisible(
          todas,
          80,
          scrollable: find.descendant(
            of: fila,
            matching: find.byType(Scrollable),
          ),
        );
        expect(tester.takeException(), isNull);
        final boton = find.byKey(const Key('reconocer-aviso-7'));
        expect(tester.getSize(boton).height, greaterThanOrEqualTo(44));
      },
    );
  });
}
