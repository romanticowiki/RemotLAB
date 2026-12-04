// Maquetación de la pantalla de acceso (maqueta-login.html): el botón circular
// va solo abajo a la derecha, la casilla no se parte en cuatro líneas y, con
// poco alto o texto grande, la pantalla se desplaza en vez de desbordar.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aula_remota/main.dart' show ajustes, temaAulaRemota;
import 'package:aula_remota/pantallas.dart';

Future<void> _montar(
  WidgetTester tester,
  Size tamano, {
  double escala = 1.0,
}) async {
  tester.view.physicalSize = tamano;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: temaAulaRemota(false),
      builder: (c, hijo) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(escala)),
        child: hijo!,
      ),
      home: PantallaAcceso(onEntrar: (_, _) async {}),
    ),
  );
  await tester.pump();
}

final _boton = find.byKey(const Key('boton-entrar'));

int _lineas(WidgetTester tester, String texto) {
  final p = tester.renderObject<RenderParagraph>(find.text(texto));
  return (p.size.height / p.getMinIntrinsicHeight(double.infinity)).round();
}

void main() {
  for (final tamano in const [Size(390, 844), Size(360, 800)]) {
    testWidgets('Entrar queda en la mitad inferior a ${tamano.width.toInt()}'
        'x${tamano.height.toInt()}', (tester) async {
      await _montar(tester, tamano);
      final centro = tester.getCenter(_boton);
      expect(centro.dy, greaterThan(tamano.height / 2));
      // El banco de pruebas dibuja con la fuente Ahem (1 em por letra), más
      // ancha que la real: el título puede partirse y el contenido pasar del
      // alto. Se baja al final del desplazamiento, que es donde el botón
      // queda con su margen de 36.
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      // El Spacer empuja el botón al fondo: 36 de margen inferior, no más.
      expect(tamano.height - tester.getRect(_boton).bottom, closeTo(36, 0.5));
      expect(tester.getRect(_boton).right, closeTo(tamano.width - 28, 0.5));
      expect(tester.takeException(), isNull);
    });
  }

  for (final tamano in const [Size(360, 800), Size(390, 844)]) {
    testWidgets(
      'entre la contraseña y la casilla hay 24 y el botón queda debajo a '
      '${tamano.width.toInt()}x${tamano.height.toInt()}',
      (tester) async {
        // Con servidor ya guardado el campo «Servidor» no se dibuja: es el caso
        // normal del retrato, y el que deja más hueco.
        final previo = ajustes.servidor;
        ajustes.servidor = 'https://lab.aulasremotas.net';
        addTearDown(() => ajustes.servidor = previo);
        await _montar(tester, tamano);
        final casilla = tester.getRect(find.byKey(const Key('casilla-acceso')));
        final boton = tester.getRect(_boton);
        final contrasena = tester.getRect(
          find.byKey(const Key('caja-contrasena')),
        );
        expect(boton.top, greaterThan(casilla.bottom));
        // Se mide a la casilla dibujada (24), no al renglón de 44 de toque.
        expect(casilla.top - contrasena.bottom, closeTo(24, 0.5));
      },
    );
  }

  for (final escala in const [1.0, 1.3]) {
    testWidgets(
      'la etiqueta de la casilla ocupa como mucho dos líneas a $escala',
      (tester) async {
        await _montar(tester, const Size(360, 800), escala: escala);
        expect(
          _lineas(tester, 'Mantener la sesión abierta'),
          lessThanOrEqualTo(2),
        );
      },
    );
  }

  testWidgets('con texto al 130 % y poco alto se desplaza sin desbordar', (
    tester,
  ) async {
    await _montar(tester, const Size(360, 640), escala: 1.3);
    expect(tester.takeException(), isNull);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pump();
    expect(scroll.position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('el botón es un círculo de al menos 56 con nombre «Entrar»', (
    tester,
  ) async {
    final semantica = tester.ensureSemantics();
    await _montar(tester, const Size(390, 844));
    // Con la fuente Ahem del banco el contenido pasa del alto y el botón queda
    // bajo el pliegue (semántica oculta): se baja al final, como haría el dedo.
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first);
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    final tam = tester.getSize(_boton);
    expect(tam.width, greaterThanOrEqualTo(56));
    expect(tam.height, greaterThanOrEqualTo(56));
    // Sin la palabra a la vista, el lector de pantalla solo tiene este nombre.
    expect(find.bySemanticsLabel('Entrar'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Entrar')),
      matchesSemantics(
        label: 'Entrar',
        isButton: true,
        hasTapAction: true,
        hasEnabledState: true,
        isEnabled: true,
      ),
    );
    expect(find.byTooltip('Entrar'), findsOneWidget);
    semantica.dispose();
  });

  for (final tamano in const [Size(360, 800), Size(390, 844)]) {
    for (final escala in const [1.0, 1.3]) {
      testWidgets('sin desborde, y el botón cabe o se alcanza con scroll a '
          '${tamano.width.toInt()}x${tamano.height.toInt()} a $escala', (
        tester,
      ) async {
        await _montar(tester, tamano, escala: escala);
        expect(tester.takeException(), isNull);
        // O cabe entero, o la pantalla se desplaza: lo que no puede pasar es
        // que el círculo quede fuera sin poder llegar a él.
        final scroll = tester.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        if (scroll.position.maxScrollExtent == 0) {
          final r = tester.getRect(_boton);
          expect(r.bottom, lessThanOrEqualTo(tamano.height));
          expect(r.right, lessThanOrEqualTo(tamano.width));
        }
      });
    }
  }

  testWidgets('las medidas de la maqueta: márgenes, huecos, campos y botón', (
    tester,
  ) async {
    final previo = ajustes.servidor;
    ajustes.servidor = 'https://lab.aulasremotas.net';
    addTearDown(() => ajustes.servidor = previo);
    await _montar(tester, const Size(360, 800));
    final titulo = tester.getRect(find.text('Inicia sesión'));
    expect(titulo.left, 28);
    // Sin barras, el título arranca en y=240 (maqueta); el cuadro del texto incluye
    // el interlineado (34 * 1,15), así que su borde alto es el de la caja.
    expect(titulo.top, closeTo(240, 0.5));
    final sub = tester.getRect(
      find.text('Usa el mismo usuario con el que abres tu escritorio.'),
    );
    expect(sub.top - titulo.bottom, closeTo(12, 0.5));
    final usuario = tester.getRect(find.byKey(const Key('caja-usuario')));
    final clave = tester.getRect(find.byKey(const Key('caja-contrasena')));
    expect(usuario.top - sub.bottom, closeTo(32, 0.5));
    expect(usuario.height, 64);
    expect(clave.height, 64);
    expect(clave.top - usuario.bottom, 16);
    expect(usuario.left, 28);
    expect(usuario.right, 360 - 28);
    final casilla = tester.getRect(find.byKey(const Key('casilla-acceso')));
    expect(casilla.size, const Size(24, 24));
    final enlace = tester.getRect(find.text('¿No puedes entrar?'));
    expect(enlace.top - casilla.bottom, closeTo(20, 2));
    expect(tester.getSize(_boton), const Size(64, 64));
  });

  testWidgets('la etiqueta va DENTRO de la caja y encima del valor', (
    tester,
  ) async {
    await _montar(tester, const Size(360, 800));
    await tester.enterText(
      find.byKey(const Key('campo-usuario')),
      '2023371230',
    );
    await tester.pump();
    final caja = tester.getRect(find.byKey(const Key('caja-usuario')));
    final etiqueta = tester.getRect(find.text('Usuario'));
    final valor = tester.getRect(find.byKey(const Key('campo-usuario')));
    expect(caja.contains(etiqueta.topLeft), isTrue);
    expect(caja.contains(valor.bottomRight), isTrue);
    expect(etiqueta.bottom, lessThanOrEqualTo(valor.top));
  });

  testWidgets('las etiquetas siguen visibles con los campos llenos', (
    tester,
  ) async {
    await _montar(tester, const Size(360, 800));
    await tester.enterText(find.byKey(const Key('campo-usuario')), 'admin');
    await tester.enterText(
      find.byKey(const Key('campo-contrasena')),
      'secreta123',
    );
    await tester.pump();
    for (final (etiqueta, clave) in const [
      ('Usuario', 'campo-usuario'),
      ('Contraseña', 'campo-contrasena'),
    ]) {
      final campo = tester.getRect(find.byKey(Key(clave)));
      final texto = tester.getRect(find.text(etiqueta));
      // Encima del valor y no un texto de marcador que se borre al escribir.
      expect(texto.bottom, lessThanOrEqualTo(campo.top));
    }
    expect(find.text('admin'), findsOneWidget);
  });

  // Barras del sistema de un teléfono real: el banco de pruebas no las simula.
  // Las olas tienen que sangrar por detrás de ellas y el contenido no.
  Future<void> montarConBarras(WidgetTester tester, Widget pantalla) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final previo = ajustes.servidor;
    ajustes.servidor = 'https://lab.aulasremotas.net';
    addTearDown(() => ajustes.servidor = previo);
    await tester.pumpWidget(
      MaterialApp(
        theme: temaAulaRemota(false),
        builder: (c, hijo) => MediaQuery(
          data: MediaQuery.of(
            c,
          ).copyWith(padding: const EdgeInsets.only(top: 34, bottom: 20)),
          child: hijo!,
        ),
        home: pantalla,
      ),
    );
    await tester.pump();
  }

  Size tamanoCurvas(WidgetTester tester, String painter) => tester.getSize(
    find.byWidgetPredicate(
      (w) => w is CustomPaint && '${w.painter.runtimeType}' == painter,
    ),
  );

  testWidgets('acceso: las olas llenan 360x800 y el contenido respeta las '
      'barras', (tester) async {
    await montarConBarras(tester, PantallaAcceso(onEntrar: (_, _) async {}));
    // Alto: 800 como mínimo; con la fuente Ahem del banco el título se parte
    // y la pantalla crece.
    final olas = tamanoCurvas(tester, '_OlasAccesoPainter');
    expect(olas.width, 360);
    expect(olas.height, greaterThanOrEqualTo(800));
    // 34 de barra de estado + 240 de hueco hasta el título.
    expect(
      tester.getRect(find.text('Inicia sesión')).top,
      closeTo(34 + 240, 0.5),
    );
    // 36 de margen inferior + 20 del gesto.
    expect(tester.getRect(_boton).bottom, closeTo(olas.height - 20 - 36, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('bienvenida: las curvas llenan 360x800 y el contenido respeta '
      'las barras', (tester) async {
    await montarConBarras(tester, PantallaBienvenida(onContinuar: () async {}));
    expect(tamanoCurvas(tester, '_CurvasPainter'), const Size(360, 800));
    expect(
      tester.getRect(find.byIcon(Icons.desktop_windows_outlined)).top,
      greaterThanOrEqualTo(34),
    );
    expect(
      tester.getRect(find.byKey(const Key('bienvenida-continuar'))).bottom,
      lessThanOrEqualTo(780),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('bienvenida pide iconos claros en la barra de estado', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: temaAulaRemota(false),
        home: PantallaBienvenida(onContinuar: () async {}),
      ),
    );
    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.ancestor(
        of: find.byType(Scaffold),
        matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      ),
    );
    expect(region.value.statusBarIconBrightness, Brightness.light);
    expect(region.value.statusBarBrightness, Brightness.dark);
  });
}
