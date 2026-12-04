// Ajustes de seguridad del bloqueo: cambiar el PIN y activar o apagar la
// biometria. Las dos cosas piden el PIN ACTUAL antes de tocar nada, y un PIN
// actual incorrecto no cambia nada y cuenta contra el limite de intentos.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/bloqueo.dart';
import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

import 'ayudas_supabase.dart';

const _pin = '482916';
const _nuevo = '135790';

Future<void> _teclear(WidgetTester t, String digitos) async {
  for (final d in digitos.split('')) {
    await t.tap(find.text(d));
    await t.pump();
  }
  await t.pump(const Duration(milliseconds: 400));
}

/// Cuenta -> fila del bloqueo -> pantalla de seguridad.
Future<void> _abrirSeguridad(WidgetTester t) async {
  // Alto de sobra para que la lista de Cuenta construya la fila del bloqueo.
  t.view.physicalSize = const Size(390, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: temaAulaRemota(false),
      home: PantallaCuenta(onCerrarSesion: () async {}),
    ),
  );
  await t.pump();
  await t.ensureVisible(find.text('Bloqueo por PIN y biometría'));
  await t.tap(find.text('Bloqueo por PIN y biometría'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> _pulsar(WidgetTester t, Key llave) async {
  await t.tap(find.byKey(llave));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sesionAdminSupabase();
    Biometria.restablecer();
    Biometria.simularDisponible = () async => true;
    ajustes.usarBiometrico = true;
    await ajustes.definirPin(_pin);
    await ajustes.guardar(bloqueo: true);
  });

  tearDown(() {
    Biometria.restablecer();
    ajustes.bloqueoActivo = false;
    ajustes.usarBiometrico = true;
  });

  testWidgets('con el bloqueo activo, la fila abre la pantalla de seguridad', (
    tester,
  ) async {
    await _abrirSeguridad(tester);
    expect(find.byType(PantallaSeguridad), findsOneWidget);
    expect(find.byKey(const Key('ajuste-biometria')), findsOneWidget);
    expect(find.byKey(const Key('ajuste-cambiar-pin')), findsOneWidget);
    expect(find.byKey(const Key('ajuste-desactivar-bloqueo')), findsOneWidget);
  });

  group('biometria', () {
    testWidgets('apagarla pide el PIN actual y solo entonces la guarda', (
      tester,
    ) async {
      await _abrirSeguridad(tester);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );

      await _pulsar(tester, const Key('ajuste-biometria'));
      expect(find.byType(PantallaPedirPin), findsOneWidget);
      // Todavia no ha cambiado nada: se pide el PIN antes.
      expect(ajustes.usarBiometrico, isTrue);

      await _teclear(tester, _pin);
      expect(find.byType(PantallaPedirPin), findsNothing);
      expect(find.byType(PantallaSeguridad), findsOneWidget);
      expect(ajustes.usarBiometrico, isFalse);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      expect(
        (await SharedPreferences.getInstance()).getBool('biometrico'),
        isFalse,
      );
    });

    testWidgets('con el PIN actual incorrecto no cambia nada', (tester) async {
      await _abrirSeguridad(tester);
      await _pulsar(tester, const Key('ajuste-biometria'));

      await _teclear(tester, '000111');
      expect(find.byType(PantallaPedirPin), findsOneWidget);
      expect(
        find.text('PIN incorrecto. Te quedan 2 intentos.'),
        findsOneWidget,
      );
      expect(ajustes.usarBiometrico, isTrue);
      expect(
        (await SharedPreferences.getInstance()).getBool('biometrico'),
        isNull,
      );

      // Salir sin acertar tampoco la cambia.
      await tester.pageBack();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PantallaSeguridad), findsOneWidget);
      expect(ajustes.usarBiometrico, isTrue);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
    });

    testWidgets('volver a activarla tambien pide el PIN', (tester) async {
      ajustes.usarBiometrico = false;
      await _abrirSeguridad(tester);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );

      await _pulsar(tester, const Key('ajuste-biometria'));
      expect(find.byType(PantallaPedirPin), findsOneWidget);
      await _teclear(tester, _pin);

      expect(ajustes.usarBiometrico, isTrue);
      expect(
        (await SharedPreferences.getInstance()).getBool('biometrico'),
        isTrue,
      );
    });

    testWidgets('sin sensor en el telefono el interruptor no se puede mover', (
      tester,
    ) async {
      Biometria.simularDisponible = () async => false;
      await _abrirSeguridad(tester);
      final fila = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(fila.onChanged, isNull);
      expect(fila.value, isFalse);
    });
  });

  group('cambiar el PIN', () {
    testWidgets('PIN actual correcto y uno nuevo: el viejo deja de valer', (
      tester,
    ) async {
      await _abrirSeguridad(tester);
      await _pulsar(tester, const Key('ajuste-cambiar-pin'));
      expect(find.byType(PantallaPedirPin), findsOneWidget);

      await _teclear(tester, _pin);
      expect(find.text('Elige un PIN'), findsOneWidget);

      await _teclear(tester, _nuevo);
      expect(find.text('Repítelo'), findsOneWidget);
      await _teclear(tester, _nuevo);

      expect(find.byType(PantallaSeguridad), findsOneWidget);
      expect(find.text('PIN cambiado.'), findsOneWidget);
      expect(ajustes.comprobarPin(_nuevo), isTrue);
      expect(ajustes.comprobarPin(_pin), isFalse);
      expect(ajustes.bloqueoActivo, isTrue);
    });

    testWidgets('PIN actual incorrecto: no se llega a elegir uno nuevo', (
      tester,
    ) async {
      await _abrirSeguridad(tester);
      await _pulsar(tester, const Key('ajuste-cambiar-pin'));

      await _teclear(tester, '000111');
      expect(find.text('Elige un PIN'), findsNothing);
      expect(find.byType(PantallaPedirPin), findsOneWidget);
      expect(
        find.text('PIN incorrecto. Te quedan 2 intentos.'),
        findsOneWidget,
      );
      expect(ajustes.comprobarPin(_pin), isTrue);
    });

    testWidgets('el PIN actual incorrecto cuenta contra el limite de tres', (
      tester,
    ) async {
      await _abrirSeguridad(tester);
      await _pulsar(tester, const Key('ajuste-cambiar-pin'));

      for (var i = 0; i < 3; i++) {
        await _teclear(tester, '000111');
      }
      expect(
        find.textContaining('Demasiados intentos. Espera'),
        findsOneWidget,
      );
      // Ni acertando entra durante la espera, y el contador esta en disco.
      await _teclear(tester, _pin);
      expect(find.text('Elige un PIN'), findsNothing);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt('pin_fallos'), 3);
      expect(p.getInt('pin_espera_ms'), isNotNull);
    });

    testWidgets('elegir el PIN nuevo borra los fallos del anterior', (
      tester,
    ) async {
      final p = await SharedPreferences.getInstance();
      await p.setInt('pin_fallos', 2);
      await _abrirSeguridad(tester);
      await _pulsar(tester, const Key('ajuste-cambiar-pin'));
      await _teclear(tester, _pin);
      await _teclear(tester, _nuevo);
      await _teclear(tester, _nuevo);

      expect(p.getInt('pin_fallos'), isNull);
      expect(ajustes.comprobarPin(_nuevo), isTrue);
    });

    testWidgets('abandonar la pantalla de PIN nuevo conserva el actual', (
      tester,
    ) async {
      await _abrirSeguridad(tester);
      await _pulsar(tester, const Key('ajuste-cambiar-pin'));
      await _teclear(tester, _pin);
      expect(find.text('Elige un PIN'), findsOneWidget);

      await tester.pageBack();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PantallaSeguridad), findsOneWidget);
      expect(ajustes.comprobarPin(_pin), isTrue);
      expect(find.text('PIN cambiado.'), findsNothing);
    });
  });

  group('desactivar el bloqueo', () {
    testWidgets('pide confirmacion y, si se acepta, quita el PIN', (
      tester,
    ) async {
      await _abrirSeguridad(tester);
      await _pulsar(tester, const Key('ajuste-desactivar-bloqueo'));
      expect(find.text('¿Desactivar el bloqueo?'), findsOneWidget);

      await tester.tap(find.text('Cancelar'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(ajustes.bloqueoActivo, isTrue);

      await _pulsar(tester, const Key('ajuste-desactivar-bloqueo'));
      await tester.tap(find.text('Desactivar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(ajustes.bloqueoActivo, isFalse);
      expect(ajustes.comprobarPin(_pin), isFalse);
      expect(find.byType(PantallaSeguridad), findsNothing);
    });
  });

  testWidgets('sin bloqueo, la fila lleva a crear el PIN', (tester) async {
    await ajustes.quitarBloqueo();
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: temaAulaRemota(false),
        home: PantallaCuenta(onCerrarSesion: () async {}),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Bloqueo por PIN y biometría'));
    await tester.tap(find.text('Bloqueo por PIN y biometría'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PantallaCrearPin), findsOneWidget);
    expect(find.byType(PantallaSeguridad), findsNothing);
  });
}
