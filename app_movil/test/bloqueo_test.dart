// Pruebas de la pantalla de bloqueo: PIN correcto e incorrecto, limite de tres
// intentos que sobrevive al reinicio de la app, camino de la biometria,
// etiquetas de accesibilidad y maquetacion en los dos bordes del rango.
//
// La biometria real no existe en el entorno de pruebas: Biometria.simular*
// hace de sensor. Lo que se prueba es lo que la app hace con el si o el no.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/bloqueo.dart';
import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/nucleo.dart';

const _pin = '482916';

Widget _marco(Widget hijo, {bool oscuro = false, double escala = 1}) =>
    MaterialApp(
      theme: temaAulaRemota(oscuro),
      builder: (c, h) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(escala)),
        child: h!,
      ),
      home: hijo,
    );

Future<void> _teclear(WidgetTester t, String digitos) async {
  for (final d in digitos.split('')) {
    // A 320 px y texto al 130 % la pantalla se desplaza: la tecla puede estar
    // por debajo del borde, igual que la tendria que buscar una persona.
    await t.ensureVisible(find.text(d));
    await t.tap(find.text(d));
    await t.pump();
  }
  await t.pump();
}

/// Abre la pantalla y deja pasar la lectura de lo guardado.
Future<void> _abrir(
  WidgetTester t,
  VoidCallback onEntrar, {
  bool oscuro = false,
  double escala = 1,
}) async {
  await t.pumpWidget(
    _marco(
      PantallaBloqueo(onEntrar: onEntrar),
      oscuro: oscuro,
      escala: escala,
    ),
  );
  await t.pump();
  await t.pump();
}

Future<SharedPreferences> _prefs() => SharedPreferences.getInstance();

