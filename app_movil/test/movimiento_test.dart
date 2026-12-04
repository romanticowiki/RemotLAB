import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/bloqueo.dart';
import 'package:aula_remota/main.dart';
import 'package:aula_remota/movimiento.dart';
import 'package:aula_remota/pantallas.dart';

const _servidor = 'https://lab.pruebas.local';

Map<String, dynamic> _estado(int cpu) => {
  'generado': 1796032800,
  'estado': 'ok',
  'estado_texto': 'Operativo',
  'mensaje': 'Todo funciona bien.',
  'recursos': {
    'cpu': {'por_ciento': cpu},
    'memoria': {'por_ciento': 55, 'usada_mb': 563, 'total_mb': 1024},
    'disco': {'por_ciento': 41, 'usado_gb': 12, 'total_gb': 30},
    'arranque': {'texto': '2 h 14 min'},
  },
  'servicios': <Object>[],
  'sesiones': {'limite': 2, 'activas': 0, 'conexiones': <Object>[]},
  'alertas': <Object>[],
};

/// Progreso de cada arco que hay pintado ahora, en el orden de la pantalla
/// (CPU, memoria, disco). El painter es privado, de ahí el `dynamic`.
List<double?> _arcos(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .where((c) => c.painter.runtimeType.toString() == '_ArcoPainter')
    .map((c) => (c.painter as dynamic).progreso as double?)
    .toList();

/// El Api responde con la CPU que valga en ese momento.
({Api api, void Function(int) poner}) _api(int inicial) {
  var cpu = inicial;
  final cliente = MockClient(
    (r) async => http.Response(
      jsonEncode(_estado(cpu)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    ),
  );
  return (
    api: Api(_servidor, 'token', cliente: cliente),
    poner: (v) => cpu = v,
  );
}

Widget _app({required Api api, bool sinAnimaciones = false, int tab = 0}) =>
    MaterialApp(
      theme: ThemeData.light().copyWith(extensions: const [Tono.claro]),
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(390, 844),
          disableAnimations: sinAnimaciones,
        ),
        child: PanelNuevo(
          api: api,
          tabInicial: tab,
          onSesionCaducada: (_) async {},
        ),
      ),
    );

