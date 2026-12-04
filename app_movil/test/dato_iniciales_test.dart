// Pruebas de las filas etiqueta/valor de los paneles desplegables (_Dato) y de
// las iniciales de la lista de escritorios con la vista de solo mirar.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

import 'ayudas_supabase.dart';

const _eventoLargo =
    'Encendido desde hace 4 d 06 h por el aviso del laboratorio';

Widget _panel(EstadoAula datos, int tab, double escala) => MaterialApp(
  theme: temaAulaRemota(false),
  builder: (c, h) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(escala)),
    child: h!,
  ),
  home: PanelNuevo(
    api: Api('https://x.test', 't'),
    datosIniciales: datos,
    cargarAlIniciar: false,
    tabInicial: tab,
    onSesionCaducada: (_) async {},
  ),
);

Future<void> _abrir(
  WidgetTester tester,
  EstadoAula datos,
  int tab,
  double escala,
  String titulo,
) async {
  tester.view.physicalSize = const Size(320, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_panel(datos, tab, escala));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.text(titulo));
  await tester.pump(const Duration(milliseconds: 400));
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

  const servidor = EstadoAula(
    servicios: [
      Servicio(
        nombre: 'Servidor',
        clave: 'ec2',
        estado: 'ok',
        estadoTexto: 'Operativo',
        evento: _eventoLargo,
        puerto: '443',
      ),
    ],
  );

  for (final escala in [1.0, 1.3]) {
    testWidgets('_Dato corto: valor al borde derecho (escala $escala)', (
      tester,
    ) async {
      await _abrir(tester, servidor, 1, escala, 'Servidor');
      final fila = find
          .ancestor(of: find.text('Puerto'), matching: find.byType(Row))
          .first;
      final valor = find.text('443');
      expect(tester.getTopRight(valor).dx, tester.getTopRight(fila).dx);
      // Una sola línea: etiqueta y valor a la misma altura.
      expect(
        tester.getTopLeft(valor).dy,
        closeTo(tester.getTopLeft(find.text('Puerto')).dy, escala == 1 ? 1 : 3),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('_Dato largo: apilado a la izquierda, sin desbordar '
        '(escala $escala)', (tester) async {
      await _abrir(tester, servidor, 1, escala, 'Servidor');
      final etiqueta = find.text('Último evento');
      final valor = find.text(_eventoLargo);
      expect(tester.getTopLeft(valor).dx, tester.getTopLeft(etiqueta).dx);
      expect(
        tester.getTopLeft(valor).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(etiqueta).dy),
      );
      expect(tester.takeException(), isNull);
    });
  }

  const unaSola = EstadoAula(
    sesiones: Sesiones(
      limite: 1,
      conexiones: [Conexion(conexion: 'PC-Alumno-1 (observar)')],
    ),
  );

  testWidgets('Iniciales: "PC-Alumno-1 (observar)" da A1', (tester) async {
    await tester.pumpWidget(_panel(unaSola, 2, 1));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('A1'), findsOneWidget);
    expect(find.text('AL'), findsNothing);
  });

  testWidgets('Lista: la vista de solo mirar lleva ojo y no quita el A1', (
    tester,
  ) async {
    const datos = EstadoAula(
      sesiones: Sesiones(
        limite: 2,
        conexiones: [
          Conexion(conexion: 'PC-Alumno-1', puerto: '5902'),
          Conexion(conexion: 'PC-Alumno-1 (observar)', puerto: '5902'),
          Conexion(conexion: 'PC-Maestro-1', puerto: '5901'),
        ],
      ),
    );
    await tester.pumpWidget(_panel(datos, 2, 1));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('A1'), findsOneWidget);
    expect(find.text('M1'), findsOneWidget);
    expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);
    expect(find.byIcon(Icons.desktop_windows_outlined), findsNothing);
  });
}
