// Pruebas de la densidad del prototipo: una tarjeta con filas en Sistema y
// Escritorios, color de estado solo en lo que no va bien, iniciales que
// distinguen, y nada que se desborde a 320 px con texto al 130 %.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';
import 'package:aula_remota/vista_previa.dart';

import 'ayudas_supabase.dart';

const _estado = EstadoAula(
  estado: 'warn',
  estadoTexto: 'Atención',
  recursos: Recursos(
    cpu: Porcentaje(porCiento: 63),
    memoria: Memoria(porCiento: 85, usadaMb: 871, totalMb: 1024),
    disco: Disco(porCiento: 41, usadoGb: 12, totalGb: 30),
    arranque: Arranque(texto: '2 h 14 min'),
  ),
  servicios: [
    Servicio(
      nombre: 'Servidor',
      clave: 'ec2',
      estado: 'ok',
      estadoTexto: 'Operativo',
    ),
    Servicio(
      nombre: 'Caddy',
      clave: 'caddy',
      estado: 'ok',
      estadoTexto: 'Operativo',
    ),
    Servicio(
      nombre: 'Portal',
      clave: 'guacamole',
      estado: 'ok',
      estadoTexto: 'Operativo',
    ),
    Servicio(
      nombre: 'Traductor',
      clave: 'guacd',
      estado: 'ok',
      estadoTexto: 'Operativo',
    ),
    Servicio(
      nombre: 'Base de datos',
      clave: 'mariadb',
      estado: 'warn',
      estadoTexto: 'Lenta',
    ),
    Servicio(
      nombre: 'Escritorios',
      clave: 'vnc',
      estado: 'ok',
      estadoTexto: 'Operativo',
    ),
  ],
  sesiones: Sesiones(
    limite: 4,
    conexiones: [
      Conexion(
        conexion: 'PC-Alumno-1',
        activa: true,
        usuario: 'alumno1',
        propietario: 'alumno1',
        desdeTexto: 'hace 47 min',
        estado: 'live',
        estadoTexto: 'En uso',
      ),
      Conexion(
        conexion: 'PC-Alumno-2',
        activa: true,
        usuario: 'alumno2',
        propietario: 'alumno2',
        desdeTexto: 'hace 12 min',
        estado: 'live',
        estadoTexto: 'En uso',
      ),
      Conexion(
        conexion: 'PC-Maestro-1',
        activa: true,
        congelado: true,
        propietario: 'maestro1',
        desdeTexto: 'hace 5 min',
        estado: 'warn',
        estadoTexto: 'Congelado',
      ),
      Conexion(conexion: 'PC-Alumno-3', estado: 'mute', estadoTexto: 'Libre'),
    ],
  ),
);

