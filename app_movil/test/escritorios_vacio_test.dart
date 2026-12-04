// NUEVO-02: la pantalla Escritorios decía "4 libres" arriba y "No hay
// escritorios configurados" abajo. El resumen cuenta ahora lo mismo que
// muestra la lista, y el estado vacío distingue "no hay ninguno" de "ninguno
// coincide con este filtro".

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

import 'ayudas_supabase.dart';

Widget _panel(EstadoAula datos) => MaterialApp(
  theme: temaAulaRemota(false),
  home: PanelNuevo(
    api: Api('https://x.test', 't'),
    datosIniciales: datos,
    cargarAlIniciar: false,
    tabInicial: 2,
    onSesionCaducada: (_) async {},
  ),
);

const _vacioTitulo = 'No hay escritorios configurados';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ajustes.servidor = 'https://x.test';
    ajustes.token = 't';
    ajustes.usuario = 'admin';
    sesionAdminSupabase();
    ajustes.oscuro = false;
  });

  group('modelo', () {
    test('resumenListado cuenta las filas, no la capacidad', () {
      const s = Sesiones(
        limite: 4,
        conexiones: [
          Conexion(
            conexion: 'A',
            activa: true,
            estado: 'live',
            estadoTexto: 'En uso',
          ),
          Conexion(conexion: 'B', estado: 'mute', estadoTexto: 'Libre'),
        ],
      );
      expect(s.resumenListado, '1 en uso · 0 congelados · 1 libre');
      // La capacidad (4 - 1 ocupado) sigue siendo otra cuenta, la de Inicio.
      expect(s.libres, 3);
    });

    test('con la lista vacía el resumen dice ceros, nunca "4 libres"', () {
      const s = Sesiones(limite: 4);
      expect(s.resumenListado, '0 en uso · 0 congelados · 0 libres');
      expect(s.resumenListado, isNot(contains('4 libres')));
    });
  });

  testWidgets('NUEVO-02 caso 1: no hay ninguno configurado', (tester) async {
    await tester.pumpWidget(
      _panel(const EstadoAula(sesiones: Sesiones(limite: 4))),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('0 en uso · 0 congelados · 0 libres'), findsOneWidget);
    expect(find.textContaining('4 libres'), findsNothing);
    expect(find.text(_vacioTitulo), findsOneWidget);
    // No hay filtro que cambiar: no se manda a probar otro.
    expect(find.text('Prueba con otro filtro.'), findsNothing);
    expect(
      find.text('El servidor no ha enviado ningún escritorio.'),
      findsOneWidget,
    );

    // Y sigue igual con otro filtro: la lista está vacía, no el filtro.
    await tester.tap(find.text('Libres'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(_vacioTitulo), findsOneWidget);
    expect(find.text('No hay escritorios libres'), findsNothing);
  });

  testWidgets('NUEVO-02 caso 1b: activas sin lista lo dice sin inventar', (
    tester,
  ) async {
    await tester.pumpWidget(
      _panel(
        const EstadoAula(sesiones: Sesiones(limite: 4, activasReportadas: 2)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('0 en uso · 0 congelados · 0 libres'), findsOneWidget);
    expect(
      find.textContaining('informa de 2 sesiones activas'),
      findsOneWidget,
    );
  });

  testWidgets('NUEVO-02 caso 2: hay escritorios pero ninguno coincide', (
    tester,
  ) async {
    await tester.pumpWidget(
      _panel(
        const EstadoAula(
          sesiones: Sesiones(
            limite: 4,
            conexiones: [
              Conexion(
                conexion: 'PC-Alumno-1',
                activa: true,
                estado: 'live',
                estadoTexto: 'En uso',
              ),
              Conexion(
                conexion: 'PC-Alumno-2',
                estado: 'mute',
                estadoTexto: 'Libre',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    const resumen = '1 en uso · 0 congelados · 1 libre';
    expect(find.text(resumen), findsOneWidget);
    expect(find.text('PC-Alumno-1'), findsOneWidget);

    await tester.tap(find.text('Congelados'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('No hay escritorios congelados'), findsOneWidget);
    expect(find.text('Prueba con otro filtro.'), findsOneWidget);
    // Hay escritorios configurados: esa frase sería mentira.
    expect(find.text(_vacioTitulo), findsNothing);
    // El resumen sigue contando toda la lista, y coincide con ella.
    expect(find.text(resumen), findsOneWidget);
  });

  testWidgets('el resumen coincide con las filas de cada filtro', (
    tester,
  ) async {
    await tester.pumpWidget(
      _panel(
        const EstadoAula(
          sesiones: Sesiones(
            limite: 6,
            conexiones: [
              Conexion(
                conexion: 'PC-Alumno-1',
                activa: true,
                estado: 'live',
                estadoTexto: 'En uso',
              ),
              Conexion(
                conexion: 'PC-Alumno-2',
                activa: true,
                congelado: true,
                estado: 'warn',
                estadoTexto: 'Congelado',
              ),
              Conexion(
                conexion: 'PC-Alumno-3',
                estado: 'mute',
                estadoTexto: 'Libre',
              ),
              Conexion(conexion: 'PC-Alumno-4'),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    // 4 filas: 1 en uso, 1 congelado, 1 libre y 1 sin datos. "6 libres de
    // capacidad" no aparece: la lista no tiene tantas filas.
    expect(
      find.text('1 en uso · 1 congelado · 1 libre · 1 sin datos'),
      findsOneWidget,
    );
    for (final (filtro, cuantas) in [
      ('En uso', 1),
      ('Congelados', 1),
      ('Libres', 1),
    ]) {
      await tester.tap(find.text(filtro).first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining('PC-Alumno-'),
        findsNWidgets(cuantas),
        reason: filtro,
      );
    }
    // La conexión sin datos no se cuela entre las libres.
    await tester.tap(find.text('Libres'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('PC-Alumno-3'), findsOneWidget);
    expect(find.text('PC-Alumno-4'), findsNothing);
  });
}