void main() {
  setUp(() {
    ajustes.usuario = 'maestro1';
    ajustes.rol = 'maestro';
    ajustes.lambdaUrl = '';
  });

  group('arco del medidor', () {
    testWidgets('crece desde cero hasta su valor al entrar', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = _api(25);
      await tester.pumpWidget(_app(api: f.api));
      await tester.pump(const Duration(milliseconds: 5));
      // La primera lectura llega y se pinta el panel.
      await tester.pump(const Duration(milliseconds: 5));

      expect(_arcos(tester).first, lessThan(0.05));
      await tester.pump(const Duration(milliseconds: 200));
      final mitad = _arcos(tester).first!;
      expect(mitad, greaterThan(0.05));
      expect(mitad, lessThan(0.25));
      await tester.pump(const Duration(milliseconds: 900));
      expect(_arcos(tester).first, closeTo(0.25, 1e-9));

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'al refrescar va del valor anterior al nuevo, sin pasar por 0',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final f = _api(25);
        await tester.pumpWidget(_app(api: f.api));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(seconds: 2));
        expect(_arcos(tester).first, closeTo(0.25, 1e-9));

        f.poner(75);
        // Salta el temporizador de refresco (10 s) y llega la lectura.
        await tester.pump(const Duration(seconds: 10));
        await tester.pump(const Duration(milliseconds: 5));
        var minimo = 1.0;
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 80));
          final p = _arcos(tester).first!;
          if (p < minimo) minimo = p;
        }
        expect(
          minimo,
          greaterThanOrEqualTo(0.25 - 1e-9),
          reason: 'no se reinicia',
        );
        expect(_arcos(tester).first, closeTo(0.75, 1e-9));

        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('con "Quitar animaciones" llega al valor sin transición', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = _api(25);
      await tester.pumpWidget(_app(api: f.api, sinAnimaciones: true));
      await tester.pump(const Duration(milliseconds: 5));
      await tester.pump(const Duration(milliseconds: 5));
      expect(_arcos(tester).first, closeTo(0.25, 1e-9));

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('hundido de botones', () {
    Widget caja({bool sinAnimaciones = false, bool activo = true}) =>
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: sinAnimaciones),
            child: Center(
              child: Hundible(
                activo: activo,
                child: const SizedBox(width: 100, height: 50),
              ),
            ),
          ),
        );

    double escala(WidgetTester t) =>
        t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;

    testWidgets('se hunde al bajar el dedo y vuelve al soltar', (tester) async {
      await tester.pumpWidget(caja());
      expect(escala(tester), 1);
      final g = await tester.startGesture(
        tester.getCenter(find.byType(SizedBox).last),
      );
      await tester.pump();
      expect(escala(tester), 0.96);
      await g.up();
      await tester.pump();
      expect(escala(tester), 1);
    });

    testWidgets('un botón desactivado no se hunde', (tester) async {
      await tester.pumpWidget(caja(activo: false));
      final g = await tester.startGesture(
        tester.getCenter(find.byType(SizedBox).last),
      );
      await tester.pump();
      expect(escala(tester), 1);
      await g.up();
    });

    testWidgets('con "Quitar animaciones" no hunde nada', (tester) async {
      await tester.pumpWidget(caja(sinAnimaciones: true));
      expect(find.byType(AnimatedScale), findsNothing);
    });
  });

  group('gesto de atrás', () {
    testWidgets('desde una sección vuelve a Inicio y no sale de la app', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = _api(25);
      await tester.pumpWidget(_app(api: f.api, tab: 2));
      await tester.pump(const Duration(milliseconds: 50));

      final titulo = find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(Text),
      );
      expect(
        tester.widgetList<Text>(titulo).map((t) => t.data),
        contains('Escritorios'),
      );

      final salio = await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 300));
      expect(salio, isTrue);
      expect(
        tester.widgetList<Text>(titulo).map((t) => t.data),
        contains('Laboratorio'),
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('bloqueo', () {
    const canal = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

    setUp(() {
      SharedPreferences.setMockInitialValues({
        'bienvenida_vista': true,
        'servidor': _servidor,
        'usuario': 'maestro1',
        'rol': 'maestro',
        'bloqueo': false,
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(canal, (llamada) async {
            if (llamada.method == 'read' &&
                llamada.arguments['key'] == 'token_sesion') {
              return 'token-de-prueba';
            }
            return null;
          });
      AulaRemotaApp.graciaBloqueo = const Duration(microseconds: -1);
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(canal, null);
      AulaRemotaApp.graciaBloqueo = const Duration(seconds: 30);
      ajustes.bloqueoActivo = false;
    });

    testWidgets(
      'al bloquear con Cuenta abierta, Cuenta desaparece y queda el PIN',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(const AulaRemotaApp());
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(PanelNuevo), findsOneWidget);

        await tester.tap(find.byTooltip('Cuenta'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(PantallaCuenta), findsOneWidget);

        // Se activa el bloqueo, el teléfono se va al fondo y vuelve.
        ajustes.bloqueoActivo = true;
        for (final e in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(e);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(PantallaBloqueo), findsOneWidget);
        expect(find.byType(PantallaCuenta), findsNothing);
        expect(find.byType(PanelNuevo), findsNothing);

        // El gesto de atrás no puede dar paso a nada que esté debajo: solo
        // queda la ruta raíz, que es el propio bloqueo.
        expect(
          Navigator.of(tester.element(find.byType(PantallaBloqueo))).canPop(),
          isFalse,
        );

        await tester.pumpWidget(const SizedBox());
      },
    );
  });
}