Widget _panel(int tab, {double escala = 1, bool oscuro = false}) => MaterialApp(
  theme: temaAulaRemota(oscuro),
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

Color _colorDe(WidgetTester tester, String texto) {
  final t = tester.widget<Text>(find.text(texto).first);
  return t.style!.color!;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ajustes.servidor = 'https://x.test';
    ajustes.token = 't';
    ajustes.usuario = 'admin';
    sesionAdminSupabase();
    ajustes.oscuro = false;
  });

  testWidgets('Sistema: una tarjeta con seis filas planas de unos 59 px', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_panel(1));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Servicios'), findsOneWidget);
    expect(find.text('1 necesita atención'), findsOneWidget);
    // Los seis entran en pantalla sin desplazarse.
    for (final n in [
      'Servidor',
      'Caddy',
      'Portal',
      'Traductor',
      'Base de datos',
      'Escritorios',
    ]) {
      expect(find.text(n), findsWidgets, reason: n);
    }
    final y1 = tester.getTopLeft(find.text('Servidor').first).dy;
    final y2 = tester.getTopLeft(find.text('Caddy').first).dy;
    expect(y2 - y1, closeTo(59, 1.5));
    expect(find.byType(ExpansionTile), findsNothing);
  });

  testWidgets(
    'Sistema: "Operativo" va en gris y solo lo que falla se colorea',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_panel(1));
      await tester.pump(const Duration(milliseconds: 300));

      expect(_colorDe(tester, 'Operativo'), Tono.claro.text2);
      expect(_colorDe(tester, 'Lenta'), Tono.claro.warnOn);
    },
  );

  testWidgets('Sistema: tocar la fila abre el detalle (acordeón)', (
    tester,
  ) async {
    conDetalle() => EstadoAula(
      servicios: [
        const Servicio(
          nombre: 'Portal',
          clave: 'guacamole',
          estado: 'ok',
          estadoTexto: 'Operativo',
          descripcion: 'La página donde entran alumnos y maestros.',
          puerto: '8080',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: temaAulaRemota(false),
        home: PanelNuevo(
          api: Api('https://x.test', 't'),
          datosIniciales: conDetalle(),
          cargarAlIniciar: false,
          tabInicial: 1,
          onSesionCaducada: (_) async {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('La página donde entran alumnos y maestros.'),
      findsNothing,
    );
    await tester.tap(find.text('Portal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.text('La página donde entran alumnos y maestros.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'Escritorios: una tarjeta, iniciales A1 A2 M1 A3 y punto de estado',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_panel(2));
      await tester.pump(const Duration(milliseconds: 300));

      for (final i in ['A1', 'A2', 'M1', 'A3']) {
        expect(find.text(i), findsOneWidget, reason: i);
      }
      expect(find.text('· alumno1 · hace 47 min'), findsOneWidget);
      // En uso va en gris; congelado, ámbar; libre, apagado.
      expect(_colorDe(tester, 'En uso'), Tono.claro.text2);
      expect(_colorDe(tester, 'Congelado'), Tono.claro.warnOn);
      expect(_colorDe(tester, 'Libre'), Tono.claro.text3);
      expect(find.text('2 en uso · 1 congelado · 1 libre'), findsOneWidget);
    },
  );

  testWidgets('Escritorios: sin forma de sacar iniciales distintas, icono', (
    tester,
  ) async {
    const datos = EstadoAula(
      sesiones: Sesiones(
        limite: 2,
        conexiones: [
          Conexion(
            conexion: 'Escritorio',
            estado: 'mute',
            estadoTexto: 'Libre',
          ),
          Conexion(conexion: 'PC-Lab-A', estado: 'mute', estadoTexto: 'Libre'),
          Conexion(conexion: 'PC-Lab-B', estado: 'mute', estadoTexto: 'Libre'),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: temaAulaRemota(false),
        home: PanelNuevo(
          api: Api('https://x.test', 't'),
          datosIniciales: datos,
          cargarAlIniciar: false,
          tabInicial: 2,
          onSesionCaducada: (_) async {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    // Sin guion: icono. "PC-Lab-A" y "PC-Lab-B" darían las dos "LA": icono.
    expect(find.text('LA'), findsNothing);
    expect(find.byIcon(Icons.desktop_windows_outlined), findsNWidgets(3));
  });

  for (final oscuro in [false, true]) {
    for (final tab in [0, 1, 2]) {
      testWidgets(
        'a 320 px y texto 1,3 la pestaña $tab no se desborda (oscuro: $oscuro)',
        (tester) async {
          tester.view.physicalSize = const Size(320, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(_panel(tab, escala: 1.3, oscuro: oscuro));
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'Acceso: campo de 64 con etiqueta dentro, círculo de 64, casilla y enlace a la izquierda',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: temaAulaRemota(false),
          home: PantallaAcceso(onEntrar: (_, _) async {}),
        ),
      );
      await tester.pump();

      final usuario = find.byKey(const Key('campo-usuario'));
      await tester.enterText(usuario, 'admin');
      await tester.pump();
      // La etiqueta sigue visible con el campo lleno: es un texto aparte del
      // valor, dentro de la caja.
      expect(find.text('Usuario'), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('caja-usuario'))).height, 64);
      final entrar = tester.getRect(find.byKey(const Key('boton-entrar')));
      expect(entrar.width, 64);
      expect(entrar.height, 64);
      // Casilla y enlace a la izquierda, el círculo solo a la derecha y debajo
      // de los campos.
      final casilla = tester.getRect(find.byKey(const Key('casilla-acceso')));
      final enlace = tester.getRect(find.text('¿No puedes entrar?'));
      final contrasena = tester.getRect(
        find.byKey(const Key('caja-contrasena')),
      );
      expect(entrar.top, greaterThan(contrasena.bottom));
      expect(entrar.center.dx, greaterThan(390 / 2));
      expect(casilla.right, lessThan(entrar.left));
      expect(enlace.right, lessThan(entrar.left));
      expect(enlace.top, greaterThan(casilla.bottom));
      // Objetivos táctiles de 44: el ojo se dibuja de 18 y la caja sigue en 64.
      expect(
        tester.getSize(find.byTooltip('Mostrar la contraseña')),
        const Size(44, 44),
      );
      expect(
        tester.getSize(find.byKey(const Key('caja-contrasena'))).height,
        64,
      );
      expect(
        tester
            .getSize(find.widgetWithText(TextButton, '¿No puedes entrar?'))
            .height,
        greaterThanOrEqualTo(44),
      );
    },
  );

  testWidgets('la vista previa mueve ajustes.oscuro, lo que lee Cuenta', (
    tester,
  ) async {
    ajustes.oscuro = false;
    await tester.pumpWidget(const VistaPrevia());
    expect(
      Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
      Brightness.light,
    );
    await tester.tap(find.byTooltip('Pasar a oscuro'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).theme!.brightness,
      Brightness.dark,
    );
    expect(find.byTooltip('Pasar a claro'), findsOneWidget);
    // Y al revés: si Cuenta cambia el ajuste, la vista previa lo sigue.
    await tester.runAsync(() => ajustes.guardar(o: false));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byTooltip('Pasar a oscuro'), findsOneWidget);
  });
}