/// Lo que hay en el telefono ahora, para "reiniciar la app" sin perderlo.
Future<Map<String, Object>> _guardado() async {
  final p = await _prefs();
  return {for (final k in p.getKeys()) k: p.get(k)!};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Biometria.restablecer();
    // Sin sensor: la pantalla arranca directamente en el teclado.
    Biometria.simularDisponible = () async => false;
    ajustes.usarBiometrico = true;
    await ajustes.definirPin(_pin);
  });

  tearDown(Biometria.restablecer);

  group('PIN', () {
    testWidgets('el PIN correcto entra una sola vez', (tester) async {
      var entradas = 0;
      await _abrir(tester, () => entradas++);
      expect(find.text('Escribe tu PIN de 6 dígitos.'), findsOneWidget);

      await _teclear(tester, _pin);
      expect(entradas, 1);
      expect(find.textContaining('PIN incorrecto'), findsNothing);
    });

    testWidgets('un PIN incorrecto avisa, vacia los puntos y no entra', (
      tester,
    ) async {
      var entradas = 0;
      await _abrir(tester, () => entradas++);

      await _teclear(tester, '000111');
      expect(entradas, 0);
      expect(
        find.text('PIN incorrecto. Te quedan 2 intentos.'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('0 de 6 dígitos'), findsOneWidget);

      await _teclear(tester, '000222');
      expect(find.text('PIN incorrecto. Te queda 1 intento.'), findsOneWidget);
      expect(entradas, 0);

      // Tras equivocarse se puede acertar mientras queden intentos.
      await _teclear(tester, _pin);
      expect(entradas, 1);
    });

    testWidgets('borrar quita el ultimo digito', (tester) async {
      final sem = tester.ensureSemantics();
      await _abrir(tester, () {});
      await _teclear(tester, '123');
      expect(find.bySemanticsLabel('3 de 6 dígitos'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.backspace_outlined));
      await tester.pump();
      expect(find.bySemanticsLabel('2 de 6 dígitos'), findsOneWidget);
      sem.dispose();
    });
  });

  group('limite de tres intentos', () {
    testWidgets('tres fallos dejan espera, teclado apagado y todo guardado', (
      tester,
    ) async {
      var entradas = 0;
      await _abrir(tester, () => entradas++);

      for (var i = 0; i < 3; i++) {
        await _teclear(tester, '000111');
      }
      expect(
        find.textContaining('Demasiados intentos. Espera'),
        findsOneWidget,
      );

      // En espera ni siquiera el PIN correcto entra: el teclado no responde.
      await _teclear(tester, _pin);
      expect(entradas, 0);
      expect(find.bySemanticsLabel('0 de 6 dígitos'), findsOneWidget);

      final p = await _prefs();
      expect(p.getInt('pin_fallos'), 3);
      final hasta = p.getInt('pin_espera_ms')!;
      expect(
        hasta,
        greaterThan(DateTime.now().millisecondsSinceEpoch + 10 * 1000),
      );
    });

    testWidgets('el limite sobrevive a cerrar y reabrir la app (APP-04)', (
      tester,
    ) async {
      var entradas = 0;
      await _abrir(tester, () => entradas++);
      for (var i = 0; i < 3; i++) {
        await _teclear(tester, '000111');
      }
      expect(find.textContaining('Demasiados intentos'), findsOneWidget);

      // Se cierra la app: la pantalla muere y el proceso entero se reinicia.
      // Lo unico que sobrevive es lo escrito en el telefono; el PIN tambien.
      await tester.pumpWidget(const SizedBox());
      final disco = await _guardado();
      expect(disco, contains('pin_fallos'));
      SharedPreferences.setMockInitialValues(disco);
      expect(disco, contains('pin_hash'));
      expect(disco, contains('pin_sal'));

      await _abrir(tester, () => entradas++);
      expect(
        find.textContaining('Demasiados intentos. Espera'),
        findsOneWidget,
      );

      // El cuarto intento sigue bloqueado, aunque sea el PIN bueno.
      await _teclear(tester, _pin);
      expect(entradas, 0);
    });

    testWidgets('con la espera ya cumplida se puede teclear y entrar', (
      tester,
    ) async {
      final p = await _prefs();
      await p.setInt('pin_fallos', 3);
      await p.setInt(
        'pin_espera_ms',
        DateTime.now()
            .subtract(const Duration(seconds: 5))
            .millisecondsSinceEpoch,
      );
      var entradas = 0;
      await _abrir(tester, () => entradas++);
      expect(find.textContaining('Demasiados intentos'), findsNothing);

      await _teclear(tester, _pin);
      expect(entradas, 1);
      // Acertar deja el contador a cero, tambien en el telefono.
      await tester.pump();
      final despues = await _prefs();
      expect(despues.getInt('pin_fallos'), isNull);
      expect(despues.getInt('pin_espera_ms'), isNull);
    });

    testWidgets('un fallo tras cumplir la espera la alarga', (tester) async {
      final p = await _prefs();
      await p.setInt('pin_fallos', 3);
      await p.setInt(
        'pin_espera_ms',
        DateTime.now()
            .subtract(const Duration(seconds: 5))
            .millisecondsSinceEpoch,
      );
      await _abrir(tester, () {});
      await _teclear(tester, '000111');

      final despues = await _prefs();
      expect(despues.getInt('pin_fallos'), 4);
      // 30 s: el doble que la primera espera de 15 s.
      final falta =
          despues.getInt('pin_espera_ms')! -
          DateTime.now().millisecondsSinceEpoch;
      expect(falta, inInclusiveRange(20 * 1000, 31 * 1000));
    });

    test('la espera crece y tiene techo de cinco minutos', () {
      expect(LimitePin.esperaTras(2), Duration.zero);
      expect(LimitePin.esperaTras(3), const Duration(seconds: 15));
      expect(LimitePin.esperaTras(4), const Duration(seconds: 30));
      expect(LimitePin.esperaTras(5), const Duration(seconds: 60));
      expect(LimitePin.esperaTras(7), const Duration(seconds: 240));
      expect(LimitePin.esperaTras(8), const Duration(seconds: 300));
      expect(LimitePin.esperaTras(500), const Duration(seconds: 300));
    });
  });

  group('biometria', () {
    setUp(() {
      Biometria.simularDisponible = () async => true;
    });

    testWidgets('si el sensor valida, entra sin pedir el PIN', (tester) async {
      var entradas = 0;
      final motivos = <String>[];
      Biometria.simularPedir = (motivo) async {
        motivos.add(motivo);
        return (true, null);
      };
      await _abrir(tester, () => entradas++);

      expect(motivos, ['Entra a Aula Remota']);
      expect(entradas, 1);
    });

    testWidgets('si el sensor no reconoce, cae al teclado con el motivo', (
      tester,
    ) async {
      var entradas = 0;
      Biometria.simularPedir = (_) async =>
          (false, 'No se reconoció. Intenta otra vez o usa tu PIN.');
      await _abrir(tester, () => entradas++);

      expect(entradas, 0);
      expect(
        find.text('No se reconoció. Intenta otra vez o usa tu PIN.'),
        findsOneWidget,
      );
      expect(find.text('Escribe tu PIN de 6 dígitos.'), findsOneWidget);
      // El PIN sigue siendo el respaldo.
      await _teclear(tester, _pin);
      expect(entradas, 1);
    });

    testWidgets('cancelar el sensor deja el teclado sin mensaje de error', (
      tester,
    ) async {
      Biometria.simularPedir = (_) async => (false, null);
      await _abrir(tester, () {});
      expect(find.text('Escribe tu PIN de 6 dígitos.'), findsOneWidget);
      expect(find.textContaining('No se'), findsNothing);
    });

    testWidgets('desactivada en ajustes, no se lanza ni se ofrece', (
      tester,
    ) async {
      ajustes.usarBiometrico = false;
      var pedidas = 0;
      Biometria.simularPedir = (_) async {
        pedidas++;
        return (true, null);
      };
      await _abrir(tester, () {});

      expect(pedidas, 0);
      expect(find.text('Escribe tu PIN de 6 dígitos.'), findsOneWidget);
      expect(find.textContaining('Usar '), findsNothing);
    });

    testWidgets('validar con el sensor reinicia los intentos fallidos', (
      tester,
    ) async {
      final p = await _prefs();
      await p.setInt('pin_fallos', 2);
      var intento = 0;
      // La primera vez el sensor falla y se ve el teclado; la segunda valida.
      Biometria.simularPedir = (_) async => (++intento > 1, null);
      var entradas = 0;
      await _abrir(tester, () => entradas++);
      expect(entradas, 0);

      await tester.tap(find.textContaining('Usar '));
      await tester.pump();
      await tester.pump();
      expect(entradas, 1);
      expect((await _prefs()).getInt('pin_fallos'), isNull);
    });

    testWidgets('el sensor no se puede usar durante la espera', (tester) async {
      final p = await _prefs();
      await p.setInt('pin_fallos', 3);
      await p.setInt(
        'pin_espera_ms',
        DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch,
      );
      Biometria.simularPedir = (_) async => (false, null);
      await _abrir(tester, () {});

      final boton = tester.widget<TextButton>(
        find.ancestor(
          of: find.textContaining('Usar '),
          matching: find.byWidgetPredicate((w) => w is TextButton),
        ),
      );
      expect(boton.onPressed, isNull);
    });
  });

  group('accesibilidad', () {
    /// Nodos con accion de pulsar que no dicen que son: un lector de pantalla
    /// los anunciaria como "boton" a secas.
    List<String> mudos(WidgetTester t) {
      final raiz = t.getSemantics(find.byType(PantallaBloqueo));
      final mudos = <String>[];
      void ver(SemanticsNode n) {
        final d = n.getSemanticsData();
        if (d.hasAction(SemanticsAction.tap) &&
            d.label.trim().isEmpty &&
            d.value.trim().isEmpty) {
          mudos.add('nodo ${n.id} ${n.rect}');
        }
        n.visitChildren((h) {
          ver(h);
          return true;
        });
      }

      ver(raiz);
      return mudos;
    }

    testWidgets('cada tecla, la de borrar y los puntos tienen nombre', (
      tester,
    ) async {
      final sem = tester.ensureSemantics();
      await _abrir(tester, () {});

      for (var d = 0; d <= 9; d++) {
        expect(
          find.bySemanticsLabel('Dígito $d'),
          findsOneWidget,
          reason: 'la tecla $d necesita su etiqueta',
        );
      }
      expect(find.bySemanticsLabel('Borrar el último dígito'), findsOneWidget);
      expect(find.bySemanticsLabel('0 de 6 dígitos'), findsOneWidget);
      expect(mudos(tester), isEmpty);

      // Los puntos cuentan en voz alta lo que se lleva escrito.
      await _teclear(tester, '48');
      expect(find.bySemanticsLabel('2 de 6 dígitos'), findsOneWidget);
      sem.dispose();
    });

    testWidgets('las teclas se pueden activar por accesibilidad', (
      tester,
    ) async {
      final sem = tester.ensureSemantics();
      var entradas = 0;
      await _abrir(tester, () => entradas++);

      // Es lo que hace TalkBack con una doble pulsacion.
      for (final d in _pin.split('')) {
        tester.semantics.tap(find.semantics.byLabel('Dígito $d'));
        await tester.pump();
      }
      await tester.pump();
      expect(entradas, 1);
      sem.dispose();
    });

    testWidgets('durante la espera las teclas figuran como desactivadas', (
      tester,
    ) async {
      final sem = tester.ensureSemantics();
      final p = await _prefs();
      await p.setInt('pin_fallos', 3);
      await p.setInt(
        'pin_espera_ms',
        DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch,
      );
      await _abrir(tester, () {});

      final nodo = tester.getSemantics(find.bySemanticsLabel('Dígito 5'));
      expect(nodo.getSemanticsData().flagsCollection.isEnabled, isFalse);
      expect(nodo.getSemanticsData().flagsCollection.isButton, isTrue);
      sem.dispose();
    });

    testWidgets('la pantalla de entrada por sensor tambien tiene nombres', (
      tester,
    ) async {
      final sem = tester.ensureSemantics();
      Biometria.simularDisponible = () async => true;
      // El sensor queda "pensando": se ve la pantalla previa al teclado.
      Biometria.simularPedir = (_) => Completer<(bool, String?)>().future;
      await _abrir(tester, () {});

      expect(mudos(tester), isEmpty);
      sem.dispose();
    });
  });

  group('maquetacion de 320 a 430 px', () {
    for (final ancho in [320.0, 430.0]) {
      for (final oscuro in [false, true]) {
        for (final escala in [1.0, 1.3]) {
          testWidgets(
            'bloqueo a $ancho px, texto $escala, oscuro: $oscuro, sin desbordes',
            (tester) async {
              tester.view.physicalSize = Size(ancho, ancho == 320 ? 640 : 932);
              tester.view.devicePixelRatio = 1;
              addTearDown(tester.view.reset);
              await _abrir(tester, () {}, oscuro: oscuro, escala: escala);
              await _teclear(tester, '000');
              expect(tester.takeException(), isNull);

              // Con el aviso de espera, que es el contenido mas alto.
              for (var i = 0; i < 3; i++) {
                await _teclear(tester, '000111');
              }
              expect(
                find.textContaining('Demasiados intentos'),
                findsOneWidget,
              );
              expect(tester.takeException(), isNull);
              await tester.pumpWidget(const SizedBox());
            },
          );
        }
      }
    }
  });
}
