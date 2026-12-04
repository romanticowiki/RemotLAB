// Lo que se decidió en el rediseño del acceso (maqueta-login.html) y no debe
// perderse: sin bloque de marca, iconos de la barra de estado por tema,
// acento teal profundo en claro y turquesa en oscuro, y sin desbordes con
// teclado o texto grande.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aula_remota/colores_acceso.dart';
import 'package:aula_remota/main.dart' show ajustes, temaAulaRemota;
import 'package:aula_remota/pantallas.dart';

Future<void> _montar(
  WidgetTester tester, {
  bool oscuro = false,
  Size tamano = const Size(360, 800),
  double escala = 1.0,
  EdgeInsets teclado = EdgeInsets.zero,
  EdgeInsets barras = EdgeInsets.zero,
  Widget? pantalla,
}) async {
  tester.view.physicalSize = tamano;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final previo = ajustes.servidor;
  ajustes.servidor = 'https://lab.aulasremotas.net';
  addTearDown(() => ajustes.servidor = previo);
  await tester.pumpWidget(
    MaterialApp(
      theme: temaAulaRemota(oscuro),
      builder: (c, hijo) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
          textScaler: TextScaler.linear(escala),
          viewInsets: teclado,
          padding: barras,
        ),
        child: hijo!,
      ),
      home: pantalla ?? PantallaAcceso(onEntrar: (_, _) async {}),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('Acceso no lleva el bloque de marca; Bienvenida sí', (
    tester,
  ) async {
    await _montar(tester);
    expect(find.text('Aula Remota'), findsNothing);
    expect(find.byIcon(Icons.desktop_windows_outlined), findsNothing);
    expect(find.text('Inicia sesión'), findsOneWidget);

    await _montar(
      tester,
      pantalla: PantallaBienvenida(onContinuar: () async {}),
    );
    expect(find.text('Aula Remota'), findsOneWidget);
  });

  for (final arriba in [0.0, 34.0]) {
    testWidgets('el título queda por debajo de la ola con inset superior '
        '$arriba', (tester) async {
      await _montar(tester, barras: EdgeInsets.only(top: arriba, bottom: 20));
      // La ola baja como mucho hasta barras.top + 224 (su punto más bajo,
      // por la izquierda). Se fija la relación y no el número: si alguien
      // mueve la curva o el hueco, el título no puede volver a pegarse a ella.
      final puntoMasBajoDeLaOla = arriba + 224;
      final titulo = tester.getRect(find.text('Inicia sesión'));
      expect(titulo.top, greaterThanOrEqualTo(puntoMasBajoDeLaOla + 12));
    });
  }

  testWidgets('el subtítulo conserva su texto', (tester) async {
    await _montar(tester);
    expect(
      find.text('Usa el mismo usuario con el que abres tu escritorio.'),
      findsOneWidget,
    );
  });

  for (final (oscuro, iconos, ios) in [
    (false, Brightness.dark, Brightness.light),
    (true, Brightness.light, Brightness.dark),
  ]) {
    testWidgets(
      'barra de estado en ${oscuro ? 'oscuro' : 'claro'}: iconos $iconos en '
      'Android y $ios en iOS',
      (tester) async {
        await _montar(tester, oscuro: oscuro);
        final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.ancestor(
            of: find.byType(Scaffold),
            matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
          ),
        );
        expect(region.value.statusBarIconBrightness, iconos);
        expect(region.value.statusBarBrightness, ios);
      },
    );
  }

  for (final (oscuro, esperado) in [
    (false, const Color(0xFF006B7C)),
    (true, const Color(0xFF00B4D8)),
  ]) {
    testWidgets(
      'botón y casilla en ${oscuro ? 'turquesa (oscuro)' : 'teal profundo (claro)'}',
      (tester) async {
        await _montar(tester, oscuro: oscuro);
        final boton = tester.widget<IconButton>(
          find.byKey(const Key('boton-entrar')),
        );
        expect(boton.style!.backgroundColor!.resolve({}), esperado);
        final casilla = tester.widget<Container>(
          find.byKey(const Key('casilla-acceso')),
        );
        expect((casilla.decoration! as BoxDecoration).color, esperado);
        // Y es lo que declara la paleta, no un valor suelto.
        expect(
          (oscuro ? ColoresAcceso.oscuro : ColoresAcceso.claro).accion,
          esperado,
        );
      },
    );
  }

  testWidgets('la casilla se desmarca al tocar la fila y el ojo cambia', (
    tester,
  ) async {
    await _montar(tester);
    await tester.tap(find.text('Mantener la sesión abierta'));
    await tester.pump();
    final casilla = tester.widget<Container>(
      find.byKey(const Key('casilla-acceso')),
    );
    expect((casilla.decoration! as BoxDecoration).color, isNull);
    await tester.tap(find.byTooltip('Mostrar la contraseña'));
    await tester.pump();
    expect(find.byTooltip('Ocultar la contraseña'), findsOneWidget);
  });

  testWidgets('sin servidor guardado aparece el campo Servidor', (
    tester,
  ) async {
    await _montar(tester);
    expect(find.byKey(const Key('campo-servidor')), findsNothing);
    ajustes.servidor = '';
    await tester.pumpWidget(
      MaterialApp(
        theme: temaAulaRemota(false),
        home: PantallaAcceso(onEntrar: (_, _) async {}),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('campo-servidor')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('caja-servidor'))).height,
      tester.getSize(find.byKey(const Key('caja-usuario'))).height,
    );
  });

  testWidgets('el mensaje inicial se muestra', (tester) async {
    await _montar(
      tester,
      pantalla: PantallaAcceso(
        onEntrar: (_, _) async {},
        mensajeInicial: 'Tu sesión caducó.',
      ),
    );
    expect(find.text('Tu sesión caducó.'), findsOneWidget);
  });

  testWidgets('el error de un campo sale bajo la caja en el color del aviso', (
    tester,
  ) async {
    await _montar(tester);
    await tester.tap(find.byKey(const Key('boton-entrar')));
    await tester.pump();
    final texto = tester.widget<Text>(find.text('Escribe tu usuario.'));
    expect(texto.style!.color, ColoresAcceso.claro.avisoTexto);
    // Con el error la caja no crece: el borde grueso se come el relleno.
    expect(tester.getSize(find.byKey(const Key('caja-usuario'))).height, 64);
  });

  for (final oscuro in [false, true]) {
    for (final escala in [1.0, 1.3]) {
      testWidgets('no desborda con el teclado abierto a escala $escala '
          '(${oscuro ? 'oscuro' : 'claro'})', (tester) async {
        await _montar(
          tester,
          oscuro: oscuro,
          escala: escala,
          tamano: const Size(360, 800),
          // Teclado de ~300: el viewport útil baja a 500.
          teclado: const EdgeInsets.only(bottom: 300),
        );
        expect(tester.takeException(), isNull);
        await tester.enterText(
          find.byKey(const Key('campo-contrasena')),
          'secreta',
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        // Con poco alto se desplaza hasta el botón en vez de recortarlo.
        await tester.ensureVisible(find.byKey(const Key('boton-entrar')));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('con TextScaler 1,3 a 320 de ancho no desborda', (tester) async {
    await _montar(tester, tamano: const Size(320, 640), escala: 1.3);
    expect(tester.takeException(), isNull);
  });
}
